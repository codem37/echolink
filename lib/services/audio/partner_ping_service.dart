import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/config/webrtc_config.dart';
import '../../firebase_options.dart';
import 'platform_audio_service.dart';

const String _androidPingChannelId = 'echolink_partner_tone_v2';
const String _androidPingChannelName = 'Partner Tone';

/// In-memory + cross-handler deduplicator for incoming partner pings.
class PingDeduplicator {
  final Set<String> _seenIds = <String>{};
  Duration _serverClockOffset = Duration.zero;

  Duration get serverClockOffset => _serverClockOffset;

  void updateServerClockOffset(DateTime serverTime, {DateTime? localNow}) {
    final local = (localNow ?? DateTime.now()).toUtc();
    _serverClockOffset = serverTime.toUtc().difference(local);
  }

  bool shouldProcess({
    required String pingId,
    required DateTime? sentAt,
    DateTime? now,
    Duration maxAge = const Duration(seconds: 30),
  }) {
    if (pingId.isEmpty) return false;
    if (_seenIds.contains(pingId)) return false;
    final estimatedServerNow =
        (now ?? DateTime.now()).toUtc().add(_serverClockOffset);
    if (sentAt != null &&
        estimatedServerNow.difference(sentAt.toUtc()).abs() > maxAge) {
      return false;
    }
    _seenIds.add(pingId);
    if (_seenIds.length > 100) {
      _seenIds.remove(_seenIds.first);
    }
    return true;
  }
}

final PingDeduplicator sharedPingDeduplicator = PingDeduplicator();
final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();
bool _localNotificationsInitialized = false;

Future<void> ensurePingNotificationsInitialized() async {
  if (kIsWeb || _localNotificationsInitialized) return;
  if (!Platform.isAndroid && !Platform.isIOS) return;
  try {
    const androidInit = AndroidInitializationSettings('@drawable/ic_stat_echolink');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: true,
    );
    await _localNotifications.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
    );
    if (Platform.isAndroid) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _androidPingChannelId,
          _androidPingChannelName,
          description: 'Short partner tone alerts',
          importance: Importance.high,
          sound: RawResourceAndroidNotificationSound('echolink_tone'),
          playSound: true,
          enableVibration: true,
        ),
      );
    }
    _localNotificationsInitialized = true;
  } catch (err) {
    debugPrint('[EchoLink Ping] Notification init skipped: $err');
  }
}

/// Top-level background FCM handler for Android when app is backgrounded or killed.
@pragma('vm:entry-point')
Future<void> echoLinkBackgroundMessagingHandler(RemoteMessage message) async {
  if (kIsWeb || !Platform.isAndroid) return;
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  await handleAndroidPingRemoteMessage(message);
}

Future<void> handleAndroidPingRemoteMessage(
  RemoteMessage message, {
  bool showNotification = true,
  Future<void> Function()? onForegroundTone,
}) async {
  if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
  final data = message.data;
  if (data['type'] != 'partner_ping') return;
  final pingId = (data['pingId'] ?? '').toString();
  final sentAtMs = int.tryParse((data['sentAtMs'] ?? '').toString());
  final sentAt = sentAtMs != null
      ? DateTime.fromMillisecondsSinceEpoch(sentAtMs, isUtc: true)
      : null;
  if (message.sentTime != null) {
    sharedPingDeduplicator.updateServerClockOffset(message.sentTime!);
  }

  if (!sharedPingDeduplicator.shouldProcess(pingId: pingId, sentAt: sentAt)) {
    return;
  }
  if (!showNotification) {
    // App open: play bundled tone once with no banner.
    if (onForegroundTone != null) {
      await onForegroundTone();
    }
    return;
  }
  if (!Platform.isAndroid) {
    return;
  }

  await ensurePingNotificationsInitialized();
  await _localNotifications.show(
    pingId.hashCode & 0x7fffffff,
    'EchoLink',
    'Partner tone',
    const NotificationDetails(
      android: AndroidNotificationDetails(
        _androidPingChannelId,
        _androidPingChannelName,
        channelDescription: 'Short partner tone alerts',
        importance: Importance.high,
        priority: Priority.high,
        sound: RawResourceAndroidNotificationSound('echolink_tone'),
        playSound: true,
      ),
    ),
  );
}

