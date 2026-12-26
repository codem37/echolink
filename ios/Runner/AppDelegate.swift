import AVFoundation
import CoreLocation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate {
  private var audioChannel: FlutterMethodChannel?
  private var locationChannel: FlutterMethodChannel?
  private var locationManager: CLLocationManager?
  private var isLocationSharingActive = false
  private var pendingLocationPermissionResult: FlutterResult?
  /// Tracks the active EchoLink role (`true` = Person A transmitter, `false` = Person B listener, `nil` = idle).
  private var activeRoleIsTransmitter: Bool?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    observeAudioSessionEvents()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "EchoLinkAudio")
    if let messenger = registrar?.messenger() {
      audioChannel = FlutterMethodChannel(name: "com.echolink.app/audio", binaryMessenger: messenger)
      audioChannel?.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "startTransmitterSession":
          result(self?.configureAudioSession(isTransmitter: true) ?? false)
        case "startListenerSession":
          result(self?.configureAudioSession(isTransmitter: false) ?? false)
        case "reactivateAudioSession":
          let args = call.arguments as? [String: Any]
          let isTransmitter = args?["isTransmitter"] as? Bool ?? (self?.activeRoleIsTransmitter ?? false)
          result(self?.configureAudioSession(isTransmitter: isTransmitter) ?? false)
        case "stopAudioSession":
          self?.deactivateAudioSession()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }

      locationChannel = FlutterMethodChannel(name: "com.echolink.app/location", binaryMessenger: messenger)
      locationChannel?.setMethodCallHandler { [weak self] call, result in
        self?.handleLocationMethodCall(call, result: result)
      }
    }
  }

  private func configureAudioSession(isTransmitter: Bool) -> Bool {
    activeRoleIsTransmitter = isTransmitter
    let session = AVAudioSession.sharedInstance()
    do {
      if isTransmitter {
        try session.setCategory(
          .playAndRecord,
          mode: .voiceChat,
          options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
        )
      } else {
        try session.setCategory(
          .playback,
          mode: .voiceChat,
          options: [.allowBluetoothA2DP]
        )
      }
      try session.setActive(true)
      reportCurrentRoute(reason: "configured")
      return true
    } catch {
      return false
    }
  }

  private func deactivateAudioSession() {
    activeRoleIsTransmitter = nil
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func observeAudioSessionEvents() {
    let center = NotificationCenter.default
    center.addObserver(
      self,
      selector: #selector(handleInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleMediaServicesReset(_:)),
      name: AVAudioSession.mediaServicesWereResetNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleDidEnterBackground(_:)),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleDidBecomeActive(_:)),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
  }

  @objc private func handleInterruption(_ notification: Notification) {
    guard
      let info = notification.userInfo,
      let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else { return }

    if type == .began {
      audioChannel?.invokeMethod(
        "onAudioInterrupted",
        arguments: [
          "type": "began",
          "reason": "system_interruption",
          "shouldResume": false,
          "reactivated": false,
        ]
      )
      return
    }

    // Interruption ended: inspect AVAudioSessionInterruptionOptionKey.shouldResume
    let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
    let shouldResume = options.contains(.shouldResume)

    var reactivated = false
    if shouldResume, let isTransmitter = activeRoleIsTransmitter {
      reactivated = configureAudioSession(isTransmitter: isTransmitter)
    }

    audioChannel?.invokeMethod(
      "onAudioInterrupted",
      arguments: [
        "type": "ended",
        "reason": shouldResume ? "resumable" : "not_resumable",
        "shouldResume": shouldResume,
        "reactivated": reactivated,
      ]
    )
  }

  @objc private func handleRouteChange(_ notification: Notification) {
    let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
    let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
    let reasonLabel: String
    switch reason {
    case .newDeviceAvailable:
      reasonLabel = "new_device"
    case .oldDeviceUnavailable:
      reasonLabel = "device_removed"
    case .categoryChange:
      reasonLabel = "category_change"
    case .override:
      reasonLabel = "override"
    default:
      reasonLabel = "other"
    }
    reportCurrentRoute(reason: reasonLabel)
  }

  @objc private func handleMediaServicesReset(_ notification: Notification) {
    audioChannel?.invokeMethod(
      "onAudioInterrupted",
      arguments: [
        "type": "began",
        "reason": "media_services_reset",
        "shouldResume": false,
        "reactivated": false,
      ]
    )
    if let isTransmitter = activeRoleIsTransmitter {
      let reactivated = configureAudioSession(isTransmitter: isTransmitter)
      audioChannel?.invokeMethod(
        "onAudioInterrupted",
        arguments: [
          "type": "ended",
          "reason": "media_services_reset",
          "shouldResume": reactivated,
          "reactivated": reactivated,
        ]
      )
    }
  }

  @objc private func handleDidEnterBackground(_ notification: Notification) {
    audioChannel?.invokeMethod("onAppLifecycleChanged", arguments: ["state": "background"])
  }

  @objc private func handleDidBecomeActive(_ notification: Notification) {
    if let isTransmitter = activeRoleIsTransmitter {
      _ = configureAudioSession(isTransmitter: isTransmitter)
    }
    audioChannel?.invokeMethod("onAppLifecycleChanged", arguments: ["state": "foreground"])
  }

  private func reportCurrentRoute(reason: String) {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    let btActive = outputs.contains {
      $0.portType == .bluetoothHFP ||
      $0.portType == .bluetoothA2DP ||
      $0.portType == .bluetoothLE
    }
    audioChannel?.invokeMethod(
      "onAudioRouteChanged",
      arguments: [
        "bluetoothActive": btActive,
        "reason": reason,
      ]
    )
  }

  // MARK: - Core Location Background Sharing

  private func ensureLocationManager() -> CLLocationManager {
    if let existing = locationManager {
      return existing
    }
    let manager = CLLocationManager()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = 10
    manager.pausesLocationUpdatesAutomatically = false
    locationManager = manager
    return manager
  }

  private func currentLocationPermissionMap(_ manager: CLLocationManager) -> [String: Any] {
    let status: CLAuthorizationStatus
    if #available(iOS 14.0, *) {
      status = manager.authorizationStatus
    } else {
      status = CLLocationManager.authorizationStatus()
    }
    let fg = (status == .authorizedWhenInUse || status == .authorizedAlways)
    let bg = (status == .authorizedAlways)
    return [
      "serviceEnabled": CLLocationManager.locationServicesEnabled(),
      "foregroundGranted": fg,
      "backgroundGranted": bg,
    ]
  }

  private func handleLocationMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let manager = ensureLocationManager()
    switch call.method {
    case "checkLocationPermissions":
      result(currentLocationPermissionMap(manager))

    case "requestLocationPermissions":
      let status: CLAuthorizationStatus
      if #available(iOS 14.0, *) {
        status = manager.authorizationStatus
      } else {
        status = CLLocationManager.authorizationStatus()
      }
      if status == .authorizedAlways || status == .denied || status == .restricted {
        result(currentLocationPermissionMap(manager))
        return
      }
      pendingLocationPermissionResult = result
      if status == .notDetermined {
        manager.requestWhenInUseAuthorization()
      } else if status == .authorizedWhenInUse {
        manager.requestAlwaysAuthorization()
        // Resolve immediately; iOS may defer or suppress the Always prompt until later.
        pendingLocationPermissionResult = nil
        result(currentLocationPermissionMap(manager))
      }

    case "startLocationSharing":
      let status: CLAuthorizationStatus
      if #available(iOS 14.0, *) {
        status = manager.authorizationStatus
      } else {
        status = CLLocationManager.authorizationStatus()
      }
      guard status == .authorizedWhenInUse || status == .authorizedAlways else {
        result(false)
        return
      }
      manager.desiredAccuracy = kCLLocationAccuracyBest
      manager.distanceFilter = 10
      manager.pausesLocationUpdatesAutomatically = false
      manager.allowsBackgroundLocationUpdates = true
      manager.showsBackgroundLocationIndicator = false
      isLocationSharingActive = true
      manager.startUpdatingLocation()
      result(true)

    case "stopLocationSharing":
      isLocationSharingActive = false
      manager.stopUpdatingLocation()
      manager.allowsBackgroundLocationUpdates = false
      result(true)

    case "getLocationServiceState":
      result([
        "isSharing": isLocationSharingActive,
      ])

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status: CLAuthorizationStatus
    if #available(iOS 14.0, *) {
      status = manager.authorizationStatus
    } else {
      status = CLLocationManager.authorizationStatus()
    }
    if let pending = pendingLocationPermissionResult, status != .notDetermined {
      pendingLocationPermissionResult = nil
      pending(currentLocationPermissionMap(manager))
    }
    if isLocationSharingActive {
      manager.allowsBackgroundLocationUpdates = (status == .authorizedWhenInUse || status == .authorizedAlways)
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard isLocationSharingActive, let latest = locations.last else { return }
    guard latest.horizontalAccuracy >= 0 else { return }
    locationChannel?.invokeMethod(
      "onNativeLocation",
      arguments: [
        "latitude": latest.coordinate.latitude,
        "longitude": latest.coordinate.longitude,
        "accuracy": latest.horizontalAccuracy,
        "recordedAtMs": Int64(latest.timestamp.timeIntervalSince1970 * 1000.0),
      ]
    )
  }
}
