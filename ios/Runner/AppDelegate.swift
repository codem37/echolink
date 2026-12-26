import AVFoundation
import CallKit
import CoreLocation
import Flutter
import PushKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, CLLocationManagerDelegate, CXProviderDelegate, CXCallObserverDelegate, PKPushRegistryDelegate {
  private var audioChannel: FlutterMethodChannel?
  private var locationChannel: FlutterMethodChannel?
  private var locationManager: CLLocationManager?
  private var isLocationSharingActive = false
  private var pendingLocationPermissionResult: FlutterResult?
  /// Tracks the active EchoLink role (`true` = Person A transmitter, `false` = Person B listener, `nil` = idle).
  private var activeRoleIsTransmitter: Bool?

  private var callProvider: CXProvider?
  private let callController = CXCallController()
  private let callObserver = CXCallObserver()
  private var activeCallUUID: UUID?
  private var pendingCallKitAnswer = false
  private var endingCallFromApp = false
  private var voipRegistry: PKPushRegistry?
  private var voipPushTokenHex: String?
  private var tonePlayer: AVAudioPlayer?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    observeAudioSessionEvents()
    setupCallKitAndPushKit()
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
          self?.endActiveCallKitCall()
          result(nil)
        case "reportOutgoingCall":
          let args = call.arguments as? [String: Any]
          let partnerName = args?["partnerName"] as? String ?? "EchoLink Partner"
          self?.startOutgoingCallKitCall(partnerName: partnerName)
          result(true)
        case "reportCallConnected":
          if let uuid = self?.activeCallUUID {
            self?.callProvider?.reportOutgoingCall(with: uuid, connectedAt: Date())
          }
          result(true)
        case "setAudioRoute":
          let args = call.arguments as? [String: Any]
          let route = args?["route"] as? String ?? "earpiece"
          let session = AVAudioSession.sharedInstance()
          if route == "loudspeaker" {
            try? session.overrideOutputAudioPort(.speaker)
          } else {
            try? session.overrideOutputAudioPort(.none)
          }
          result(nil)
        case "getVoipToken":
          result(self?.voipPushTokenHex)
        case "isExternalCallActive":
          result(self?.hasActiveExternalCall() ?? false)
        case "playBundledTone":
          self?.playBundledTone()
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
    if hasActiveExternalCall() {
      // Never fight for AVAudioSession activation against an ongoing Phone/WhatsApp/FaceTime call.
      return false
    }
    activeRoleIsTransmitter = isTransmitter
    let session = AVAudioSession.sharedInstance()
    do {
      if isTransmitter {
        try session.setCategory(
          .playAndRecord,
          mode: .voiceChat,
          options: [.allowBluetooth, .allowBluetoothA2DP]
        )
      } else {
        try session.setCategory(
          .playback,
          mode: .default,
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

  private func playBundledTone() {
    if activeCallUUID != nil || hasActiveExternalCall() {
      // Skip only during an active phone, VoIP, or EchoLink CallKit call;
      // AVAudioPlayer can play over active listening or mic sharing without changing AVAudioSession.
      return
    }
    let bundleUrl = Bundle.main.url(forResource: "echolink_tone", withExtension: "wav")
    let assetKey = FlutterDartProject.lookupKey(forAsset: "assets/sounds/echolink_tone.wav")
    let assetPath = Bundle.main.path(forResource: assetKey, ofType: nil)
    guard let url = bundleUrl ?? assetPath.map({ URL(fileURLWithPath: $0) }) else { return }
    do {
      let player = try AVAudioPlayer(contentsOf: url)
      tonePlayer = player
      player.prepareToPlay()
      player.play()
    } catch {
      // Ignore tone playback errors if audio session is unavailable.
    }
  }

  private func deactivateAudioSession() {
    activeRoleIsTransmitter = nil
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  // MARK: - CallKit & PushKit (VoIP)

  private func setupCallKitAndPushKit() {
    let config: CXProviderConfiguration
    if #available(iOS 14.0, *) {
      config = CXProviderConfiguration()
    } else {
      config = CXProviderConfiguration(localizedName: "EchoLink")
    }
    config.supportsVideo = false
    config.maximumCallsPerCallGroup = 1
    config.maximumCallGroups = 1
    config.supportedHandleTypes = [.generic]

    let provider = CXProvider(configuration: config)
    provider.setDelegate(self, queue: nil)
    callProvider = provider
    callObserver.setDelegate(self, queue: DispatchQueue.main)
  }

  private func hasActiveExternalCall() -> Bool {
    return callObserver.calls.contains { call in
      !call.hasEnded && call.uuid != activeCallUUID
    }
  }

  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    if call.uuid == activeCallUUID { return }
    if !call.hasEnded {
      audioChannel?.invokeMethod(
        "onAudioInterrupted",
        arguments: [
          "type": "began",
          "reason": "external_call",
          "shouldResume": false,
          "reactivated": false,
        ]
      )
    } else if !hasActiveExternalCall() {
      audioChannel?.invokeMethod(
        "onAudioInterrupted",
        arguments: [
          "type": "ended",
          "reason": "external_call_ended",
          "shouldResume": true,
          "reactivated": false,
        ]
      )
    }
  }

  private func startOutgoingCallKitCall(partnerName: String) {
    let uuid = UUID()
    activeCallUUID = uuid
    let handle = CXHandle(type: .generic, value: partnerName)
    let action = CXStartCallAction(call: uuid, handle: handle)
    let transaction = CXTransaction(action: action)
    callController.request(transaction) { [weak self] error in
      if error != nil {
        self?.activeCallUUID = nil
      }
    }
  }

  private func endActiveCallKitCall() {
    guard let uuid = activeCallUUID else { return }
    activeCallUUID = nil
    endingCallFromApp = true
    let action = CXEndCallAction(call: uuid)
    callController.request(CXTransaction(action: action)) { [weak self] error in
      if error != nil {
        self?.endingCallFromApp = false
      }
    }
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate pushCredentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let hex = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    voipPushTokenHex = hex
    audioChannel?.invokeMethod("onVoipTokenUpdated", arguments: ["token": hex])
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    if type == .voIP {
      voipPushTokenHex = nil
      audioChannel?.invokeMethod("onVoipTokenUpdated", arguments: ["token": NSNull()])
    }
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP, let provider = callProvider else {
      completion()
      return
    }
    let uuid = UUID()
    activeCallUUID = uuid
    let callerName = (payload.dictionaryPayload["partnerName"] as? String) ?? "EchoLink Partner"
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: callerName)
    update.localizedCallerName = callerName
    update.hasVideo = false

    // iOS 13+ requires reporting the CallKit call immediately; microphone capture
    // only starts after the user answers in CXAnswerCallAction.
    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      if error != nil {
        self?.activeCallUUID = nil
      }
      completion()
    }
  }

  func providerDidReset(_ provider: CXProvider) {
    activeCallUUID = nil
    pendingCallKitAnswer = false
    deactivateAudioSession()
    audioChannel?.invokeMethod("onStopSharingRequested", arguments: nil)
  }

  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    _ = configureAudioSession(isTransmitter: activeRoleIsTransmitter ?? true)
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    // Configure AVAudioSession category/mode here; start capture only after
    // CallKit activates the audio session in provider(_:didActivate:).
    _ = configureAudioSession(isTransmitter: true)
    pendingCallKitAnswer = true
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    activeCallUUID = nil
    pendingCallKitAnswer = false
    let initiatedByApp = endingCallFromApp
    endingCallFromApp = false
    deactivateAudioSession()
    if !initiatedByApp {
      audioChannel?.invokeMethod("onStopSharingRequested", arguments: nil)
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    audioChannel?.invokeMethod(
      "onCallKitMuteChanged",
      arguments: ["muted": action.isMuted]
    )
    action.fulfill()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    if pendingCallKitAnswer {
      pendingCallKitAnswer = false
      audioChannel?.invokeMethod(
        "onCallKitAnswerRequested",
        arguments: ["audioConfigured": true]
      )
    }
    audioChannel?.invokeMethod(
      "onAudioInterrupted",
      arguments: [
        "type": "ended",
        "reason": "callkit_activated",
        "shouldResume": true,
        "reactivated": true,
      ]
    )
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    // Handled by end-call / interruption notifications.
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
    if let isTransmitter = activeRoleIsTransmitter, !hasActiveExternalCall() {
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
      if pendingLocationPermissionResult != nil {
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