/// Manages partner tone preferences, sending/receiving tones, and FCM tokens.
class PartnerPingService {
  PartnerPingService({
    FirebaseFirestore? firestore,
    PlatformAudioService? platformAudioService,
    Future<String?> Function()? getFirebaseIdToken,
    String? workerBaseUrl,
    String? platformOverride,
    Future<String?> Function()? getFcmToken,
    Future<String?> Function()? getApnsToken,
    Stream<String>? onTokenRefreshStream,
    Future<void> Function()? ensureNotificationsInit,
  })  : _firestore = firestore,
        _platformAudioService = platformAudioService ?? PlatformAudioService(),
        _getFirebaseIdToken = getFirebaseIdToken,
        _workerBaseUrl = workerBaseUrl ?? _deriveWorkerBaseUrl(),
        _platformOverride = platformOverride,
        _getFcmToken = getFcmToken,
        _getApnsToken = getApnsToken,
        _onTokenRefreshStream = onTokenRefreshStream,
        _ensureNotificationsInit = ensureNotificationsInit;

  final FirebaseFirestore? _firestore;
  final PlatformAudioService _platformAudioService;
  final Future<String?> Function()? _getFirebaseIdToken;
  final String _workerBaseUrl;
  final String? _platformOverride;
  final Future<String?> Function()? _getFcmToken;
  final Future<String?> Function()? _getApnsToken;
  final Stream<String>? _onTokenRefreshStream;
  final Future<void> Function()? _ensureNotificationsInit;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _myPrefSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _partnerPrefSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _pingSub;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _fgMessageSub;
  StreamSubscription<RemoteMessage>? _msgOpenedSub;
  int _listenEpoch = 0;
  String? _lastSavedPairId;
  String? _lastSavedUid;
  String? _lastSavedToken;
  String? _lastSavedPlatform;
  bool _apnsUnavailable = false;

  static final RegExp barkKeyRegex = RegExp(r'^[A-Za-z0-9_-]{8,128}$');
  static final RegExp barkSoundRegex = RegExp(r'^[A-Za-z0-9._-]{0,64}$');

  static String _deriveWorkerBaseUrl() {
    final turnUrl = WebRtcConfig.turnCredentialUrl;
    if (turnUrl.isEmpty) return '';
    final uri = Uri.tryParse(turnUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
  }

  Future<void> startListening({
    required String pairId,
    required String myUid,
    required String partnerUid,
    required bool Function() isAppForeground,
    required void Function(bool myAllows) onMyPrefChanged,
    required void Function(bool partnerAllows) onPartnerPrefChanged,
  }) async {
    final epoch = ++_listenEpoch;
    await _cancelSubscriptions();
    if (epoch != _listenEpoch) return;
    final fs = _firestore;
    if (fs == null) return;

    _myPrefSub = fs
        .collection('pairs')
        .doc(pairId)
        .collection('pingPrefs')
        .doc(myUid)
        .snapshots()
        .listen(
      (snap) {
        final data = snap.data();
        final enabled = data?['allowPartnerTones'] == true;
        final updatedAt = data?['updatedAt'];
        if (!snap.metadata.isFromCache && updatedAt is Timestamp) {
          sharedPingDeduplicator.updateServerClockOffset(updatedAt.toDate());
        }
        onMyPrefChanged(enabled);
      },
      onError: (Object err, StackTrace _) {
        debugPrint('[EchoLink Ping] myPref listener error: $err');
      },
    );

    _partnerPrefSub = fs
        .collection('pairs')
        .doc(pairId)
        .collection('pingPrefs')
        .doc(partnerUid)
        .snapshots()
        .listen(
      (snap) {
        final enabled = snap.data()?['allowPartnerTones'] == true;
        onPartnerPrefChanged(enabled);
      },
      onError: (Object err, StackTrace _) {
        debugPrint('[EchoLink Ping] partnerPref listener error: $err');
      },
    );

    _pingSub = fs
        .collection('pairs')
        .doc(pairId)
        .collection('pings')
        .doc(myUid)
        .snapshots()
        .listen(
      (snap) async {
        final data = snap.data();
        if (data == null) return;
        final senderUid = data['senderUid'] as String?;
        final pingId = data['pingId'] as String? ?? '';
        final ts = data['sentAt'];
        final sentAt = ts is Timestamp ? ts.toDate() : null;
        if (senderUid != partnerUid) return;
        if (!sharedPingDeduplicator.shouldProcess(
          pingId: pingId,
          sentAt: sentAt,
        )) {
          return;
        }

        final plat = _resolvedPlatform();
        if (isAppForeground()) {
          // App open: play bundled tone once with no banner.
          await _platformAudioService.playBundledTone();
        } else if (plat == 'android' || plat == 'ios') {
          // Backgrounded/closed Android & iOS receive their audible alert via FCM/APNs push;
          // skip playing a second local notification or bundled tone from Firestore.
          return;
        } else {
          await _platformAudioService.playBundledTone();
        }
      },
      onError: (Object err, StackTrace _) {
        debugPrint('[EchoLink Ping] incoming ping listener error: $err');
      },
    );

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      if (Platform.isIOS) {
        unawaited(
          FirebaseMessaging.instance
              .setForegroundNotificationPresentationOptions(
                alert: false,
                badge: false,
                sound: false,
              )
              .catchError((Object _) {}),
        );
      }
      _fgMessageSub = FirebaseMessaging.onMessage.listen((msg) {
        // Whichever path (FCM or Firestore) arrives first plays the tone once.
        unawaited(handleAndroidPingRemoteMessage(
          msg,
          showNotification: !isAppForeground(),
          onForegroundTone: _platformAudioService.playBundledTone,
        ));
      });
      _msgOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen(_markOpenedPingSeen);
      unawaited(
        FirebaseMessaging.instance
            .getInitialMessage()
            .then((msg) {
              if (msg != null) _markOpenedPingSeen(msg);
            })
            .catchError((Object _) {}),
      );
    }
  }

