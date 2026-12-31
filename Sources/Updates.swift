import AppKit
import Sparkle

/// Finds and installs new versions with Sparkle. Only released builds have a feed, so a local build never replaces itself.
/// Offstage runs around calls and quits after them, so Sparkle's own timer is off: `check` is called after a call and when the user opens Offstage.
@MainActor final class Updates: NSObject, SPUUpdaterDelegate {
    /// False during a call and in its lobby. Nothing is looked up, shown or restarted then.
    var allowed: () -> Bool = { true }
    private(set) var busy = false   // Offstage stays open while this is true
    private var relaunch: (() -> Void)?
    private var controller: SPUStandardUpdaterController?

    override init() {
        super.init()
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }

    /// Looks for a new version, at most once a day. Shows something only when there is one.
    func check() {
        guard let updater = controller?.updater, allowed(), !busy, updater.canCheckForUpdates else { return }
        if let last = updater.lastUpdateCheckDate, abs(last.timeIntervalSinceNow) < 20 * 3600 { return }
        log.notice("looking for an update")
        updater.checkForUpdatesInBackground()
    }

    /// For the app menu. Nil in a local build.
    func menuItem() -> NSMenuItem? {
        guard let controller else { return nil }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
    }

    /// An update that was ready during a call restarts Offstage now.
    func callEnded() { relaunch?(); relaunch = nil }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if !allowed() { throw NSError(domain: "Offstage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Offstage looks for updates after your call."]) }
        busy = true
    }
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        if allowed() { return false }
        log.notice("update waits for the call to end")
        relaunch = installHandler
        return true
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        busy = false
        log.notice("update check done: \(error?.localizedDescription ?? "ok", privacy: .public)")
    }
}
