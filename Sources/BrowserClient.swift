import AppKit
import ApplicationServices
import QuartzCore

/// Talks to one running browser, and only to tabs on meet.google.com. All calls run on `queue`.
/// The model keeps one of these for every browser that is open.
final class BrowserClient {
    /// Where a visible call page sits, both in screen points. A Meet tab behind another tab is not listed.
    struct View: Equatable { var window: CGRect; var page: CGRect; var mini: Bool
        var crop: CGRect { page.intersection(window).offsetBy(dx: -window.minX, dy: -window.minY).integral } }
    struct Snapshot { var code: String?; var title: String?; var reading = MeetReading(); var running = false; var found = false; var frames: [CGRect] = []; var views: [View] = [] }

    let queue = DispatchQueue(label: "meetdock.browser", qos: .userInitiated)
    let bundleID: String
    let name: String
    let pid: pid_t
    private var app: AXUIElement?
    private var enhanced = false
    private var windows: [AXUIElement] = []      // kept, because macOS lists only windows in the current Space
    private var page: AXUIElement?
    private var callTab: (code: String, tab: AXUIElement)?, lookedForTab: CFTimeInterval = 0   // kept while the call is in front
    private var buttons: [MeetParser.Role: AXUIElement] = [:]

    init(_ app: NSRunningApplication) {
        bundleID = app.bundleIdentifier ?? ""; name = app.localizedName ?? "your browser"; pid = app.processIdentifier
    }

