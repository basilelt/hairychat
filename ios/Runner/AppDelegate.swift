import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var apnsChannel: FlutterMethodChannel?
  private var pendingTokenResults: [FlutterResult] = []
  private var forwardForegroundPushes = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // From https://pub.dev/packages/flutter_local_notifications#-ios-setup
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate

    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HairyApns") {
      let channel = FlutterMethodChannel(
        name: "io.github.basilelt.hairychat/apns",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handleApns(call, result: result)
      }
      apnsChannel = channel
    }
  }

  private func handleApns(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "info":
      let entitlements = ProvisioningProfile.entitlements()
      result([
        "topic": Bundle.main.bundleIdentifier ?? "",
        "environment": entitlements?["aps-environment"] as? String ?? "",
        "appGroup": ProvisioningProfile.appGroup(),
      ])
    case "register":
      forwardForegroundPushes = true
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
        DispatchQueue.main.async {
          self.pendingTokenResults.append(result)
          UIApplication.shared.registerForRemoteNotifications()
        }
      }
    case "removeDelivered":
      guard let args = call.arguments as? [String: Any],
        let clientName = args["clientName"] as? String,
        let roomId = args["roomId"] as? String
      else {
        result(nil)
        return
      }
      let prefix = "\(clientName)|\(roomId)|"
      let center = UNUserNotificationCenter.current()
      center.getDeliveredNotifications { notifications in
        let ids = notifications
          .filter { ($0.request.content.userInfo["payload"] as? String)?.hasPrefix(prefix) == true }
          .map { $0.request.identifier }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        DispatchQueue.main.async { result(ids.count) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    let token = deviceToken.base64EncodedString()
    pendingTokenResults.forEach { $0(token) }
    pendingTokenResults.removeAll()
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    let flutterError = FlutterError(
      code: "apns_registration_failed",
      message: error.localizedDescription,
      details: nil
    )
    pendingTokenResults.forEach { $0(flutterError) }
    pendingTokenResults.removeAll()
  }

  // The notification extension hides pushes in the foreground (presentAlert false);
  // hand them to Dart, which shows them unless the room is open.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let userInfo = notification.request.content.userInfo
    guard forwardForegroundPushes,
      notification.request.trigger is UNPushNotificationTrigger,
      userInfo["event_id"] != nil,
      let channel = apnsChannel
    else {
      super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
      return
    }
    let payload = userInfo.reduce(into: [String: Any]()) { out, entry in
      if let key = entry.key as? String, key != "aps" { out[key] = entry.value }
    }
    channel.invokeMethod("onForegroundPush", arguments: payload)
    completionHandler([])
  }
}

enum ProvisioningProfile {
  static let defaultAppGroup = "group.io.github.basilelt.hairychat"

  static func entitlements() -> [String: Any]? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Data(contentsOf: url),
      let start = data.range(of: Data("<?xml".utf8)),
      let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
      let plist = try? PropertyListSerialization.propertyList(
        from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
      ) as? [String: Any]
    else { return nil }
    return plist["Entitlements"] as? [String: Any]
  }

  // A re-signer such as SideStore can rename the app group, so use the one the profile grants.
  static func appGroup() -> String {
    let groups = entitlements()?["com.apple.security.application-groups"] as? [String] ?? []
    return groups.first { $0.hasPrefix(defaultAppGroup) } ?? defaultAppGroup
  }
}