  void _markOpenedPingSeen(RemoteMessage message) {
    final data = message.data;
    if (data['type'] != 'partner_ping') return;
    final pingId = (data['pingId'] ?? '').toString();
    if (pingId.isEmpty) return;
    final sentAtMs = int.tryParse((data['sentAtMs'] ?? '').toString());
    final sentAt = sentAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(sentAtMs, isUtc: true)
        : null;
    sharedPingDeduplicator.shouldProcess(pingId: pingId, sentAt: sentAt);
  }

  Future<void> stopListening() async {
    _listenEpoch++;
    await _cancelSubscriptions();
  }

  Future<void> _cancelSubscriptions() async {
    final myPrefSub = _myPrefSub;
    final partnerPrefSub = _partnerPrefSub;
    final pingSub = _pingSub;
    final tokenRefreshSub = _tokenRefreshSub;
    final fgMessageSub = _fgMessageSub;
    final msgOpenedSub = _msgOpenedSub;

    _myPrefSub = null;
    _partnerPrefSub = null;
    _pingSub = null;
    _tokenRefreshSub = null;
    _fgMessageSub = null;
    _msgOpenedSub = null;

    await myPrefSub?.cancel();
    await partnerPrefSub?.cancel();
    await pingSub?.cancel();
    await tokenRefreshSub?.cancel();
    await fgMessageSub?.cancel();
    await msgOpenedSub?.cancel();
  }