    /// Every running app that can open web pages, plus web apps installed from a browser.
    @MainActor static func running() -> [NSRunningApplication] {
        let handlers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://meet.google.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier })
        return NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier, app.activationPolicy == .regular, app.processIdentifier != getpid() else { return false }
            return handlers.contains(id) || handlers.contains { id.hasPrefix($0 + ".app.") }
        }
    }

    /// Open browsers Offstage may not read yet. Access to the whole Mac covers them all.
    @MainActor static func blocked() -> [NSRunningApplication] { running().filter { !allowed($0.bundleIdentifier) } }

    /// Adds Offstage to macOS's request list for the named apps, or the browsers that are open.
    @MainActor static func requestAccess(to apps: [String]? = nil) {
        let ids = apps ?? blocked().compactMap(\.bundleIdentifier)
        guard !ids.isEmpty else { return }
        guard #available(macOS 27.3, *) else { _ = allowed(nil, prompt: true); return }
        let options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
                                      kAXTrustedCheckOptionTargetBundleIdentifier as String: ids]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        // macOS asks about an app only when it is really contacted. After a "no" it never asks again.
        let pids = NSWorkspace.shared.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier)
        DispatchQueue.global(qos: .userInitiated).async {
            for pid in pids {
                let e = AXUIElementCreateApplication(pid); var v: CFTypeRef?
                AXUIElementSetMessagingTimeout(e, 1)
                AXUIElementCopyAttributeValue(e, kAXWindowsAttribute as CFString, &v)
            }
        }
    }

    /// Pass nil to ask about the whole Mac.
    static func allowed(_ id: String?, prompt: Bool = false) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        if #available(macOS 27.3, *) { options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = id ?? (kAXTrustedCheckTargetAllApplications as String) }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func release() {
        if let app, enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        enhanced = false; app = nil; page = nil; callTab = nil; windows = []; buttons = [:]
    }

    // MARK: Reading

    /// Reads the call page and Meet's mini window. The mini window wins while it is open: Meet shows it when
    /// the page is out of view, and the browser then stops updating the page, so its buttons go stale.
    func snapshot() -> Snapshot {
        var out = Snapshot()
        guard Self.allowed(bundleID), attach() else { return out }
        out.running = true
        var pages: [AXUIElement] = [], mini: AXUIElement?
        for window in currentWindows() {
            let title = label(window), meet = title.localizedCaseInsensitiveContains("meet")
            if meet { enhance() }
            for area in webAreas(in: window) {
                if pageCode(area) != nil { enhance(); pages.append(area) }
                else if address(area) == "about:blank", scan(area).0.inCall { mini = area; out.code = title.range(of: "[a-z]{3}-[a-z]{4}-[a-z]{3}", options: .regularExpression).map { String(title[$0]) } }
            }
        }
        let showing = pages
        if let page, pageCode(page) != nil, !pages.contains(where: { CFEqual($0, page) }) { pages.append(page) }
        page = nil; buttons = [:]
        var best = (rank: -1, reading: MeetReading(), map: [MeetParser.Role: AXUIElement]())
        for area in pages {
            let (r, map) = scan(area), rank = r.inCall ? 3 : r.lobby ? 2 : r.canRejoin ? 1 : 0
            if rank > best.rank { best = (rank, r, map); page = area }
        }
        out.frames = [page, mini].compactMap { $0.flatMap(windowFrame) }
        for (area, isMini) in [(page, false), (mini, true)] {
            guard let area, isMini || showing.contains(where: { CFEqual($0, area) }), let w = windowFrame(area), let p = frame(area) else { continue }
            let v = View(window: w, page: p, mini: isMini)
            if v.crop.width > 80, v.crop.height > 80 { out.views.append(v) }
        }
        if let page, best.reading.inCall, let code = pageCode(page), showing.contains(where: { CFEqual($0, page) }) { rememberTab(of: page, code: code) }
        if let page { out.found = true; out.code = pageCode(page); out.title = MeetParser.name(from: label(page)); out.reading = best.reading; buttons = best.map }
        if let mini {
            let (m, map) = scan(mini)
            if m.inCall {
                out.found = true
                out.reading.inCall = true; out.reading.lobby = false; out.reading.canRejoin = false
                if m.mic != .unknown { out.reading.mic = m.mic }
                if m.camera != .unknown { out.reading.camera = m.camera }
                out.reading.presenting = out.reading.presenting || m.presenting
                buttons.merge(map) { _, new in new }
            }
        }
        return out
    }

    private func attach() -> Bool {
        guard let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated else { return false }
        if app == nil {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 1)
            app = element
        }
        return true
    }

    /// Chromium keeps page accessibility off until a client asks. Without this the dock would only work
    /// after something else had inspected the browser. Asked only of a browser that is showing Meet.
    private func enhance() {
        guard let app, (value(app, "AXEnhancedUserInterface") as? Bool) != true else { return }
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        enhanced = true
    }

    private func currentWindows() -> [AXUIElement] {
        guard let app else { return [] }
        var seen = (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let w = element(app, key), !seen.contains(where: { CFEqual($0, w) }) { seen.append(w) }
        }
        for w in windows where !seen.contains(where: { CFEqual($0, w) }) && value(w, kAXRoleAttribute) != nil { seen.append(w) }
        windows = seen
        return seen
    }

    private func webAreas(in root: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = [], queue = [(root, 0)], visited = 0
        while !queue.isEmpty, visited < 600 {
            let (node, depth) = queue.removeFirst(); visited += 1
            if (value(node, kAXRoleAttribute) as? String) == "AXWebArea" { found.append(node); continue }
            if depth < 22 { queue += children(node).map { ($0, depth + 1) } }
        }
        return found
    }

    private func windowFrame(_ area: AXUIElement) -> CGRect? {
        element(area, kAXWindowAttribute).flatMap(frame)
    }
    private func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func address(_ area: AXUIElement) -> String? {
        let raw = value(area, "AXURL")
        return (raw as? URL)?.absoluteString ?? raw as? String
    }
    private func pageCode(_ area: AXUIElement) -> String? { address(area).flatMap(MeetParser.code(from:)) }

    private func scan(_ area: AXUIElement) -> (MeetReading, [MeetParser.Role: AXUIElement]) {
        var labels: [String] = [], map: [MeetParser.Role: AXUIElement] = [:]
        for button in buttonElements(in: area) {
            for key in [kAXDescriptionAttribute, kAXTitleAttribute] {
                guard let label = value(button, key) as? String, !label.isEmpty else { continue }
                if let (role, _) = MeetParser.role(of: label) { labels.append(label); if map[role] == nil { map[role] = button } }
                break
            }
        }
        return (MeetParser.read(labels), map)
    }

    private func buttonElements(in area: AXUIElement) -> [AXUIElement] {
        do {
            let query: [String: Any] = ["AXSearchKey": "AXButtonSearchKey", "AXDirection": "AXDirectionNext", "AXResultsLimit": 300, "AXVisibleOnly": false]
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(area, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &result) == .success,
               let list = result as? [AXUIElement],
               Set(list.compactMap { MeetParser.role(of: label($0))?.0 }).isSuperset(of: [.leave, .mic, .camera]) { return list }
        }
        var found: [AXUIElement] = [], stack = [area], visited = 0
        while let node = stack.popLast(), visited < 6000 {
            visited += 1
            let role = value(node, kAXRoleAttribute) as? String
            if ["AXButton", "AXCheckBox", "AXToggleButton", "AXMenuItem", "AXPopUpButton"].contains(role ?? "") { found.append(node) }
            stack += children(node)
        }
        return found
    }

    /// Diagnostic: recognised controls only.
    func report() -> String { "  controls: " + buttons.keys.map { "\($0)" }.sorted().joined(separator: ", ") + " | windows reachable: \(windows.count)" }

    // MARK: Acting

    func press(_ role: MeetParser.Role) -> Bool {
        guard let button = buttons[role] else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    /// Selects the call's tab and puts its window in front. False when no Meet tab was found.
    func openMeet(code: String?) -> Bool {
        guard Self.allowed(bundleID), attach(), let app, let window = selectCall(code: code) else { return false }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return true
    }

    /// Looks for the call by its address and its tab's name, then uses the tab it was last seen in. Returns its window.
    private func selectCall(code: String?, search: Bool = true) -> AXUIElement? {
        if search, let (window, tab) = findMeet(code: code) {
            guard let tab else { return window }
            if AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success { return window }
        }
        guard let kept = callTab, code == nil || kept.code == code, let window = element(kept.tab, kAXWindowAttribute),
              AXUIElementPerformAction(kept.tab, kAXPressAction as CFString) == .success else { return nil }
        return window
    }

    /// While the call is in front, the selected tab is the call's, whatever its name is.
    private func rememberTab(of page: AXUIElement, code: String) {
        if let t = callTab, t.code == code, value(t.tab, kAXRoleAttribute) != nil { return }
        guard CACurrentMediaTime() - lookedForTab > 3 else { return }
        lookedForTab = CACurrentMediaTime(); callTab = nil
        guard let window = currentWindows().first(where: { w in webAreas(in: w).contains { CFEqual($0, page) } }) else { return }
        let all = tabs(in: window)
        callTab = (all.first { label($0).contains(code) } ?? all.first { (value($0, kAXValueAttribute) as? Int) == 1 }).map { (code, $0) }
    }

    /// Why the call's tab was not found, for the log. Numbers only.
    func searchReport() -> String {
        let all = currentWindows()
        return "windows \(all.count), tabs \(all.map { tabs(in: $0).count }), pages \(all.map { webAreas(in: $0).count }), tab kept \(callTab != nil)"
    }

    /// The window with the call, and its tab when another tab is in front of it.
    func findMeet(code: String?) -> (window: AXUIElement, tab: AXUIElement?)? {
        let all = currentWindows()
        if let w = all.first(where: { w in webAreas(in: w).contains { a in pageCode(a).map { code == nil || $0 == code } ?? false } }) { return (w, nil) }
        var second: (AXUIElement, AXUIElement)?
        for w in all {
            for tab in tabs(in: w) {
                let name = label(tab)
                if let code, name.contains(code) { return (w, tab) }
                if second == nil, name.range(of: "^(Google )?Meet($|[^a-zA-Z])", options: .regularExpression) != nil { second = (w, tab) }
            }
        }
        return second.map { ($0.0, $0.1) }
    }

    /// What the search for the call's tab has to go on, for `--inspect`. Names of other tabs are left out.
    func tabReport() -> String {
        func masked(_ s: String) -> String { s.range(of: "meet|[a-z]{3}-[a-z]{4}-[a-z]{3}", options: [.regularExpression, .caseInsensitive]) != nil ? s : "(\(s.count) letters)" }
        return currentWindows().map { w in
            var queue = [w], visited = 0, roles: [String: Int] = [:], hits: [String] = []
            while !queue.isEmpty, visited < 8000 {
                let n = queue.removeFirst(), role = value(n, kAXRoleAttribute) as? String ?? "?"; visited += 1; roles[role, default: 0] += 1
                let texts = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute].map { masked(value(n, $0) as? String ?? "") }
                if role != "AXWindow", texts.contains(where: { !$0.hasPrefix("(") }) { hits.append("    node \(visited) \(role) \(value(n, kAXSubroleAttribute) as? String ?? "") \(texts)") }
                if role != "AXWebArea" { queue += children(n) }
            }
            return "  found \(findMeet(code: nil).map { $0.tab.map { masked(label($0)) } ?? "in front" } ?? "nothing") window \(masked(label(w))) nodes \(visited) tabs \(tabs(in: w).count) roles \(roles.sorted { $0.value > $1.value }.prefix(9).map { "\($0.key) \($0.value)" })\n" + hits.prefix(12).joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private func tabs(in window: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = [], queue = [window], visited = 0
        while !queue.isEmpty, visited < 3000 {
            let n = queue.removeFirst(), role = value(n, kAXRoleAttribute) as? String; visited += 1
            if role == "AXWebArea" { continue }
            if role == "AXRadioButton" || role == "AXTab" { out.append(n) } else { queue += children(n) }
        }
        return out
    }

    /// Picks the feed window in Brave's own share picker. Returns false while no such picker is open.
    /// The macOS system picker belongs to macOS, so it is never touched.
    func chooseInPicker(windowTitle: String) -> Bool {
        for window in currentWindows() {
            guard let sheet = pickerRoot(in: window) else { continue }
            let nodes = descendants(of: sheet, limit: 2500)
            if let tab = nodes.first(where: { ["AXRadioButton", "AXTab"].contains(value($0, kAXRoleAttribute) as? String ?? "") && label($0) == "Window" }),
               (value(tab, kAXValueAttribute) as? Int) != 1 {
                AXUIElementPerformAction(tab, kAXPressAction as CFString); return false
            }
            guard let item = nodes.first(where: { label($0).contains(windowTitle) }) else { return false }
            if AXUIElementPerformAction(item, kAXPressAction as CFString) != .success {
                AXUIElementSetAttributeValue(item, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            }
            usleep(150_000)
            guard let share = descendants(of: sheet, limit: 2500).first(where: { (value($0, kAXRoleAttribute) as? String) == "AXButton" && label($0) == "Share" }),
                  (value(share, kAXEnabledAttribute) as? Bool) == true else { return false }
            return AXUIElementPerformAction(share, kAXPressAction as CFString) == .success
        }
        return false
    }

    func pickerOpen() -> Bool { currentWindows().contains { pickerRoot(in: $0) != nil } }

    /// The browser's own window that asks what to share.
    nonisolated static func isPicker(_ title: String) -> Bool {
        let s = title.lowercased()
        return s.contains("choose what to share") || s.contains("wants to share the contents")
    }

    private func pickerRoot(in window: AXUIElement) -> AXUIElement? {
        let isPicker: (AXUIElement) -> Bool = { Self.isPicker(self.label($0)) }
        if isPicker(window) { return window }
        return children(window).first(where: isPicker)
    }

    // MARK: Helpers

    private func descendants(of root: AXUIElement, limit: Int) -> [AXUIElement] {
        var out: [AXUIElement] = [], queue = [root]
        while !queue.isEmpty, out.count < limit { let n = queue.removeFirst(); out.append(n); queue += children(n) }
        return out
    }
    private func label(_ e: AXUIElement) -> String {
        for k in [kAXTitleAttribute, kAXDescriptionAttribute] { if let s = value(e, k) as? String, !s.isEmpty { return s } }
        return ""
    }
    private func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private func element(_ e: AXUIElement, _ key: String) -> AXUIElement? {
        guard let v = value(e, key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    private func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
}
