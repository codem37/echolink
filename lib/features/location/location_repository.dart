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

  Future<bool> pushCurrentLocation({
    required LocationRecord record,
    required Future<String?> Function() getIdToken,
    bool sharingEnabled = true,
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

  Future<({bool ok, D1QuotaStatus? quota, String? error})> uploadHistoryBatch({
    required String pairId,
    required List<LocationRecord> records,
    required Future<String?> Function() getIdToken,
  }) async {
    if (!isConfigured || records.isEmpty) {
      return (ok: false, quota: null, error: 'Not configured or empty batch');
    }
    final token = await getIdToken();
    if (token == null || token.isEmpty) {
      return (ok: false, quota: null, error: 'Not signed in');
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

      final ok = res.statusCode >= 200 && res.statusCode < 300;
      return (ok: ok, quota: quota, error: error);
    } catch (e) {
      return (ok: false, quota: null, error: e.toString());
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
}