  Future<void> setAllowPartnerTones({
    required String pairId,
    required String uid,
    required bool enabled,
  }) async {
    final fs = _firestore;
    if (fs == null) return;
    await fs
        .collection('pairs')
        .doc(pairId)
        .collection('pingPrefs')
        .doc(uid)
        .set(
      <String, dynamic>{
        'allowPartnerTones': enabled,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  Future<String> sendTone({
    required String pairId,
    required String senderUid,
    required String targetUid,
    void Function(String message)? onStatusFeedback,
  }) async {
    final fs = _firestore;
    if (fs == null) {
      throw StateError('Tone alerts require Firebase.');
    }
    final pingId =
        '${senderUid}_${DateTime.now().millisecondsSinceEpoch}';
    await fs.collection('pairs').doc(pairId).collection('pings').doc(targetUid).set(
      <String, dynamic>{
        'senderUid': senderUid,
        'pingId': pingId,
        'sentAt': FieldValue.serverTimestamp(),
      },
    );

    // Trigger background FCM/APNs push via Worker POST /ping (best-effort).
    if (_workerBaseUrl.isNotEmpty && _getFirebaseIdToken != null) {
      unawaited(_notifyWorkerPing(
        pairId: pairId,
        targetUid: targetUid,
        pingId: pingId,
        onStatusFeedback: onStatusFeedback,
      ));
    }
    return 'Sent';
  }

  Future<void> _notifyWorkerPing({
    required String pairId,
    required String targetUid,
    required String pingId,
    void Function(String message)? onStatusFeedback,
  }) async {
    try {
      final token = await _getFirebaseIdToken?.call();
      if (token == null || token.isEmpty) return;
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse('$_workerBaseUrl/ping'));
        req.headers.set('Authorization', 'Bearer $token');
        req.headers.set('Content-Type', 'application/json');
        req.write(jsonEncode(<String, dynamic>{
          'pairId': pairId,
          'targetUid': targetUid,
          'pingId': pingId,
        }));
        final res = await req.close();
        final respBody = await utf8.decodeStream(res);
        var sentFalse = false;
        var invalidToken = false;
        var webPushInvalid = false;
        if (respBody.isNotEmpty) {
          try {
            final parsed = jsonDecode(respBody);
            if (parsed is Map<String, dynamic>) {
              if (parsed['sent'] == false) sentFalse = true;
              if (parsed['invalidToken'] == true) invalidToken = true;
              final channels = parsed['channels'];
              if (channels is Map<String, dynamic>) {
                final wp = channels['webPush'];
                if (wp is Map<String, dynamic> && wp['invalidToken'] == true) {
                  webPushInvalid = true;
                }
              }
            }
          } catch (_) {}
        }
        if (webPushInvalid) {
          onStatusFeedback?.call(
            "Partner's Safari Web Push expired—ask them to reconnect in Settings.",
          );
        } else if (invalidToken) {
          onStatusFeedback?.call(
            "Partner's notifications need refresh—ask them to open EchoLink once.",
          );
        }
        if (res.statusCode < 200 || res.statusCode >= 300 || sentFalse) {
          debugPrint(
            '[EchoLink Ping] POST /ping HTTP ${res.statusCode}: $respBody',
          );
        }
      } finally {
        client.close();
      }
    } catch (err) {
      debugPrint('[EchoLink Ping] POST /ping error: $err');
    }
  }

  String? _resolvedPlatform() {
    if (_platformOverride != null) return _platformOverride;
    if (kIsWeb) return null;
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return null;
  }

  Future<void> registerPushToken({
    required String pairId,
    required String uid,
    bool forceApnsRetry = false,
  }) async {
    final platform = _resolvedPlatform();
    if (platform == null || _firestore == null) return;
    if (_lastSavedPairId == pairId &&
        _lastSavedUid == uid &&
        _lastSavedPlatform == 'ios_bark') {
      // Preserve user-configured Bark relay instead of overwriting it.
      return;
    }
    try {
      await (_ensureNotificationsInit?.call() ??
          ensurePingNotificationsInitialized());
      if (platform == 'ios') {
        if (_apnsUnavailable && !forceApnsRetry) {
          return;
        }
        if (_getApnsToken != null) {
          final apnsToken = await _getApnsToken();
          if (apnsToken == null || apnsToken.isEmpty) {
            _apnsUnavailable = true;
            debugPrint('[EchoLink Ping] APNs token unavailable; skipping FCM registration.');
            return;
          }
          _apnsUnavailable = false;
        } else {
          String? apnsToken;
          for (var i = 0; i < 3; i++) {
            apnsToken = await FirebaseMessaging.instance.getAPNSToken();
            if (apnsToken != null && apnsToken.isNotEmpty) break;
            await Future<void>.delayed(const Duration(milliseconds: 400));
          }
          if (apnsToken == null || apnsToken.isEmpty) {
            _apnsUnavailable = true;
            debugPrint('[EchoLink Ping] APNs token unavailable (expected on unsigned/sideloaded iOS).');
            return;
          }
          _apnsUnavailable = false;
        }
      }

      final token = _getFcmToken != null
          ? await _getFcmToken()
          : await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        await _savePushToken(
          pairId: pairId,
          uid: uid,
          token: token,
          platform: platform,
        );
      }
      await _tokenRefreshSub?.cancel();
      final refreshStream =
          _onTokenRefreshStream ?? FirebaseMessaging.instance.onTokenRefresh;
      _tokenRefreshSub = refreshStream.listen((newToken) {
        if (newToken.isNotEmpty) {
          unawaited(_savePushToken(
            pairId: pairId,
            uid: uid,
            token: newToken,
            platform: platform,
          ));
        }
      });
    } catch (err) {
      debugPrint('[EchoLink Ping] Push token registration skipped: $err');
    }
  }

  Future<void> registerAndroidPushToken({
    required String pairId,
    required String uid,
  }) =>
      registerPushToken(pairId: pairId, uid: uid);

