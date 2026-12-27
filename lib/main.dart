import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';
import 'app/app_controller.dart';
import 'app/echolink_app.dart';
import 'core/config/app_config.dart';
import 'services/audio/partner_ping_service.dart';
import 'services/audio/platform_audio_service.dart';
import 'services/authentication/auth_service.dart';
import 'services/pairing/pairing_service.dart';
import 'services/webrtc/turn_credential_service.dart';
import 'services/webrtc/webrtc_audio_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  var firebaseConfigured = false;
  if (!AppConfig.forceLocalPreview) {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      firebaseConfigured = true;
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        FirebaseMessaging.onBackgroundMessage(
          echoLinkBackgroundMessagingHandler,
        );
      }
    } catch (_) {
      // Firebase has not been configured yet (e.g., missing google-services.json
      // or GoogleService-Info.plist). Fall back cleanly to Local Preview Mode.
      firebaseConfigured = false;
    }
  }

  final authService =
      firebaseConfigured ? FirebaseAuthService() : LocalPreviewAuthService();
  final pairingService = firebaseConfigured
      ? FirestorePairingService()
      : LocalPreviewPairingService();
  final webRtcService = WebRtcAudioService(
    firestore: firebaseConfigured ? FirebaseFirestore.instance : null,
    turnCredentialService: TurnCredentialService(),
    getFirebaseIdToken: authService.getIdToken,
  );
  final platformAudioService = PlatformAudioService();
  final partnerPingService = PartnerPingService(
    firestore: firebaseConfigured ? FirebaseFirestore.instance : null,
    platformAudioService: platformAudioService,
    getFirebaseIdToken: authService.getIdToken,
  );

  final controller = AppController(
    authService: authService,
    pairingService: pairingService,
    webRtcService: webRtcService,
    platformAudioService: platformAudioService,
    partnerPingService: partnerPingService,
    firebaseConfigured: firebaseConfigured,
  );

  runApp(EchoLinkApp(controller: controller));
}
