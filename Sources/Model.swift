import AppKit
import OSLog
import ScreenCaptureKit

/// States and results only: never window titles, names or meeting codes.
let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "offstage", category: "dock")


struct DisplayOption: Encodable { var id: CGDirectDisplayID; var name: String; var builtIn: Bool }

struct ScreenItem: Encodable { var id: SourceID; var name: String; var builtIn: Bool; var thumb: String? }

struct DockState: Encodable {
    struct Browser: Encodable { var id: String; var name: String; var running = false }
    struct Notice: Encodable { var kind: String; var text: String }
    var phase = "idle"
    var browser = Browser(id: "", name: "your browser")   // the one with the call, found automatically
    var accessibility = false, screenRecording = false
    var blocked: [String] = []   // open browsers without access
    var code: String?
    var title: String?
    var mic = Toggle.unknown, camera = Toggle.unknown
    var share = "off"
    var screens: [ScreenItem] = []   // every connected display, to share, the built-in one first
    var sources: [WindowList.Item] = []
    var covered: [WindowTools.App] = []   // apps under the dock that it may not move yet
    var selectedId: SourceID?, liveId: SourceID?
    var pending: [String] = []
    var thumbnails = UserDefaults.standard.bool(forKey: "thumbnails")   // off until the user opts in
    var visible = !UserDefaults.standard.bool(forKey: "hideInShares")   // whether screen shares and screenshots show the dock
    var fullScreen = !UserDefaults.standard.bool(forKey: "hideInFullScreen")   // whether it joins full-screen apps as a split
    var defaultSize = UserDefaults.standard.string(forKey: "defaultSize") ?? "full"   // a DockSize, the one it opens with
    var displays: [DisplayOption] = []   // connected displays the dock is not on
    var notice: Notice?
}

@MainActor
final class Model {
    private(set) var state = DockState()
    private var clients: [pid_t: BrowserClient] = [:]
    private var client: BrowserClient?
    let list = WindowList()
    let feed = Feed()
    let preview = Preview()
    let tools = WindowTools()
    private var pending: Set<String> = []
    private var misses = 0, wasPresenting = false, shareTask: Task<Void, Never>?
    private var reachNote: String?
    private var denied = 0, quiet = 0, chosen = false   // chosen: the dock itself picked its feed in the share window
    private var instant = false, workApp: NSRunningApplication?   // instant: the browser picks the feed by itself
    var onNeedAccess: ((String) -> Void)?
    var freeArea: ((NSScreen) -> NSRect)?   // a display without its menu bar, Dock and this dock
    private var ownsShare = false, callFrames: [CGRect] = [], views: [BrowserClient.View] = []
    var onChange: ((DockState) -> Void)?
    var onJoin: (() -> Void)?
    var onLeave: (() -> Void)?

    init() {
        feed.onLive = { [weak self] id in self?.state.liveId = id; self?.publish() }
        feed.onEnded = { [weak self] was in
            self?.state.liveId = nil
            self?.note("warning", "\((was ?? 1) < 0 ? "The shared display is gone." : "The shared window closed.") People in the call see black until you pick another tile.")
        }
    }

