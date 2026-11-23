import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Apple Vision 设备端文字识别（完全离线，支持中文）。
    // 新版 Flutter 里 registrar(forPlugin:) 返回可选值；该插件名一定能取到 registrar，直接解包。
    VisionTextRecognizer.register(
      with: engineBridge.pluginRegistry.registrar(forPlugin: "VisionTextRecognizer")!)
  }
}
