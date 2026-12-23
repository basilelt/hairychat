import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // An account window gets its account and title as launch arguments.
    let accountArguments = CommandLine.arguments.dropFirst().filter {
      $0.hasPrefix("--account=") || $0.hasPrefix("--title=")
    }
    let project = FlutterDartProject()
    project.dartEntrypointArguments = Array(accountArguments)
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 480, height: 560)
    if let account = accountArguments.first(where: { $0.hasPrefix("--account=") }) {
      self.setFrameAutosaveName("HairyChatAccountWindow-\(account.dropFirst(10))")
      if let title = accountArguments.first(where: { $0.hasPrefix("--title=") }) {
        self.title = "HairyChat - \(title.dropFirst(8))"
      }
    } else {
      self.setFrameAutosaveName("HairyChatMainWindow")
    }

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
        case "openAccountWindow":
          delegate.openAccountWindow(arguments: call.arguments as? [String] ?? [])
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
