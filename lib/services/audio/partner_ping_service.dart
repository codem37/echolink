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
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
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
      ),
    );
  }
  _localNotificationsInitialized = true;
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
  int _listenEpoch = 0;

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
    }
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

    _myPrefSub = null;
    _partnerPrefSub = null;
    _pingSub = null;
    _tokenRefreshSub = null;
    _fgMessageSub = null;

    await myPrefSub?.cancel();
    await partnerPrefSub?.cancel();
    await pingSub?.cancel();
    await tokenRefreshSub?.cancel();
    await fgMessageSub?.cancel();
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

    // Trigger Android background FCM wake-up via Worker POST /ping (best-effort).
    if (_workerBaseUrl.isNotEmpty && _getFirebaseIdToken != null) {
      unawaited(_notifyWorkerPing(
        pairId: pairId,
        targetUid: targetUid,
        pingId: pingId,
      ));
    }
    return 'Sent';
  }

  Future<void> _notifyWorkerPing({
    required String pairId,
    required String targetUid,
    required String pingId,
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
        if (respBody.isNotEmpty) {
          try {
            final parsed = jsonDecode(respBody);
            if (parsed is Map<String, dynamic> && parsed['sent'] == false) {
              sentFalse = true;
            }
          } catch (_) {}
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
  }) async {
    final platform = _resolvedPlatform();
    if (platform == null || _firestore == null) return;
    try {
      await (_ensureNotificationsInit?.call() ??
          ensurePingNotificationsInitialized());
      if (platform == 'ios') {
        if (_getApnsToken != null) {
          final apnsToken = await _getApnsToken();
          if (apnsToken == null || apnsToken.isEmpty) return;
        } else {
          String? apnsToken;
          for (var i = 0; i < 10; i++) {
            apnsToken = await FirebaseMessaging.instance.getAPNSToken();
            if (apnsToken != null && apnsToken.isNotEmpty) break;
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
          if (apnsToken == null || apnsToken.isEmpty) return;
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
    } catch (_) {
      // Non-fatal if Play Services / APNs / FCM unavailable.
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
  }

  Future<void> deletePushToken({
    required String pairId,
    required String uid,
  }) async {
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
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

  Future<void> deleteAndroidPushToken({
    required String pairId,
    required String uid,
  }) =>
      deletePushToken(pairId: pairId, uid: uid);
}