    func start() {
        Task { while true { await poll(); try? await Task.sleep(for: .milliseconds(state.phase == "call" ? 500 : 900)) } }
        Task {
            while true {
                if state.phase == "call", state.screenRecording { await refreshSources() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func refreshSources() async {
        await list.refresh(call: (state.browser.id, callFrames), thumbnails: state.thumbnails)
        state.sources = list.items
        state.screens = NSScreen.screens.filter { list.displays[$0.number] != nil }
            .map { ScreenItem(id: -SourceID($0.number), name: $0.localizedName, builtIn: CGDisplayIsBuiltin($0.number) != 0, thumb: state.thumbnails ? list.displayThumbs[$0.number] : nil) }
            .sorted { $0.builtIn != $1.builtIn ? $0.builtIn : $0.name.localizedStandardCompare($1.name) == .orderedAscending }   // the Mac's own display first
        if state.phase == "call" { await preview.follow(list.meet, views) }
        if !state.thumbnails { for i in state.sources.indices { state.sources[i].thumb = nil } }   // turned off mid-refresh
        publish()
    }

    func setFullScreen(_ on: Bool) {
        UserDefaults.standard.set(!on, forKey: "hideInFullScreen")
        state.fullScreen = on; publish()
    }

    func setDefaultSize(_ size: String) {
        UserDefaults.standard.set(size, forKey: "defaultSize")
        state.defaultSize = size; publish()
    }

    func setVisible(_ on: Bool) {
        UserDefaults.standard.set(!on, forKey: "hideInShares")
        state.visible = on; publish()
        if let id = state.liveId, id < 0 { Task { if let now = await list.display(id, feed: feed.windowNumber, showDock: on) { await feed.refit(now) } } }
    }

    func setThumbnails(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "thumbnails")
        state.thumbnails = on
        if !on { for i in state.sources.indices { state.sources[i].thumb = nil }; for i in state.screens.indices { state.screens[i].thumb = nil } }
        publish()
        if on, state.phase == "call" { Task { await refreshSources() } }
    }

    // MARK: Polling

    private func read() async -> BrowserClient.Snapshot {
        guard let client else { return .init() }
        return await Self.read(client)
    }

    private static func read(_ client: BrowserClient) async -> BrowserClient.Snapshot {
        await withCheckedContinuation { c in client.queue.async { c.resume(returning: client.snapshot()) } }
    }

    func updateBrowsers() {
        let open = BrowserClient.running(), pids = Set(open.map(\.processIdentifier))
        clients = clients.filter { pids.contains($0.key) }
        for app in open where clients[app.processIdentifier] == nil { clients[app.processIdentifier] = BrowserClient(app) }
    }

    /// Asks every open browser at once, and follows the one that is furthest into a call.
    private func detect() async -> BrowserClient.Snapshot {
        updateBrowsers()
        let reads = clients.values.map { c in Task { (c, await Self.read(c)) } }
        var best = (rank: 0, snap: BrowserClient.Snapshot())
        for read in reads {
            let (c, snap) = await read.value
            let r = snap.reading, rank = r.inCall ? 4 : r.lobby ? 3 : r.canRejoin ? 2 : snap.found ? 1 : 0
            if rank > best.rank || (rank == best.rank && rank > 0 && c === client) { best = (rank, snap); client = c }
        }
        if best.rank == 0 { client = nil }
        return best.snap
    }

    func releaseAll() { for c in clients.values { c.queue.sync { c.release() } } }

    private func poll() async {
        let open = BrowserClient.running(), blocked = BrowserClient.blocked()
        state.blocked = blocked.compactMap(\.localizedName).sorted()
        state.accessibility = blocked.count < open.count || BrowserClient.allowed(nil)
        state.screenRecording = CGPreflightScreenCaptureAccess()
        let snap = state.phase == "call" ? await read() : await detect()   // a call stays with its browser
        if let client { state.browser = .init(id: client.bundleID, name: client.name) } else { state.browser = .init(id: "", name: "your browser") }
        state.browser.running = snap.running
        let was = state.phase
        if state.accessibility && state.screenRecording { denied = 0 } else {
            denied += 1
            if was == "call" && denied < 4 { return }   // one failed check must not end a live share
            if was == "call", outOfReach("Offstage's access is off. Turn it on in Settings to use the controls.") { return }
            if was == "call" { left() }
            state.phase = "setup"; publish(); return
        }
        let r = snap.reading
        if r.inCall {
            quiet = 0
            if reachNote != nil { log.notice("call back in reach"); clearReach() }
            callFrames = snap.frames; views = snap.views; preview.update(views)
            misses = 0
            if was == "call", state.mic != r.mic { log.notice("mic now \(r.mic.rawValue, privacy: .public)") }
            state.phase = "call"; if snap.code != state.code || snap.title != nil { state.title = snap.title }; state.code = snap.code; state.mic = r.mic; state.camera = r.camera
            if was != "call" { joined() }
            updateShare(r.presenting)
        } else {
            // Meet redraws its toolbar at times, so one empty read is not proof of leaving.
            if was == "call" { misses += 1; if misses < 3 && !r.canRejoin { return } }
            // The page can also be there without its buttons, so only Meet's own "left" and "ready to join" pages count as an end.
            if was == "call", !r.canRejoin, !r.lobby, outOfReach(snap.found ? "Meet's buttons are out of reach. Bring its tab to the front to use the controls." : "The Meet tab is out of sight. Bring it to the front to use the controls.") { return }
            if was == "call" { log.notice("call ended, page found \(snap.found), left page \(r.canRejoin), lobby \(r.lobby)") }
            if was == "call" { left() }
            state.mic = r.mic; state.camera = r.camera
            state.phase = r.canRejoin ? "left" : r.lobby ? "lobby" : "idle"
            state.code = snap.found ? snap.code : nil; state.title = snap.found ? snap.title : nil
        }
        if was != state.phase { log.notice("phase \(was, privacy: .public) to \(self.state.phase, privacy: .public), mic \(self.state.mic.rawValue, privacy: .public)") }
        publish()
    }

    /// The call goes on although the dock cannot read it, so a share stays on air. False once the browser lets go of the mic,
    /// which it keeps while muted. A share waits 3 seconds more, because changing headphones also lets go of it for a moment.
    private func outOfReach(_ text: String) -> Bool {
        guard let client else { clearReach(); return false }
        if MicUse.active(client.bundleID) { quiet = 0 } else {
            quiet += 1
            if !ownsShare || quiet > 6 { clearReach(); quiet = 0; return false }
        }
        if reachNote == nil { log.notice("call out of reach, dock share \(self.ownsShare)") }
        state.mic = .unknown; state.camera = .unknown; views = []; preview.update([])
        if reachNote != text { reachNote = text; note("warning", text) } else { publish() }
        return true
    }

    private func clearReach() {
        if let n = reachNote, state.notice?.text == n { state.notice = nil }
        reachNote = nil
    }

    private func joined() {
        state.notice = nil
        onJoin?()
    }

    private func left() {
        shareTask?.cancel(); shareTask = nil; clearReach()
        feed.close(); preview.stop(); ownsShare = false; wasPresenting = false
        state.share = "off"; state.liveId = nil; state.selectedId = nil; state.covered = []; pending = []
        onLeave?()
    }

    private func updateShare(_ presenting: Bool) {
        if presenting != wasPresenting { log.notice("presenting \(presenting), dock share \(self.shareTask != nil || self.ownsShare)") }
        if presenting && !wasPresenting {
            if shareTask != nil && (chosen || instant) { ownsShare = true; state.share = "live"; feed.tuck(); presentSelected() } else {
                // Another window was picked in Meet. The dock's feed is not on air, so it must not say so.
                if shareTask != nil { endShare(); note("info", "Meet is sharing the window you picked there. Click a tile to switch.") }
                state.share = "external"
            }
        }
        if !presenting && wasPresenting { endShare() }
        wasPresenting = presenting
    }

    private func endShare() {
        shareTask?.cancel(); shareTask = nil; ownsShare = false
        feed.close(); state.share = "off"; state.liveId = nil; state.selectedId = nil; pending.remove("share")
    }

    // MARK: Actions

    func act(_ name: String, id: SourceID? = nil) {
        switch name {
        case "mic": toggle(.mic, "mic") { $0.mic }
        case "camera": toggle(.camera, "camera") { $0.camera }
        case "stopShare": stopShare()
        case "source": if let id { pick(id) }
        case "leave": leave()
        case "rejoin": simple(.rejoin, "rejoin")
        default: break
        }
    }

    private func press(_ role: MeetParser.Role) async -> Bool {
        guard let client else { return false }
        return await withCheckedContinuation { c in client.queue.async { c.resume(returning: client.press(role)) } }
    }

    /// Presses Meet's button, then waits for Meet itself to report the new state.
    private func toggle(_ role: MeetParser.Role, _ key: String, _ get: @escaping (MeetReading) -> Toggle) {
        guard state.phase == "call", pending.insert(key).inserted else { return }
        publish()
        Task {
            defer { pending.remove(key); publish() }
            let before = await read()
            log.notice("\(key, privacy: .public) clicked, Meet says \(get(before.reading).rawValue, privacy: .public)")
            guard before.reading.inCall, get(before.reading) != .unknown, await press(role) else { return note("error", "Meet did not accept the change. Check the call in \(state.browser.name).") }
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                let now = await read().reading
                if now.inCall, get(now) != .unknown, get(now) != get(before.reading) {
                    log.notice("\(key, privacy: .public) confirmed \(get(now).rawValue, privacy: .public)")
                    state.mic = now.mic; state.camera = now.camera; return
                }
            }
            note("error", "Meet did not confirm the change. Check the call in \(state.browser.name).")
        }
    }

    private func simple(_ role: MeetParser.Role, _ key: String) {
        guard pending.insert(key).inserted else { return }
        publish()
        Task {
            _ = await read()
            if !(await press(role)) { note("error", "That button is not available in Meet right now.") }
            try? await Task.sleep(for: .seconds(1)); pending.remove(key); publish()
        }
    }

    private func leave() {
        guard pending.insert("leave").inserted else { return }
        publish()
        Task {
            _ = await read()
            if !(await press(.leave)) { note("error", "Meet's leave button is not available.") }
            try? await Task.sleep(for: .milliseconds(500))
            _ = await read()
            _ = await press(.justLeave)   // hosts get a second question; this never ends the call for everyone
            pending.remove("leave"); publish()
        }
    }

    private func pick(_ id: SourceID) {
        state.selectedId = id
        switch state.share {
        case "off": startShare(id)
        case "external": takeOver(id)
        default: Task { if await show(id) { _ = await bringForward(id) } }
        }
        publish()
    }

    /// A share started in Meet is tied to the window picked there. This ends it and starts the dock's own in its place.
    private func takeOver(_ id: SourceID) {
        let key = "source:\(id)"
        guard pending.insert(key).inserted else { return }
        publish()
        Task {
            defer { pending.remove(key); publish() }
            _ = await read()
            guard await press(.stopShare) else { return note("error", "Meet's stop button is not available, so its share is still on.") }
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(200))
                let now = await read().reading
                guard now.inCall else { continue }
                if !now.presenting { wasPresenting = false; endShare(); startShare(id); return }
            }
            note("error", "Meet did not confirm that its share stopped.")
        }
    }