  Future<void> _savePushToken({
    required String pairId,
    required String uid,
    required String token,
    required String platform,
  }) async {
    if (_lastSavedPairId == pairId &&
        _lastSavedUid == uid &&
        _lastSavedToken == token &&
        _lastSavedPlatform == platform) {
      return;
    }
    await _firestore!
        .collection('pairs')
        .doc(pairId)
        .collection('pushTokens')
        .doc(uid)
        .set(<String, dynamic>{
      'token': token,
      'platform': platform,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _lastSavedPairId = pairId;
    _lastSavedUid = uid;
    _lastSavedToken = token;
    _lastSavedPlatform = platform;
  }

  Future<void> deletePushToken({
    required String pairId,
    required String uid,
  }) async {
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _lastSavedPairId = null;
    _lastSavedUid = null;
    _lastSavedToken = null;
    _lastSavedPlatform = null;
    _apnsUnavailable = false;
    final platform = _resolvedPlatform();
    if (platform == null || _firestore == null) return;
    try {
      await _firestore
          .collection('pairs')
          .doc(pairId)
          .collection('pushTokens')
          .doc(uid)
          .delete();
    } catch (_) {
      // Best-effort cleanup when pair is already revoked or offline.
    }
  }

  Future<({bool enabled, DateTime? updatedAt})> fetchWebPushStatus({
    required String pairId,
  }) async {
    if (_workerBaseUrl.isEmpty || _getFirebaseIdToken == null) {
      return (enabled: false, updatedAt: null);
    }
    final token = await _getFirebaseIdToken();
    if (token == null || token.isEmpty) {
      return (enabled: false, updatedAt: null);
    }
    final client = HttpClient();
    try {
      final uri = Uri.parse(
        '$_workerBaseUrl/webpush/my-status?pairId=${Uri.encodeQueryComponent(pairId)}',
      );
      final req = await client.getUrl(uri);
      req.headers.set('Authorization', 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (enabled: false, updatedAt: null);
      }
      return parseWebPushStatusResponse(body);
    } catch (_) {
      return (enabled: false, updatedAt: null);
    } finally {
      client.close();
    }
  }

  static ({bool enabled, DateTime? updatedAt}) parseWebPushStatusResponse(
    String rawBody,
  ) {
    final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
    final wp = decoded['webPush'];
    if (wp is Map<String, dynamic>) {
      final enabled = wp['enabled'] == true;
      final ts = wp['updatedAt'] as String?;
      return (
        enabled: enabled,
        updatedAt: ts != null ? DateTime.tryParse(ts) : null,
      );
    }
    return (enabled: false, updatedAt: null);
  }

  Future<({String code, DateTime expiresAt, String setupUrl})>
      createWebPushPairCode({
    required String pairId,
  }) async {
    if (_workerBaseUrl.isEmpty || _getFirebaseIdToken == null) {
      throw StateError('Worker URL or auth token is not configured.');
    }
    final token = await _getFirebaseIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('Sign in required.');
    }
    final client = HttpClient();
    try {
      final req =
          await client.postUrl(Uri.parse('$_workerBaseUrl/webpush/pair-code'));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('Content-Type', 'application/json');
      req.write(jsonEncode({'pairId': pairId}));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StateError('HTTP ${res.statusCode}: $body');
      }
      return parseWebPushPairCodeResponse(body);
    } finally {
      client.close();
    }
  }

  static ({String code, DateTime expiresAt, String setupUrl})
      parseWebPushPairCodeResponse(String rawBody) {
    final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
    final code = (decoded['code'] as String? ?? '').trim();
    final expiresAt = DateTime.parse(decoded['expiresAt'] as String);
    final setupUrl = (decoded['setupUrl'] as String? ?? '').trim();
    if (code.isEmpty || setupUrl.isEmpty) {
      throw StateError('Invalid pair code response.');
    }
    return (code: code, expiresAt: expiresAt, setupUrl: setupUrl);
  }

  Future<void> disconnectWebPush({required String pairId}) async {
    if (_workerBaseUrl.isEmpty || _getFirebaseIdToken == null) return;
    final token = await _getFirebaseIdToken();
    if (token == null || token.isEmpty) return;
    final client = HttpClient();
    try {
      final req = await client
          .postUrl(Uri.parse('$_workerBaseUrl/webpush/unsubscribe'));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('Content-Type', 'application/json');
      req.write(jsonEncode({'pairId': pairId}));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
    } finally {
      client.close();
    }
  }

