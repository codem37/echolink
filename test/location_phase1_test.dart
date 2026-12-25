import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sqflite/sqflite.dart';

import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_model.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';

void main() {
  test('LocationRecord serialization, timestamp preservation, and validation', () {
    final ts = DateTime.utc(2026, 12, 25, 10, 0, 5);
    final valid = LocationRecord(
      id: '1766656805000-abc123',
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 12.9716,
      longitude: 77.5946,
      accuracy: 8.5,
      recordedAt: ts,
    );
    expect(valid.isValid, isTrue);

    final map = valid.toDbMap();
    final roundTrip = LocationRecord.fromDbMap(map);
    expect(roundTrip.id, valid.id);
    expect(roundTrip.recordedAt, ts);
    expect(roundTrip.syncStatus, LocationSyncStatus.pending);

    final invalidZero = LocationRecord(
      id: 'bad-1',
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 0.0,
      longitude: 0.0,
      accuracy: 5,
      recordedAt: ts,
    );
    expect(invalidZero.isValid, isFalse);

    final invalidLat = LocationRecord(
      id: 'bad-2',
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 95.0,
      longitude: 77.0,
      accuracy: 5,
      recordedAt: ts,
    );
    expect(invalidLat.isValid, isFalse);
  });

  test('LocationService enforces fixed 5000ms target interval and rejects duplicate timestamps', () async {
    expect(LocationService.targetInterval, const Duration(milliseconds: 5000));

    final fixedTime = DateTime.utc(2026, 12, 25, 10, 0, 0);
    var calls = 0;
    final service = LocationService(
      positionFetcher: () async {
        calls++;
        return Position(
          longitude: 77.5946,
          latitude: 12.9716,
          timestamp: fixedTime,
          accuracy: 6.0,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
      },
    );

    final captured = <LocationRecord>[];
    service.start(
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      onRecord: captured.add,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    service.stop();

    expect(calls, 1);
    expect(captured.length, 1);
  });

  test('LocationSyncService preserves pending records on retry failure and marks synced only on HTTP 200', () async {
    final fakeDb = _InMemoryLocationDatabase();
    var batchStatus = 500;
    var batchCalls = 0;

    final repo = LocationRepository(
      baseUrlOverride: 'https://example.workers.dev',
      httpClientFactory: () => _FakeLocationHttpClient(
        onRequest: (method, path) {
          if (path.endsWith('/location/batch')) {
            batchCalls++;
            if (batchStatus == 200) {
              return (
                statusCode: 200,
                body: jsonEncode({
                  'ok': true,
                  'acceptedCount': 2,
                  'quota': {
                    'dailyWriteLimit': 100000,
                    'accountRowsWrittenToday': 10,
                    'remainingDailyWrites': 99990,
                    'databaseSizeBytes': 4096,
                    'storageLimitBytes': 500000000,
                    'writeUsagePct': 0.01,
                    'warningLevel': 'GREEN',
                    'historyUploadsAllowed': true,
                  },
                }),
              );
            }
            return (statusCode: batchStatus, body: '{"error":"Temporary D1 error"}');
          }
          return (statusCode: 200, body: '{"ok":true}');
        },
      ),
    );

    final sync = LocationSyncService(
      localDb: fakeDb,
      repository: repo,
      locationService: LocationService(),
    );

    final r1 = LocationRecord(
      id: 'rec-1',
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 12.9716,
      longitude: 77.5946,
      accuracy: 5,
      recordedAt: DateTime.utc(2026, 12, 25, 10, 0, 0),
    );
    final r2 = LocationRecord(
      id: 'rec-2',
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 12.9717,
      longitude: 77.5947,
      accuracy: 5,
      recordedAt: DateTime.utc(2026, 12, 25, 10, 0, 5),
    );

    await sync.handleCapturedRecord(record: r1, getIdToken: () async => 'tok');
    await sync.handleCapturedRecord(record: r2, getIdToken: () async => 'tok');
    // Duplicate ID must be ignored
    await sync.handleCapturedRecord(record: r1, getIdToken: () async => 'tok');
    expect(await fakeDb.countPending('pair-1'), 2);

    // 2 immediate online upload attempts (r1, r2) + 1 flushPendingBatches attempt, all HTTP 500 -> pending preserved
    await sync.flushPendingBatches(pairId: 'pair-1', getIdToken: () async => 'tok');
    expect(batchCalls, 3);
    expect(await fakeDb.countPending('pair-1'), 2);
    expect(sync.lastUploadedAt, isNull);

    // Retry succeeds -> marks synced and updates lastUploadedAt
    batchStatus = 200;
    await sync.flushPendingBatches(pairId: 'pair-1', getIdToken: () async => 'tok');
    expect(batchCalls, 4);
    expect(await fakeDb.countPending('pair-1'), 0);
    expect(sync.lastUploadedAt, isNotNull);
    expect(sync.d1Quota?.warningLevel, 'GREEN');
  });

  test('LocationService.buildRecordFromCoordinates validates and deduplicates native fixes', () {
    final svc = LocationService();
    final t1 = DateTime.utc(2026, 12, 25, 12, 0, 0);

    // Invalid (0,0) coordinate rejected
    expect(
      svc.buildRecordFromCoordinates(
        pairId: 'pair-1',
        transmitterUserId: 'uid-a',
        latitude: 0,
        longitude: 0,
        accuracy: 5,
        recordedAt: t1,
      ),
      isNull,
    );

    // Valid fix accepted
    final first = svc.buildRecordFromCoordinates(
      pairId: 'pair-1',
      transmitterUserId: 'uid-a',
      latitude: 12.9716,
      longitude: 77.5946,
      accuracy: 8.5,
      recordedAt: t1,
    );
    expect(first, isNotNull);
    expect(first!.recordedAt, t1);

    // Duplicate timestamp (<900ms) rejected
    expect(
      svc.buildRecordFromCoordinates(
        pairId: 'pair-1',
        transmitterUserId: 'uid-a',
        latitude: 12.9717,
        longitude: 77.5947,
        accuracy: 8.5,
        recordedAt: t1.add(const Duration(milliseconds: 500)),
      ),
      isNull,
    );
  });
}

class _InMemoryLocationDatabase extends LocalLocationDatabase {
  final Map<String, LocationRecord> _rows = {};

  @override
  Future<Database> get database => throw UnimplementedError();

  @override
  Future<bool> insertIfNew(LocationRecord record) async {
    if (!record.isValid || _rows.containsKey(record.id)) return false;
    _rows[record.id] = record;
    return true;
  }

  @override
  Future<List<LocationRecord>> getPendingBatch({
    required String pairId,
    int limit = 50,
  }) async {
    final pending = _rows.values
        .where((r) =>
            r.pairId == pairId && r.syncStatus == LocationSyncStatus.pending)
        .toList()
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    return pending.take(limit).toList(growable: false);
  }

  @override
  Future<void> markSynced(List<String> ids) async {
    for (final id in ids) {
      final existing = _rows[id];
      if (existing != null) {
        _rows[id] = existing.copyWith(syncStatus: LocationSyncStatus.synced);
      }
    }
  }

  @override
  Future<int> countPending(String pairId) async {
    return _rows.values
        .where((r) =>
            r.pairId == pairId && r.syncStatus == LocationSyncStatus.pending)
        .length;
  }

  @override
  Future<void> deletePairRecords(String pairId) async {
    _rows.removeWhere((_, v) => v.pairId == pairId);
  }
}

class _FakeLocationHttpClient implements HttpClient {
  _FakeLocationHttpClient({required this.onRequest});
  final ({int statusCode, String body}) Function(String method, String path)
      onRequest;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    final res = onRequest('POST', url.path);
    return _FakeReq(res.statusCode, res.body);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeReq implements HttpClientRequest {
  _FakeReq(this._code, this._body);
  final int _code;
  final String _body;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async => _FakeRes(_code, _body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRes extends Stream<List<int>> implements HttpClientResponse {
  _FakeRes(this._code, this._body);
  final int _code;
  final String _body;

  @override
  int get statusCode => _code;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([utf8.encode(_body)]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
