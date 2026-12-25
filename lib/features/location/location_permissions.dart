import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

class LocationPermissionResult {
  const LocationPermissionResult({
    required this.serviceEnabled,
    required this.foregroundGranted,
    required this.backgroundGranted,
    this.notificationsGranted = true,
  });

  final bool serviceEnabled;
  final bool foregroundGranted;
  final bool backgroundGranted;
  final bool notificationsGranted;
}

/// Cross-platform progressive location permission helper for Android (10–16)
/// and iOS (15+).
class LocationPermissions {
  LocationPermissions._();

  static const MethodChannel _channel = MethodChannel('com.echolink.app/location');

  static Future<LocationPermissionResult> check() async {
    if (kIsWeb) {
      return const LocationPermissionResult(
        serviceEnabled: false,
        foregroundGranted: false,
        backgroundGranted: false,
      );
    }
    if (Platform.isAndroid) {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      final fg = await Permission.locationWhenInUse.isGranted;
      final bg = await Permission.locationAlways.isGranted;
      final notif = await Permission.notification.isGranted;
      return LocationPermissionResult(
        serviceEnabled: serviceEnabled,
        foregroundGranted: fg,
        backgroundGranted: bg,
        notificationsGranted: notif,
      );
    }
    if (Platform.isIOS) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'checkLocationPermissions',
        );
        return LocationPermissionResult(
          serviceEnabled: raw?['serviceEnabled'] == true,
          foregroundGranted: raw?['foregroundGranted'] == true,
          backgroundGranted: raw?['backgroundGranted'] == true,
        );
      } catch (_) {
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        final perm = await Geolocator.checkPermission();
        return LocationPermissionResult(
          serviceEnabled: serviceEnabled,
          foregroundGranted: perm == LocationPermission.whileInUse ||
              perm == LocationPermission.always,
          backgroundGranted: perm == LocationPermission.always,
        );
      }
    }
    return const LocationPermissionResult(
      serviceEnabled: false,
      foregroundGranted: false,
      backgroundGranted: false,
    );
  }

  /// Requests foreground When-In-Use location and notification permissions
  /// in-app without navigating away to Android Settings mid-action.
  /// Background ("Allow all the time") status is checked so the UI can guide
  /// the user to Location Settings safely after sharing starts.
  static Future<LocationPermissionResult> requestProgressivePermissions() async {
    if (kIsWeb) {
      return const LocationPermissionResult(
        serviceEnabled: false,
        foregroundGranted: false,
        backgroundGranted: false,
      );
    }
    if (Platform.isAndroid) {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      final fgStatus = await Permission.locationWhenInUse.request();
      final bgGranted = await Permission.locationAlways.isGranted;
      var notifGranted = await Permission.notification.isGranted;
      if (!notifGranted) {
        final notifStatus = await Permission.notification.request();
        notifGranted = notifStatus.isGranted;
      }
      return LocationPermissionResult(
        serviceEnabled: serviceEnabled,
        foregroundGranted: fgStatus.isGranted,
        backgroundGranted: bgGranted,
        notificationsGranted: notifGranted,
      );
    }
    if (Platform.isIOS) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'requestLocationPermissions',
        );
        return LocationPermissionResult(
          serviceEnabled: raw?['serviceEnabled'] == true,
          foregroundGranted: raw?['foregroundGranted'] == true,
          backgroundGranted: raw?['backgroundGranted'] == true,
        );
      } catch (_) {
        return check();
      }
    }
    return const LocationPermissionResult(
      serviceEnabled: false,
      foregroundGranted: false,
      backgroundGranted: false,
    );
  }

  static Future<LocationPermissionResult> requestAndroidPermissions() =>
      requestProgressivePermissions();

  static Future<bool> openLocationAppSettings() => openAppSettings();

  static Future<bool> openBatteryOptimizationSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openBatteryOptimizationSettings',
      );
      return opened ?? false;
    } catch (_) {
      return openAppSettings();
    }
  }
}