    @discardableResult
    private func show(_ id: SourceID) async -> Bool {
        if id < 0 { return await showDisplay(id) }
        guard let window = list.window(id) else { note("warning", "That window is no longer open."); return false }
        let key = "source:\(id)"
        pending.insert(key); publish()
        defer { pending.remove(key); publish() }
        do {
            do { try await feed.show(.window(window)) } catch is Feed.NotShowing { try await openAndShow(window) }
            return true
        }
        catch is CancellationError { return false }   // a newer click took over
        catch let e as NeedsAccess {
            state.selectedId = state.liveId
            let name = window.owningApplication?.applicationName ?? "that app"
            note("warning", "macOS needs your OK before Offstage can open a minimized \(name) window. Turn on \(name) for Offstage in Settings, then click the tile again.")
            onNeedAccess?(e.app); return false
        }
        catch is Feed.NotShowing { state.selectedId = state.liveId; note("warning", "\(window.owningApplication?.applicationName ?? "That app") did not bring that window back. Open it, then pick it again."); return false }
        catch { state.selectedId = state.liveId; note("error", "macOS could not capture that window."); return false }
    }

    private func showDisplay(_ id: SourceID) async -> Bool {
        let key = "source:\(id)"
        pending.insert(key); publish()
        defer { pending.remove(key); publish() }
        guard let picture = await list.display(id, feed: feed.windowNumber, showDock: state.visible) else { state.selectedId = state.liveId; note("warning", "That display is no longer connected."); return false }
        guard state.selectedId == id else { return false }   // a newer click took over
        do { try await feed.show(picture); return true }
        catch is CancellationError { return false }
        catch { state.selectedId = state.liveId; note("error", "macOS could not capture that display."); return false }
    }

