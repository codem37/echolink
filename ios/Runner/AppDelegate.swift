import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var audioChannel: FlutterMethodChannel?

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
        case "stopAudioSession":
          self?.deactivateAudioSession()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  private func configureAudioSession(isTransmitter: Bool) -> Bool {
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
      reportCurrentRoute()
      return true
    } catch {
      return false
    }
  }

  private func deactivateAudioSession() {
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func observeAudioSessionEvents() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: nil
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
  }

  @objc private func handleInterruption(_ notification: Notification) {
    guard
      let info = notification.userInfo,
      let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else { return }

    let reason = (type == .began) ? "began" : "ended"
    audioChannel?.invokeMethod("onAudioInterrupted", arguments: ["reason": reason])
  }

  @objc private func handleRouteChange(_ notification: Notification) {
    reportCurrentRoute()
  }

  private func reportCurrentRoute() {
    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
    let btActive = outputs.contains {
      $0.portType == .bluetoothHFP ||
      $0.portType == .bluetoothA2DP ||
      $0.portType == .bluetoothLE
    }
    audioChannel?.invokeMethod("onAudioRouteChanged", arguments: ["bluetoothActive": btActive])
  }
}
