import AppKit
import Sparkle

/// FS Terminal: updates through Sparkle (EdDSA-signed appcast). Started only in a bundle that
/// carries both `SUFeedURL` and `SUPublicEDKey` (release builds made with SPARKLE_PUBLIC_KEY set):
/// a dev build or a headless run never loads an updater. Sparkle checks on its own schedule
/// (once a day by default) with no process or timer of ours in between.
@MainActor
final class Updater {
    static let shared = Updater()
    private var controller: SPUStandardUpdaterController?

    var isConfigured: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return !((info["SUFeedURL"] as? String) ?? "").isEmpty && !((info["SUPublicEDKey"] as? String) ?? "").isEmpty
    }

    func startIfConfigured() {
        guard controller == nil, isConfigured else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        addMenuItem()
    }

    /// "Check for Updates…" right under About in the app menu.
    private func addMenuItem() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu, let controller else { return }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                              keyEquivalent: "")
        item.target = controller
        appMenu.insertItem(item, at: min(1, appMenu.numberOfItems))
    }
}
