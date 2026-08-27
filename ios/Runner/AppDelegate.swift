import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let azureHandler = AzurePronunciationHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AzurePronunciationHandler") else {
      return
    }
    let messenger = registrar.messenger()

    let methodChannel = FlutterMethodChannel(
      name: "ebook_learning/azure_pronunciation",
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler(azureHandler.handle)

    let eventChannel = FlutterEventChannel(
      name: "ebook_learning/azure_pronunciation/events",
      binaryMessenger: messenger
    )
    eventChannel.setStreamHandler(azureHandler)
  }
}
