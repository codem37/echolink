import 'dart:async';
import 'dart:math';

import 'package:geolocator/geolocator.dart';

import 'location_model.dart';

typedef PositionFetcher = Future<Position> Function();

/// Collects GPS coordinates at a fixed 5,000 ms target interval (stationary or moving).
///
/// Android and iOS can delay background updates or suspend applications; 5,000 ms
/// is the requested target interval, not an OS-guaranteed real-time SLA.
class LocationService {
  LocationService({PositionFetcher? positionFetcher})
      : _positionFetcher = positionFetcher;

  static const Duration targetInterval = Duration(milliseconds: 5000);

  final PositionFetcher? _positionFetcher;
  Timer? _timer;
  bool _running = false;
  bool _inFlight = false;
  DateTime? _lastRecordedAt;
  final _rng = Random.secure();

  bool get isRunning => _running;

  void start({
    required String pairId,
    required String transmitterUserId,
    required void Function(LocationRecord record) onRecord,
    void Function(Object error)? onError,
  }) {
    if (_running) return;
    _running = true;

    // Collect immediately and then every fixed 5,000 ms.
    _tick(
      pairId: pairId,
      transmitterUserId: transmitterUserId,
      onRecord: onRecord,
      onError: onError,
    );
    _timer = Timer.periodic(targetInterval, (_) {
      _tick(
        pairId: pairId,
        transmitterUserId: transmitterUserId,
        onRecord: onRecord,
        onError: onError,
      );
    });
  }

  Future<void> _tick({
    required String pairId,
    required String transmitterUserId,
    required void Function(LocationRecord record) onRecord,
    void Function(Object error)? onError,
  }) async {
    if (!_running || _inFlight) return;
    _inFlight = true;
    try {
      final pos = await (_positionFetcher?.call() ?? _fetchAndroidPosition());
      final recordedAt = pos.timestamp.toUtc();

      // Reject duplicate timestamped fixes.
      if (_lastRecordedAt != null &&
          recordedAt.difference(_lastRecordedAt!).abs() <
              const Duration(milliseconds: 900)) {
        return;
      }

      final record = LocationRecord(
        id: _buildRecordId(recordedAt),
        pairId: pairId,
        transmitterUserId: transmitterUserId,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracy: pos.accuracy,
        recordedAt: recordedAt,
        syncStatus: LocationSyncStatus.pending,
      );

      if (!record.isValid) return;
      _lastRecordedAt = recordedAt;
      onRecord(record);
    } catch (e) {
      onError?.call(e);
    } finally {
      _inFlight = false;
    }
  }

  LocationRecord? buildRecordFromCoordinates({
    required String pairId,
    required String transmitterUserId,
    required double latitude,
    required double longitude,
    required double accuracy,
    required DateTime recordedAt,
  }) {
    final utc = recordedAt.toUtc();
    if (_lastRecordedAt != null &&
        utc.difference(_lastRecordedAt!).abs() <
            const Duration(milliseconds: 900)) {
      return null;
    }
    final record = LocationRecord(
      id: _buildRecordId(utc),
      pairId: pairId,
      transmitterUserId: transmitterUserId,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      recordedAt: utc,
      syncStatus: LocationSyncStatus.pending,
    );
    if (!record.isValid) return null;
    _lastRecordedAt = utc;
    return record;
  }

  Future<Position> _fetchAndroidPosition() {
    return Geolocator.getCurrentPosition(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
        intervalDuration: targetInterval,
      ),
    );
  }

  String _buildRecordId(DateTime ts) {
    final rand = _rng.nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return '${ts.millisecondsSinceEpoch}-$rand';
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
    _lastRecordedAt = null;
  }
}
