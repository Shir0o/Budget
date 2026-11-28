import Cocoa
import FlutterMacOS
import Sparkle

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// In-app updates through Sparkle, fed by the appcast.xml that each GitHub
/// release carries. It checks once a day, downloads a newer release in the
/// background and installs it when the app quits; Budget > Check for
/// Updates… checks now. Builds without the public key (local and unsigned
/// ones) leave it off, since they can't verify an update.
final class AppUpdater {
  static let shared = AppUpdater()

  private var controller: SPUStandardUpdaterController?

  /// Starts the updater once the app has finished launching, so the main menu
  /// exists for the Check for Updates item.
  func startWhenLaunched() {
    NotificationCenter.default.addObserver(
      forName: NSApplication.didFinishLaunchingNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.start()
    }
  }

  private func start() {
    guard controller == nil else { return }
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let controller = SPUStandardUpdaterController(
      startingUpdater: true,
      updaterDelegate: nil,
      userDriverDelegate: nil
    )
    self.controller = controller
    addMenuItem(target: controller)
  }

  /// Puts Check for Updates… under About in the app menu.
  private func addMenuItem(target: SPUStandardUpdaterController) {
    guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
    let item = NSMenuItem(
      title: "Check for Updates…",
      action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
      keyEquivalent: ""
    )
    item.target = target
    appMenu.insertItem(item, at: min(1, appMenu.items.count))
  }
}
