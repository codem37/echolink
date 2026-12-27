import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_location_database.dart';
import 'location_model.dart';
import 'location_repository.dart';
import 'location_service.dart';

/// Coordinates 5-second local GPS persistence, ~5-second live current-location
/// updates while online, 30-second historical batch uploads, and automatic
/// offline-to-online recovery.
class LocationSyncService {
  LocationSyncService({
    required LocalLocationDatabase localDb,
    required LocationRepository repository,
    required LocationService locationService,
  })  : _localDb = localDb,
        _repository = repository,
        _locationService = locationService;

  static const Duration batchSyncInterval = Duration(seconds: 30);
  static const Duration tokenRefreshInterval = Duration(minutes: 40);
  static const MethodChannel _channel = MethodChannel('com.echolink.app/location');

  final LocalLocationDatabase _localDb;
  final LocationRepository _repository;
  final LocationService _locationService;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _batchTimer;
  Timer? _tokenTimer;
  bool _isOnline = true;
  bool _syncingBatch = false;
  bool _nativeSharingActive = false;
  bool _handlerRegistered = false;
  int _pendingCount = 0;
  LocationRecord? _lastRecord;
  DateTime? _lastUploadedAt;
  D1QuotaStatus? _d1Quota;
  String? _lastError;
  VoidCallback? _onChanged;
  String? _activePairId;
  String? _activeTransmitterUserId;
  Future<String?> Function()? _activeGetIdToken;
  int? _sessionGeneration;

  bool get isTracking => _nativeSharingActive || _locationService.isRunning;
  bool get isOnline => _isOnline;
  int get pendingCount => _pendingCount;
  LocationRecord? get lastRecord => _lastRecord;
  DateTime? get lastUploadedAt => _lastUploadedAt;
  D1QuotaStatus? get d1Quota => _d1Quota;
  String? get lastError => _lastError;

