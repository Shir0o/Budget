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
/// background and installs it when the app quits. The window's menus come
/// from Dart, which replaces the native menu bar, so this answers the menu's
/// Check for Updates… over a channel instead of adding its own item. Builds
/// without the public key (local and unsigned ones) leave it off, since they
/// can't verify an update.
final class AppUpdater {
  static let shared = AppUpdater()

  private var controller: SPUStandardUpdaterController?
  private var channel: FlutterMethodChannel?

  /// Starts the updater once the app has finished launching.
  func startWhenLaunched() {
    NotificationCenter.default.addObserver(
      forName: NSApplication.didFinishLaunchingNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.start()
    }
  }

  /// Answers the menu's Check for Updates…, and whether this build has an
  /// updater at all.
  func register(with messenger: FlutterBinaryMessenger) {
    guard channel == nil else { return }
    let channel = FlutterMethodChannel(
      name: "io.github.shir0o.budget/updater",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "isAvailable":
        result(self?.hasKey ?? false)
      case "checkForUpdates":
        self?.start()
        guard let controller = self?.controller else {
          result(
            FlutterError(
              code: "unavailable",
              message: "This build of Budget can't check for updates.",
              details: nil
            )
          )
          return
        }
        controller.checkForUpdates(nil)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// Whether the release workflow built the Sparkle key in, which is what
  /// turns the updater on.
  private var hasKey: Bool {
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func start() {
    guard controller == nil, hasKey else { return }
    controller = SPUStandardUpdaterController(
      startingUpdater: true,
      updaterDelegate: nil,
      userDriverDelegate: nil
    )
  }
}
