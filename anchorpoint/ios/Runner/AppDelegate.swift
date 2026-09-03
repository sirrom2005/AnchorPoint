import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "MeshRadioPlugin") {
      MeshRadioPlugin.register(with: registrar)
    }
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    let brand = UIColor(red: 10.0 / 255.0, green: 14.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
    window?.backgroundColor = brand
    window?.rootViewController?.view.backgroundColor = brand
    return launched
  }
}
