import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/config/webrtc_config.dart';
import '../../models/turn_quota_status.dart';

class TurnQuotaExhaustedException implements Exception {
  TurnQuotaExhaustedException(this.message, {this.status});
  final String message;
  final TurnQuotaStatus? status;

  @override
  String toString() => message;
}

/// Safe, secret-free diagnostic snapshot from the last `/turn-credentials` call.
class TurnFetchDiagnostics {
  const TurnFetchDiagnostics({
    this.httpStatus,
    this.workerServersCount = 0,
    this.parsedTurnServersCount = 0,
    this.hasUdp = false,
    this.hasTcp = false,
    this.hasTls = false,
    this.hasCredentials = false,
    this.errorSummary,
  });

  final int? httpStatus;
  final int workerServersCount;
  final int parsedTurnServersCount;
  final bool hasUdp;
  final bool hasTcp;
  final bool hasTls;
  final bool hasCredentials;
  final String? errorSummary;
}

/// Fetches server-authoritative monthly TURN quota status (`GET /turn-status`)
/// and short-lived Cloudflare TURN credentials (`POST /turn-credentials`).
class TurnCredentialService {
  TurnCredentialService({
    String? endpointOverride,
    HttpClient Function()? httpClientFactory,
  })  : _endpointOverride = endpointOverride,
        _httpClientFactory = httpClientFactory;

  final String? _endpointOverride;
  final HttpClient Function()? _httpClientFactory;
  List<Map<String, dynamic>> _cachedServers = const [];
  DateTime? _cacheExpiresAt;
  TurnFetchDiagnostics _lastDiagnostics = const TurnFetchDiagnostics();

  String get credentialsEndpointUrl =>
      (_endpointOverride ?? WebRtcConfig.turnCredentialUrl).trim();

  String get statusEndpointUrl {
    final base = credentialsEndpointUrl;
    if (base.isEmpty) return '';
    if (base.endsWith('/turn-credentials')) {
      return '${base.substring(0, base.length - '/turn-credentials'.length)}/turn-status';
    }
    return Uri.parse(base).resolve('/turn-status').toString();
  }

  bool get isConfigured => credentialsEndpointUrl.isNotEmpty;
  TurnFetchDiagnostics get lastDiagnostics => _lastDiagnostics;

  /// Parses and validates a raw Worker `/turn-credentials` JSON body without
  /// logging or exposing secrets.
  @visibleForTesting
  ({
    List<Map<String, dynamic>> iceServers,
    TurnFetchDiagnostics diagnostics,
    int ttlSeconds,
  }) parseCredentialsResponse(
    String body, {
    required int httpStatus,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object from /turn-credentials');
    }

    final rawServers = decoded['iceServers'];
    final normalized = _normalizeIceServers(rawServers);
    final workerCount = rawServers is List
        ? rawServers.length
        : (rawServers is Map ? 1 : 0);

    var turnCount = 0;
    var hasUdp = false;
    var hasTcp = false;
    var hasTls = false;
    var hasCreds = false;

    for (final srv in normalized) {
      final urlsRaw = srv['urls'];
      final urls = urlsRaw is List
          ? urlsRaw.whereType<String>().toList()
          : (urlsRaw is String ? [urlsRaw] : <String>[]);
      final isTurn = urls.any(
        (u) => u.startsWith('turn:') || u.startsWith('turns:'),
      );
      if (isTurn) {
        turnCount++;
        final user = srv['username'] as String?;
        final cred = srv['credential'] as String?;
        if ((user?.isNotEmpty ?? false) && (cred?.isNotEmpty ?? false)) {
          hasCreds = true;
        }
        for (final u in urls) {
          if (u.startsWith('turns:') || u.contains(':443')) {
            hasTls = true;
          }
          if (u.contains('transport=udp') ||
              (u.startsWith('turn:') && !u.contains('transport=tcp'))) {
            hasUdp = true;
          }
          if (u.contains('transport=tcp')) {
            hasTcp = true;
          }
        }
      }
    }

    final ttlSeconds = (decoded['ttl'] as num?)?.toInt() ?? 3600;
    final errorSummary = turnCount == 0
        ? 'Worker returned HTTP $httpStatus with 0 TURN servers (STUN fallback active).'
        : null;
    final diag = TurnFetchDiagnostics(
      httpStatus: httpStatus,
      workerServersCount: workerCount,
      parsedTurnServersCount: turnCount,
      hasUdp: hasUdp,
      hasTcp: hasTcp,
      hasTls: hasTls,
      hasCredentials: hasCreds,
      errorSummary: errorSummary,
    );

    return (
      iceServers: normalized,
      diagnostics: diag,
      ttlSeconds: ttlSeconds,
    );
  }

