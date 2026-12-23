import Cocoa
import FlutterMacOS
import ServiceManagement

@main
class AppDelegate: FlutterAppDelegate {
  var channel: FlutterMethodChannel?
  private var keepRunning = true
  private var activity: NSObjectProtocol?

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return !keepRunning
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { showMainWindow() }
    return true
  }

  func finishSetup() {
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "Keep syncing messages")
    configureMenu()
  }

  func setKeepRunning(_ value: Bool) {
    keepRunning = value
  }

  func showMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.windows.first(where: { $0 is MainFlutterWindow })?.makeKeyAndOrderFront(nil)
  }

  /// Accounts in their own window run as another instance of the app.
  func openAccountWindow(arguments: [String]) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.arguments = arguments
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      _, error in
      if let error = error { NSLog("Opening an account window failed: \(error)") }
    }
  }

  func setBadge(_ count: Int) {
    NSApp.dockTile.badgeLabel = count > 0 ? String(count) : ""
  }

  func launchAtLogin() -> Bool {
    if #available(macOS 13.0, *) {
      return SMAppService.mainApp.status == .enabled
    }
    return false
  }

  func setLaunchAtLogin(_ enabled: Bool) {
    guard #available(macOS 13.0, *) else { return }
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      NSLog("Launch at login change failed: \(error)")
    }
  }

  private func configureMenu() {
    guard let mainMenu = NSApp.mainMenu else { return }
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "HairyChat"
    renameItems(in: mainMenu, to: name)

    if let appMenu = mainMenu.items.first?.submenu,
      let prefs = appMenu.items.first(where: { $0.keyEquivalent == "," })
    {
      prefs.title = "Settings…"
      prefs.target = self
      prefs.action = #selector(openSettings)
    }

    if let editMenu = mainMenu.items.first(where: { $0.title == "Edit" })?.submenu,
      let find = editMenu.items.first(where: { $0.title == "Find" })
    {
      editMenu.removeItem(find)
    }

    let fileMenu = NSMenu(title: "File")
    fileMenu.addItem(menuItem("New Chat", #selector(newChat), "n"))
    fileMenu.addItem(menuItem("Search Chats", #selector(search), "k"))
    fileMenu.addItem(menuItem("Find", #selector(search), "f"))
    fileMenu.addItem(.separator())
    fileMenu.addItem(
      NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
    let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
    fileItem.submenu = fileMenu
    mainMenu.insertItem(fileItem, at: min(1, mainMenu.items.count))
  }

  private func renameItems(in menu: NSMenu, to name: String) {
    for item in menu.items {
      item.title = item.title.replacingOccurrences(of: "APP_NAME", with: name)
      if let sub = item.submenu {
        sub.title = sub.title.replacingOccurrences(of: "APP_NAME", with: name)
        renameItems(in: sub, to: name)
      }
    }
  }

  private func menuItem(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.target = self
    return item
  }

  @objc private func openSettings() { sendMenu("settings") }
  @objc private func newChat() { sendMenu("newChat") }
  @objc private func search() { sendMenu("search") }

  private func sendMenu(_ action: String) {
    showMainWindow()
    channel?.invokeMethod("menu", arguments: action)
  }
}