  void _ensureMethodHandler() {
    if (_handlerRegistered || kIsWeb) return;
    _handlerRegistered = true;
    try {
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'onLocationStateChanged':
            final args = Map<String, dynamic>.from(
              (call.arguments as Map?) ?? const {},
            );
            _nativeSharingActive = args['isSharing'] == true;
            if (args['pendingCount'] is int) {
              _pendingCount = args['pendingCount'] as int;
            }
            final uploadedRaw = args['lastUploadedAt'] as String?;
            if (uploadedRaw != null && uploadedRaw.isNotEmpty) {
              _lastUploadedAt = DateTime.tryParse(uploadedRaw)?.toUtc();
            }
            final lastRecordRaw = args['lastRecordJson'] as String?;
            if (lastRecordRaw != null && lastRecordRaw.isNotEmpty) {
              try {
                final map = jsonDecode(lastRecordRaw) as Map<String, dynamic>;
                _lastRecord = LocationRecord.fromApiJson(map);
              } catch (_) {}
            }
            _lastError = args['lastError'] as String?;
            _onChanged?.call();
            break;

          case 'onStopLocationRequested':
            _nativeSharingActive = false;
            _locationService.stop();
            _batchTimer?.cancel();
            _batchTimer = null;
            _tokenTimer?.cancel();
            _tokenTimer = null;
            await _connSub?.cancel();
            _connSub = null;
            _onChanged?.call();
            break;

          case 'onNativeLocation':
            final pairId = _activePairId;
            final uid = _activeTransmitterUserId;
            final getIdToken = _activeGetIdToken;
            if (pairId == null || uid == null || getIdToken == null) break;
            final args = Map<String, dynamic>.from(
              (call.arguments as Map?) ?? const {},
            );
            final lat = (args['latitude'] as num?)?.toDouble();
            final lng = (args['longitude'] as num?)?.toDouble();
            final acc = (args['accuracy'] as num?)?.toDouble();
            final ms = (args['recordedAtMs'] as num?)?.toInt();
            if (lat == null || lng == null || acc == null || ms == null) break;
            final record = _locationService.buildRecordFromCoordinates(
              pairId: pairId,
              transmitterUserId: uid,
              latitude: lat,
              longitude: lng,
              accuracy: acc,
              recordedAt: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
            );
            if (record != null) {
              await handleCapturedRecord(
                record: record,
                getIdToken: getIdToken,
              );
            }
            break;
        }
      });
    } catch (_) {}
  }

  /// Syncs Flutter state with any already-running Android foreground service
  /// (e.g. after the user swiped the app from Recent Apps and reopened it).
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    VoidCallback? onChanged,
  }) async {
    if (onChanged != null) _onChanged = onChanged;
    _activePairId = pairId;
    _activeGetIdToken = getIdToken;
    _ensureMethodHandler();
    _pendingCount = await _localDb.countPending(pairId);

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final state = await _channel.invokeMapMethod<String, dynamic>(
          'getLocationServiceState',
        );
        if (state != null) {
          _nativeSharingActive = state['isSharing'] == true;
          final uploadedRaw = state['lastUploadedAt'] as String?;
          if (uploadedRaw != null && uploadedRaw.isNotEmpty) {
            _lastUploadedAt = DateTime.tryParse(uploadedRaw)?.toUtc();
          }
          final lastRecordRaw = state['lastRecordJson'] as String?;
          if (lastRecordRaw != null && lastRecordRaw.isNotEmpty) {
            try {
              final map = jsonDecode(lastRecordRaw) as Map<String, dynamic>;
              _lastRecord = LocationRecord.fromApiJson(map);
            } catch (_) {}
          }
          if (_nativeSharingActive && Platform.isAndroid) {
            final token = await getIdToken();
            if (token != null && token.isNotEmpty) {
              await _channel.invokeMethod('updateAuthToken', {'idToken': token});
            }
          }
        }
      } catch (_) {}
    }
    _onChanged?.call();
  }

  Future<void> startTracking({
    required String pairId,
    required String transmitterUserId,
    required Future<String?> Function() getIdToken,
    VoidCallback? onChanged,
  }) async {
    _onChanged = onChanged;
    _activePairId = pairId;
    _activeTransmitterUserId = transmitterUserId;
    _activeGetIdToken = getIdToken;
    _ensureMethodHandler();
    _pendingCount = await _localDb.countPending(pairId);

    final connectivity = Connectivity();
    final initial = await connectivity.checkConnectivity();
    _isOnline = !initial.contains(ConnectivityResult.none);

    _sessionGeneration = await _repository.fetchDeletionGeneration(
      pairId: pairId,
      getIdToken: getIdToken,
    );
    var nativeHandled = false;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final idToken = await getIdToken() ?? '';
        final started = await _channel.invokeMethod<bool>(
          'startLocationSharing',
          {
            'pairId': pairId,
            'transmitterUserId': transmitterUserId,
            'workerBaseUrl': _repository.baseUrl,
            'idToken': idToken,
            'sessionGeneration': _sessionGeneration ?? 0,
          },
        );
        nativeHandled = started == true;
        if (nativeHandled) {
          _nativeSharingActive = true;
        }
      } on MissingPluginException {
        nativeHandled = false;
      } catch (_) {
        nativeHandled = false;
      }
    }

    _connSub?.cancel();
    _connSub = connectivity.onConnectivityChanged.listen((results) async {
      final nowOnline = !results.contains(ConnectivityResult.none);
      final reconnected = !_isOnline && nowOnline;
      _isOnline = nowOnline;
      _onChanged?.call();
      if (reconnected) {
        if (!kIsWeb && Platform.isAndroid && _nativeSharingActive) {
          try {
            await _channel.invokeMethod('flushPendingLocations');
          } catch (_) {}
        } else {
          await flushPendingBatches(pairId: pairId, getIdToken: getIdToken);
        }
      }
    });

    if (nativeHandled && !kIsWeb && Platform.isAndroid) {
      // Android EchoLinkLocationService owns GPS + SQLite + batch upload.
      // Keep Firebase ID token fresh while the Flutter UI is alive.
      _tokenTimer?.cancel();
      _tokenTimer = Timer.periodic(tokenRefreshInterval, (_) async {
        final fresh = await getIdToken();
        if (fresh != null && fresh.isNotEmpty) {
          try {
            await _channel.invokeMethod('updateAuthToken', {'idToken': fresh});
          } catch (_) {}
        }
      });
    } else if (!nativeHandled) {
      _locationService.start(
        pairId: pairId,
        transmitterUserId: transmitterUserId,
        onRecord: (record) async {
          await handleCapturedRecord(
            record: record,
            getIdToken: getIdToken,
          );
        },
        onError: (err) {
          _lastError = err.toString();
          _onChanged?.call();
        },
      );
    }

    if (!(nativeHandled && !kIsWeb && Platform.isAndroid)) {
      _batchTimer?.cancel();
      _batchTimer = Timer.periodic(batchSyncInterval, (_) async {
        if (_isOnline) {
          await flushPendingBatches(pairId: pairId, getIdToken: getIdToken);
        }
      });

      if (_isOnline && _pendingCount > 0) {
        unawaited(flushPendingBatches(pairId: pairId, getIdToken: getIdToken));
      }
    }
    _onChanged?.call();
  }

  /// Persists locally first, then syncs immediately when online (~5s live
  /// updates in `location_history` with zero duplicate writes). When offline,
  /// records stay pending in SQLite and upload in batches on reconnection.
  Future<void> handleCapturedRecord({
    required LocationRecord record,
    required Future<String?> Function() getIdToken,
  }) async {
    final inserted = await _localDb.insertIfNew(record);
    if (!inserted) return;
    _lastRecord = record;
    _pendingCount = await _localDb.countPending(record.pairId);
    _onChanged?.call();

    if (_isOnline) {
      final res = await _repository.uploadHistoryBatch(
        pairId: record.pairId,
        records: [record],
        getIdToken: getIdToken,
        sessionGeneration: _sessionGeneration,
      );
      if (res.quota != null) {
        _d1Quota = res.quota;
      }
      if (res.historyDeleted) {
        _lastError = res.error ?? 'Location history was deleted; sharing stopped.';
        await stopTracking();
        await clearLocalCache(record.pairId);
        _onChanged?.call();
      } else if (res.ok) {
        _lastError = null;
        _lastUploadedAt = DateTime.now().toUtc();
        await _localDb.markSynced([record.id]);
        _pendingCount = await _localDb.countPending(record.pairId);
        _onChanged?.call();
      } else {
        _lastError =
            res.error ?? 'Upload deferred; coordinate preserved locally.';
        _onChanged?.call();
      }
    }
  }

  /// Uploads pending offline/historical records in idempotent batches and marks
  /// them synced ONLY after `200 OK` server confirmation.
  Future<void> flushPendingBatches({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async {
    if (_syncingBatch) return;
    _syncingBatch = true;
    try {
      while (true) {
        final batch = await _localDb.getPendingBatch(pairId: pairId, limit: 50);
        if (batch.isEmpty) break;

        final res = await _repository.uploadHistoryBatch(
          pairId: pairId,
          records: batch,
          getIdToken: getIdToken,
          sessionGeneration: _sessionGeneration,
        );
        if (res.quota != null) {
          _d1Quota = res.quota;
        }
        if (res.historyDeleted) {
          _lastError =
              res.error ?? 'Location history was deleted; sharing stopped.';
          await stopTracking();
          await clearLocalCache(pairId);
          break;
        }
        if (!res.ok) {
          _lastError = res.error ?? 'Batch sync deferred; pending records preserved.';
          break;
        }
        _lastError = null;
        _lastUploadedAt = DateTime.now().toUtc();
        await _localDb.markSynced(batch.map((e) => e.id).toList());
        _pendingCount = await _localDb.countPending(pairId);
        _onChanged?.call();
      }
    } finally {
      _syncingBatch = false;
      _pendingCount = await _localDb.countPending(pairId);
      _onChanged?.call();
    }
  }

  Future<void> stopTracking() async {
    _nativeSharingActive = false;
    _sessionGeneration = null;
    _locationService.stop();
    _batchTimer?.cancel();
    _batchTimer = null;
    _tokenTimer?.cancel();
    _tokenTimer = null;
    await _connSub?.cancel();
    _connSub = null;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        await _channel.invokeMethod('stopLocationSharing');
      } catch (_) {}
    }
    _onChanged?.call();
  }

  Future<void> clearLocalCache(String pairId) async {
    await _localDb.deletePairRecords(pairId);
    _pendingCount = 0;
    _lastRecord = null;
    _lastUploadedAt = null;
    _onChanged?.call();
  }

  Future<bool> deleteAllPairLocationData({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async {
    final remoteOk = await _repository.deletePairHistory(
      pairId: pairId,
      getIdToken: getIdToken,
    );
    await clearLocalCache(pairId);
    return remoteOk;
  }

  Future<
      ({
        LocationRecord? current,
        List<LocationRecord> history,
        String? error,
      })> fetchCloudLocationHistory({
    required String pairId,
    required Future<String?> Function() getIdToken,
    int limit = 100,
  }) {
    return _repository.fetchLocationHistory(
      pairId: pairId,
      getIdToken: getIdToken,
      limit: limit,
    );
  }
}

typedef VoidCallback = void Function();