  /// Fetches central monthly TURN quota status from `GET /turn-status`.
  Future<TurnQuotaStatus?> fetchTurnStatus({
    required Future<String?> Function() getFirebaseIdToken,
  }) async {
    final url = statusEndpointUrl;
    if (url.isEmpty) return null;

    final idToken = await getFirebaseIdToken();
    if (idToken == null || idToken.isEmpty) return null;

    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');

      final response =
          await request.close().timeout(const Duration(seconds: 10));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint(
          '[EchoLink TURN] GET /turn-status HTTP ${response.statusCode}',
        );
        return null;
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final status = TurnQuotaStatus.fromJson(decoded);
      if (!status.turnAvailable) {
        clearCache();
      }
      return status;
    } catch (e) {
      debugPrint('[EchoLink TURN] GET /turn-status failed: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Returns cached or freshly fetched `iceServers` for `RTCPeerConnection`.
  Future<List<Map<String, dynamic>>> getIceServers({
    required Future<String?> Function() getFirebaseIdToken,
    bool requireTurn = false,
  }) async {
    if (!isConfigured) {
      if (requireTurn && !WebRtcConfig.hasStaticTurn) {
        throw StateError(
          'Relay-only diagnostic mode requires ECHOLINK_TURN_CREDENTIAL_URL to be configured.',
        );
      }
      return const [];
    }

    final now = DateTime.now();
    if (_cachedServers.isNotEmpty &&
        _cacheExpiresAt != null &&
        now.isBefore(_cacheExpiresAt!)) {
      return _cachedServers;
    }

    final idToken = await getFirebaseIdToken();
    if (idToken == null || idToken.isEmpty) {
      _lastDiagnostics = const TurnFetchDiagnostics(
        errorSummary: 'No Firebase ID token available (user not signed in).',
      );
      if (requireTurn) {
        throw StateError('Sign in required to fetch TURN credentials.');
      }
      return const [];
    }

    final uri = Uri.parse(credentialsEndpointUrl);
    final client = (_httpClientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.write('{}');

      final response =
          await request.close().timeout(const Duration(seconds: 10));
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode == 403 || response.statusCode == 503) {
        clearCache();
        String message =
            'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.';
        TurnQuotaStatus? quotaStatus;
        try {
          final errJson = jsonDecode(body) as Map<String, dynamic>;
          message = errJson['error'] as String? ?? message;
          if (errJson['status'] is Map<String, dynamic>) {
            quotaStatus =
                TurnQuotaStatus.fromJson(errJson['status'] as Map<String, dynamic>);
          }
        } catch (_) {}

        _lastDiagnostics = TurnFetchDiagnostics(
          httpStatus: response.statusCode,
          errorSummary: message,
        );
        debugPrint(
          '[EchoLink TURN] POST /turn-credentials HTTP ${response.statusCode} (blocked/unavailable)',
        );

        if (requireTurn) {
          throw TurnQuotaExhaustedException(message, status: quotaStatus);
        }
        return const [];
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        clearCache();
        var errSummary = 'HTTP ${response.statusCode}';
        try {
          final errJson = jsonDecode(body);
          if (errJson is Map && errJson['error'] is String) {
            errSummary = 'HTTP ${response.statusCode}: ${errJson['error']}';
          }
        } catch (_) {}

        _lastDiagnostics = TurnFetchDiagnostics(
          httpStatus: response.statusCode,
          errorSummary: errSummary,
        );
        debugPrint(
          '[EchoLink TURN] POST /turn-credentials $errSummary',
        );
        if (requireTurn) {
          throw StateError(
            'TURN credential endpoint returned $errSummary.',
          );
        }
        return const [];
      }

      final parsed = parseCredentialsResponse(body, httpStatus: response.statusCode);
      _lastDiagnostics = parsed.diagnostics;

      debugPrint(
        '[EchoLink TURN] HTTP ${parsed.diagnostics.httpStatus} | '
        'workerServers=${parsed.diagnostics.workerServersCount} | '
        'turnServers=${parsed.diagnostics.parsedTurnServersCount} | '
        'udp=${parsed.diagnostics.hasUdp} tcp=${parsed.diagnostics.hasTcp} tls=${parsed.diagnostics.hasTls} | '
        'hasCreds=${parsed.diagnostics.hasCredentials}',
      );

      if (parsed.diagnostics.parsedTurnServersCount == 0) {
        clearCache();
        if (requireTurn) {
          throw StateError('TURN credential endpoint returned no TURN servers.');
        }
        return parsed.iceServers;
      }

      final cacheSeconds =
          parsed.ttlSeconds > 300 ? parsed.ttlSeconds - 300 : parsed.ttlSeconds;
      _cachedServers = parsed.iceServers;
      _cacheExpiresAt = DateTime.now().add(Duration(seconds: cacheSeconds));
      return parsed.iceServers;
    } catch (e) {
      _lastDiagnostics = TurnFetchDiagnostics(
        httpStatus: _lastDiagnostics.httpStatus,
        errorSummary: e.toString(),
      );
      debugPrint('[EchoLink TURN] POST /turn-credentials error: $e');
      if (requireTurn) rethrow;
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  void clearCache() {
    _cachedServers = const [];
    _cacheExpiresAt = null;
  }

  List<Map<String, dynamic>> _normalizeIceServers(dynamic raw) {
    final candidates = <Map<String, dynamic>>[];
    if (raw is Map) {
      candidates.add(Map<String, dynamic>.from(raw));
    } else if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          candidates.add(Map<String, dynamic>.from(item));
        }
      }
    }

    return candidates.where((srv) {
      final urls = srv['urls'];
      if (urls is String) return urls.trim().isNotEmpty;
      if (urls is List) return urls.whereType<String>().isNotEmpty;
      return false;
    }).toList(growable: false);
  }
}