    /// The shared window comes to the front on the display with the mouse. While a share is still starting this waits,
    /// because a covered Meet page may ignore the dock's press.
    private func bringForward(_ id: SourceID) async -> Bool {
        guard state.share == "live", state.selectedId == id, let window = list.window(id),
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return false }
        guard let moved = await tools.front(window, on: screen, area: freeArea?(screen) ?? screen.visibleFrame) else { return false }
        log.notice("shared window brought forward, moved to another display \(moved)")
        if moved {
            await list.refresh(call: (state.browser.id, callFrames), thumbnails: false)
            if let now = list.window(id) { await feed.refit(.window(now)) }
        }
        return true
    }

    private func presentSelected() {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if let id = state.selectedId, await bringForward(id) { workApp = nil } else { returnToWork() }
        }
    }

    private struct NeedsAccess: Error { var app: String }

    /// Opens a minimized or hidden window, then shares exactly that window and never another from the same app.
    private func openAndShow(_ window: SCWindow) async throws {
        let id = SourceID(window.windowID), app = window.owningApplication?.bundleIdentifier ?? ""
        await tools.open(window)
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(250))
            guard state.selectedId == id else { throw CancellationError() }
            await list.refresh(call: (state.browser.id, callFrames), thumbnails: false)
            guard let now = list.window(id), now.isOnScreen else { continue }
            log.notice("opened a minimized window")
            // While it animates open there is no picture yet, so keep trying.
            do { return try await feed.show(.window(now)) } catch is Feed.NotShowing { continue }
        }
        if !BrowserClient.allowed(app) { throw NeedsAccess(app: app) }
        throw Feed.NotShowing()
    }

    private func startShare(_ id: SourceID) {
        guard state.phase == "call", shareTask == nil else { return }
        guard list.exists(id) else { state.selectedId = nil; return note("warning", id < 0 ? "That display is no longer connected." : "That window is no longer open.") }
        state.selectedId = id; state.share = "starting"
        publish()
        chosen = false
        instant = client.map { InstantShare.isOn($0.pid) } ?? false
        workApp = NSWorkspace.shared.frontmostApplication
        log.notice("share starting, instant \(self.instant)")
        shareTask = Task {
            feed.open()
            guard await show(id), !Task.isCancelled else { return endShare() }
            _ = await read()
            var pressed = await press(.share)
            for i in 0..<15 where !pressed {   // Meet brings the button back a moment after a share stops
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                if i == 6 { await bringBrowserForward() }
                _ = await read(); pressed = await press(.share)
            }
            guard pressed else { note("error", "Meet's share button is not available."); return endShare() }
            for step in 0..<240 {   // two minutes to answer the picker
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                if ownsShare { shareTask = nil; publish(); return }
                if chosen { continue }
                if step == 5, instant, !wasPresenting {   // a page that is fully covered may ignore the press
                    await bringBrowserForward(); _ = await read(); _ = await press(.share)
                }
                if step == 1 { _ = await read(); _ = await press(.shareWindow) }
                if step >= 1 {
                    guard let client else { continue }
                    let done = await withCheckedContinuation { c in client.queue.async { c.resume(returning: client.chooseInPicker(windowTitle: Feed.title)) } }
                    if !done, instant, await withCheckedContinuation({ c in client.queue.async { c.resume(returning: client.pickerOpen()) } }) { instant = false }
                    if done { chosen = true; log.notice("feed picked in the share window") }
                    if !done && step == 6 { state.share = "picker"; publish() }
                }
            }
            note("warning", "Sharing did not start."); endShare(); publish()
        }
    }

    /// The dock is never the active app, and macOS ignores a plain activate() from such an app. So the browser is asked
    /// for the call's tab, then opened the way any app is opened.
    func openMeet() async {
        guard let app = client.flatMap({ NSRunningApplication(processIdentifier: $0.pid) }) ?? NSRunningApplication.runningApplications(withBundleIdentifier: state.browser.id).first, let url = app.bundleURL else { return }
        if app.isHidden { app.unhide() }
        var found = false
        if let client {
            let code = state.code
            found = await withCheckedContinuation { c in client.queue.async { c.resume(returning: client.openMeet(code: code)) } }
            log.notice("opening the call, tab found \(found)")
            if !found {
                let why = await withCheckedContinuation { c in client.queue.async { c.resume(returning: client.searchReport()) } }
                log.notice("no call tab: \(why, privacy: .public)")
            }
            try? await Task.sleep(for: .milliseconds(150))
            if found, NSWorkspace.shared.frontmostApplication?.processIdentifier == client.pid { return }
        }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        // The browser's windows can be out of reach until it is in front, so the tab is looked for again.
        guard let client, !found else { return }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(200))
            let code = state.code
            if await withCheckedContinuation({ c in client.queue.async { c.resume(returning: client.openMeet(code: code)) } }) { log.notice("call tab found after opening the browser"); return }
        }
    }

    private func bringBrowserForward() async {
        guard let client, let url = NSRunningApplication(processIdentifier: client.pid)?.bundleURL else { return }
        log.notice("bringing the browser forward to start the share")
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        try? await Task.sleep(for: .milliseconds(600))
    }

    /// Starting a share brings the browser or the dock forward. This gives the keyboard back to the app in use before.
    private func returnToWork() {
        guard let app = workApp, !app.isTerminated, app.processIdentifier != getpid(), app.processIdentifier != client?.pid, let url = app.bundleURL else { return }
        workApp = nil
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == getpid() || front.processIdentifier == client?.pid else { return }
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        }
    }

    private func stopShare() {
        if state.share == "starting" || state.share == "picker" { endShare(); return publish() }
        guard pending.insert("share").inserted else { return }
        publish()
        Task {
            _ = await read()
            if !(await press(.stopShare)) { note("error", "Meet's stop button is not available. Offstage now shares a black picture."); if ownsShare { feed.close() } }
            try? await Task.sleep(for: .seconds(1)); pending.remove("share"); publish()
        }
    }

    func note(_ kind: String, _ text: String) { log.notice("shown: \(text, privacy: .public)"); state.notice = .init(kind: kind, text: text); publish() }
    func setCovered(_ apps: [WindowTools.App]) { if apps != state.covered { state.covered = apps; publish() } }
    func dismiss() { state.notice = nil; publish() }
    func publish() { state.pending = pending.sorted(); onChange?(state) }
}
