import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 480, height: 560)
    self.setFrameAutosaveName("HairyChatMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)

    if let delegate = NSApp.delegate as? AppDelegate {
      let channel = FlutterMethodChannel(
        name: "hairychat/macos", binaryMessenger: flutterViewController.engine.binaryMessenger)
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "setBadge":
          delegate.setBadge(call.arguments as? Int ?? 0)
          result(nil)
        case "setKeepRunning":
          delegate.setKeepRunning(call.arguments as? Bool ?? true)
          result(nil)
        case "getLaunchAtLogin":
          result(delegate.launchAtLogin())
        case "setLaunchAtLogin":
          delegate.setLaunchAtLogin(call.arguments as? Bool ?? false)
          result(nil)
        case "showWindow":
          delegate.showMainWindow()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      delegate.channel = channel
      DispatchQueue.main.async { delegate.finishSetup() }
    }

    super.awakeFromNib()
  }

  // AppKit leaves full screen on an Escape that no responder consumed.
  override func cancelOperation(_ sender: Any?) {}

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 { return }
    super.keyDown(with: event)
  }
}
