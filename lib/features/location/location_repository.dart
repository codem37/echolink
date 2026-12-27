import 'dart:convert';
import 'dart:io';

import '../../core/config/webrtc_config.dart';
import 'location_model.dart';

/// HTTP client for EchoLink Cloudflare Worker D1 location endpoints.
class LocationRepository {
  LocationRepository({
    String? baseUrlOverride,
    HttpClient Function()? httpClientFactory,
  })  : _baseUrlOverride = baseUrlOverride,
        _httpClientFactory = httpClientFactory;

  final String? _baseUrlOverride;
  final HttpClient Function()? _httpClientFactory;

  String get _baseUrl {
    if (_baseUrlOverride != null && _baseUrlOverride.trim().isNotEmpty) {
      return _baseUrlOverride.trim().replaceAll(RegExp(r'/+$'), '');
    }
    final turnUrl = WebRtcConfig.turnCredentialUrl.trim();
    if (turnUrl.isEmpty) return '';
    if (turnUrl.endsWith('/turn-credentials')) {
      return turnUrl.substring(0, turnUrl.length - '/turn-credentials'.length);
    }
    final uri = Uri.parse(turnUrl);
    return '${uri.scheme}://${uri.authority}';
  }

  String get baseUrl => _baseUrl;

  bool get isConfigured => _baseUrl.isNotEmpty;

  Future<int?> fetchDeletionGeneration({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async {
    if (!isConfigured || pairId.isEmpty) return null;
    final token = await getIdToken();
    if (token == null || token.isEmpty) return null;
    final uri = Uri.parse(
      '$_baseUrl/location/control?pairId=${Uri.encodeQueryComponent(pairId)}',
    );
    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final gen = decoded['deletedGeneration'];
        if (gen is num) return gen.toInt();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> pushCurrentLocation({
    required LocationRecord record,
    required Future<String?> Function() getIdToken,
    bool sharingEnabled = true,
    int? sessionGeneration,
  }) async {
    if (!isConfigured) return false;
    final token = await getIdToken();
    if (token == null || token.isEmpty) return false;

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(Uri.parse('$_baseUrl/location/current'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.write(
        jsonEncode({
          ...record.toApiJson(),
          'sharingEnabled': sharingEnabled,
          if (sessionGeneration != null) 'sessionGeneration': sessionGeneration,
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<({bool ok, bool historyDeleted, D1QuotaStatus? quota, String? error})> uploadHistoryBatch({
    required String pairId,
    required List<LocationRecord> records,
    required Future<String?> Function() getIdToken,
    int? sessionGeneration,
  }) async {
    if (!isConfigured || records.isEmpty) {
      return (
        ok: false,
        historyDeleted: false,
        quota: null,
        error: 'Not configured or empty batch',
      );
    }
    final token = await getIdToken();
    if (token == null || token.isEmpty) {
      return (ok: false, historyDeleted: false, quota: null, error: 'Not signed in');
    }

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.postUrl(Uri.parse('$_baseUrl/location/batch'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.write(
        jsonEncode({
          'pairId': pairId,
          if (sessionGeneration != null) 'sessionGeneration': sessionGeneration,
          'records': records.map((r) => r.toApiJson()).toList(growable: false),
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res.transform(utf8.decoder).join();
      D1QuotaStatus? quota;
      String? error;
      try {
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        if (decoded['quota'] is Map<String, dynamic>) {
          quota = D1QuotaStatus.fromJson(
            decoded['quota'] as Map<String, dynamic>,
          );
        }
        error = decoded['error'] as String?;
      } catch (_) {}

      final historyDeleted = res.statusCode == 410;
      final ok = res.statusCode >= 200 && res.statusCode < 300;
      return (ok: ok, historyDeleted: historyDeleted, quota: quota, error: error);
    } catch (e) {
      return (ok: false, historyDeleted: false, quota: null, error: e.toString());
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> deletePairHistory({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async {
    if (!isConfigured) return false;
    final token = await getIdToken();
    if (token == null || token.isEmpty) return false;

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse(
        '$_baseUrl/location/history?pairId=${Uri.encodeQueryComponent(pairId)}',
      );
      final req = await client.deleteUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<D1QuotaStatus?> fetchD1Quota({
    required Future<String?> Function() getIdToken,
  }) async {
    if (!isConfigured) return null;
    final token = await getIdToken();
    if (token == null || token.isEmpty) return null;

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse('$_baseUrl/location/quota'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      return D1QuotaStatus.fromJson(jsonDecode(body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Fetches the paired transmitter's latest coordinate and recent D1 history.
  Future<
      ({
        LocationRecord? current,
        List<LocationRecord> history,
        String? error,
      })> fetchLocationHistory({
    required String pairId,
    required Future<String?> Function() getIdToken,
    int limit = 100,
  }) async {
    if (!isConfigured) {
      return (
        current: null,
        history: const <LocationRecord>[],
        error: 'Worker URL is not configured.',
      );
    }
    final token = await getIdToken();
    if (token == null || token.isEmpty) {
      return (
        current: null,
        history: const <LocationRecord>[],
        error: 'Sign in required to load partner locations.',
      );
    }

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse(
        '$_baseUrl/location/history?pairId=${Uri.encodeQueryComponent(pairId)}&limit=$limit',
      );
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (
          current: null,
          history: const <LocationRecord>[],
          error: (decoded['error'] as String?) ??
              'Location fetch failed (HTTP ${res.statusCode}).',
        );
      }

      LocationRecord? parseRow(Map<String, dynamic> row) {
        final normalized = <String, dynamic>{
          'id': row['id']?.toString() ?? '',
          'pair_id': (row['pair_id'] ?? row['pairId'] ?? pairId).toString(),
          'transmitter_user_id': (row['transmitter_user_id'] ??
                  row['transmitterUserId'] ??
                  '')
              .toString(),
          'latitude': row['latitude'],
          'longitude': row['longitude'],
          'accuracy': row['accuracy'] ?? 0,
          'recorded_at': (row['recorded_at'] ?? row['recordedAt'] ?? '')
              .toString(),
          'sync_status': 'synced',
        };
        final rec = LocationRecord.fromDbMap(normalized);
        return rec.isValid ? rec : null;
      }

      LocationRecord? current;
      if (decoded['current'] is Map<String, dynamic>) {
        current = parseRow(decoded['current'] as Map<String, dynamic>);
      }

      final history = <LocationRecord>[];
      if (decoded['history'] is List) {
        for (final item in decoded['history'] as List<dynamic>) {
          if (item is Map<String, dynamic>) {
            final parsed = parseRow(item);
            if (parsed != null) history.add(parsed);
          }
        }
      }
      if (current == null && history.isNotEmpty) {
        current = history.first;
      }
      return (current: current, history: history, error: null);
    } catch (e) {
      return (
        current: null,
        history: const <LocationRecord>[],
        error: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }
}