  Future<({String? barkKey, String? sound, bool timeSensitive})>
      loadMyBarkConfig({
    required String pairId,
    required String uid,
  }) async {
    final fs = _firestore;
    if (fs == null) {
      return (barkKey: null, sound: null, timeSensitive: false);
    }
    try {
      final snap = await fs
          .collection('pairs')
          .doc(pairId)
          .collection('pushRelays')
          .doc(uid)
          .get();
      final bark = snap.data()?['bark'];
      if (bark is! Map<String, dynamic> || bark['enabled'] != true) {
        return (barkKey: null, sound: null, timeSensitive: false);
      }
      final key = (bark['deviceKey'] as String?)?.trim();
      final sound = (bark['sound'] as String?)?.trim();
      final timeSensitive = bark['timeSensitive'] == true;
      return (barkKey: key, sound: sound, timeSensitive: timeSensitive);
    } catch (_) {
      return (barkKey: null, sound: null, timeSensitive: false);
    }
  }

  Future<void> saveBarkConfig({
    required String pairId,
    required String uid,
    required String barkKey,
    String? sound,
    bool timeSensitive = false,
  }) async {
    final fs = _firestore;
    if (fs == null) return;
    final trimmedKey = barkKey.trim();
    if (trimmedKey.isEmpty) {
      await fs
          .collection('pairs')
          .doc(pairId)
          .collection('pushRelays')
          .doc(uid)
          .delete();
      return;
    }
    if (!barkKeyRegex.hasMatch(trimmedKey)) {
      throw ArgumentError(
        'Bark key must be 8-128 letters, numbers, "-" or "_".',
      );
    }
    final trimmedSound = sound?.trim() ?? '';
    if (trimmedSound.isNotEmpty && !barkSoundRegex.hasMatch(trimmedSound)) {
      throw ArgumentError(
        'Bark sound must be 1-64 letters, numbers, ".", "-" or "_".',
      );
    }
    await fs
        .collection('pairs')
        .doc(pairId)
        .collection('pushRelays')
        .doc(uid)
        .set(<String, dynamic>{
      'bark': <String, dynamic>{
        'enabled': true,
        'deviceKey': trimmedKey,
        'sound': trimmedSound,
        'timeSensitive': timeSensitive,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<String> sendTestBarkAlert({
    required String barkKey,
    String? sound,
    bool timeSensitive = false,
    String? barkBaseUrl,
  }) async {
    final trimmedKey = barkKey.trim();
    if (!barkKeyRegex.hasMatch(trimmedKey)) {
      throw ArgumentError(
        'Bark key must be 8-128 letters, numbers, "-" or "_".',
      );
    }
    final trimmedSound = sound?.trim() ?? '';
    if (trimmedSound.isNotEmpty && !barkSoundRegex.hasMatch(trimmedSound)) {
      throw ArgumentError(
        'Bark sound must be 1-64 letters, numbers, ".", "-" or "_".',
      );
    }
    final client = HttpClient();
    try {
      if (barkBaseUrl == null &&
          _workerBaseUrl.isNotEmpty &&
          _getFirebaseIdToken != null) {
        final token = await _getFirebaseIdToken();
        if (token != null && token.isNotEmpty) {
          final req =
              await client.postUrl(Uri.parse('$_workerBaseUrl/bark/test'));
          req.headers.set('Authorization', 'Bearer $token');
          req.headers.set('Content-Type', 'application/json');
          req.write(jsonEncode(<String, dynamic>{
            'deviceKey': trimmedKey,
            'sound': trimmedSound,
            'timeSensitive': timeSensitive,
          }));
          final res = await req.close().timeout(const Duration(seconds: 10));
          final body = await utf8.decodeStream(res);
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw StateError('Bark HTTP ${res.statusCode}: $body');
          }
          return 'Test alert sent';
        }
      }
      final base = (barkBaseUrl ?? 'https://api.day.app')
          .trim()
          .replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/${Uri.encodeComponent(trimmedKey)}');
      final req = await client.postUrl(uri);
      req.headers.set('Content-Type', 'application/json');
      req.write(jsonEncode(<String, dynamic>{
        'title': 'EchoLink',
        'body': 'Partner tone test',
        'group': 'echolink',
        if (trimmedSound.isNotEmpty) 'sound': trimmedSound,
        if (timeSensitive) 'level': 'timeSensitive',
      }));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StateError('Bark HTTP ${res.statusCode}: $body');
      }
      return 'Test alert sent';
    } finally {
      client.close();
    }
  }

  Future<void> deleteAndroidPushToken({
    required String pairId,
    required String uid,
  }) =>
      deletePushToken(pairId: pairId, uid: uid);
}
