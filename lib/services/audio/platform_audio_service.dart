import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Snapshot of runtime permissions relevant to EchoLink.
class EchoPermissionStatus {
  const EchoPermissionStatus({
    required this.microphoneGranted,
    required this.notificationsGranted,
    required this.bluetoothGranted,
  });

  final bool microphoneGranted;
  final bool notificationsGranted;
  final bool bluetoothGranted;
}

/// Coordinates runtime permissions, Android foreground microphone service,
/// and iOS AVAudioSession configuration via a native MethodChannel.
class PlatformAudioService {
  static const MethodChannel _channel = MethodChannel('com.echolink.app/audio');

  VoidCallback? onNotificationStopRequested;
  void Function(bool bluetoothActive)? onAudioRouteChanged;
  void Function(String reason)? onAudioInterrupted;

  void initializeHandlers() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onStopSharingRequested':
          onNotificationStopRequested?.call();
          break;
        case 'onAudioRouteChanged':
          final args = call.arguments as Map<dynamic, dynamic>?;
          final bt = args?['bluetoothActive'] as bool? ?? false;
          onAudioRouteChanged?.call(bt);
          break;
        case 'onAudioInterrupted':
          final args = call.arguments as Map<dynamic, dynamic>?;
          final reason = args?['reason'] as String? ?? 'interrupted';
          onAudioInterrupted?.call(reason);
          break;
      }
    });
  }

  Future<EchoPermissionStatus> checkPermissions() async {
    if (kIsWeb) {
      return const EchoPermissionStatus(
        microphoneGranted: false,
        notificationsGranted: false,
        bluetoothGranted: false,
      );
    }
    final mic = await Permission.microphone.isGranted;
    final notif = Platform.isAndroid
        ? await Permission.notification.isGranted
        : true;
    final bt = Platform.isAndroid
        ? await Permission.bluetoothConnect.isGranted
        : true;
    return EchoPermissionStatus(
      microphoneGranted: mic,
      notificationsGranted: notif,
      bluetoothGranted: bt,
    );
  }

  Future<bool> requestMicrophonePermission() async {
    if (kIsWeb) return false;
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<bool> requestNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    final status = await Permission.notification.request();
    return status.isGranted;
  }

  Future<bool> requestBluetoothPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    final status = await Permission.bluetoothConnect.request();
    return status.isGranted;
  }

  Future<void> openSystemSettings() => openAppSettings();

  /// Starts the Android foreground microphone service (with ongoing
  /// notification + Stop button) or configures iOS AVAudioSession for
  /// playAndRecord + Bluetooth.
  Future<bool> startTransmitterBackgroundSession({
    required String partnerName,
  }) async {
    if (kIsWeb) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'startTransmitterSession',
        <String, dynamic>{'partnerName': partnerName},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Configures iOS AVAudioSession for listener playback (or Android audio mode).
  Future<bool> startListenerAudioSession() async {
    if (kIsWeb) return false;
    try {
      final result = await _channel.invokeMethod<bool>('startListenerSession');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Stops the Android foreground service and deactivates iOS AVAudioSession.
  Future<void> stopAudioSession() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('stopAudioSession');
    } on MissingPluginException {
      // Ignored on platforms without native handler (e.g. Windows desktop).
    } on PlatformException {
      // Best-effort cleanup.
    }
  }
}
