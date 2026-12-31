import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Moves and opens other apps' windows, only in apps the user has allowed one by one.
@MainActor
final class WindowTools {
    struct App: Encodable, Equatable { var id: String; var name: String }
    private struct Moved { var pid: pid_t; var from: CGRect; var to: CGRect }
    private var moved: [CGWindowID: Moved] = [:]
    private var tries: [CGWindowID: Int] = [:]

    /// Slides windows out from under the dock, and narrows only those too wide to fit beside it.
    /// Returns the apps in the way that Offstage may not move yet.
    func makeRoom(for dock: NSWindow) -> [App] {
        guard dock.isVisible, NSEvent.pressedMouseButtons == 0, let screen = dock.screen, let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              list.contains(where: { ($0[kCGWindowNumber as String] as? Int) == dock.windowNumber }) else { return [] }
        let edge = dock.frame.minX, left = screen.frame.minX
        let area = CGRect(x: left, y: top - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        var blocked: [App] = [], under = Set<CGWindowID>()
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let number = w[kCGWindowNumber as String] as? CGWindowID, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 200, r.height > 150, r.maxX > edge + 2,
                  area.contains(CGPoint(x: r.midX, y: r.midY)),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, let id = app.bundleIdentifier else { continue }
            guard BrowserClient.allowed(id) else {
                let item = App(id: id, name: app.localizedName ?? id)
                if !blocked.contains(item) { blocked.append(item) }
                continue
            }
            under.insert(number)
            guard tries[number, default: 0] < 3, let element = Self.element(pid, frame: r) else { continue }
            tries[number, default: 0] += 1
            let room = edge - left
            let to = r.width <= room ? CGRect(x: edge - r.width, y: r.minY, width: r.width, height: r.height) : CGRect(x: left, y: r.minY, width: room, height: r.height)
            Self.set(element, to)
            moved[number] = Moved(pid: pid, from: moved[number]?.from ?? r, to: to)
            log.notice("made room, narrowed \(r.width > room)")
        }
        tries = tries.filter { under.contains($0.key) }   // moved clear, so it may be moved again later
        return blocked
    }

    /// When Offstage goes away or changes size, puts back windows that are still where the dock left them.
    func putBack() {
        for m in moved.values { if let e = Self.element(m.pid, frame: m.to) { Self.set(e, m.from) } }
        moved = [:]; tries = [:]
    }

    /// Brings back a minimized or hidden window. Without access to that app, macOS still reopens
    /// one minimized window when the app has nothing else open.
    func open(_ w: SCWindow) async {
        guard let owner = w.owningApplication, let app = NSRunningApplication(processIdentifier: owner.processID) else { return }
        if app.isHidden { app.unhide() }
        if BrowserClient.allowed(owner.bundleIdentifier) {
            if let e = Self.minimized(w) {
                AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                return
            }
        }
        if let url = app.bundleURL {
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        }
    }

    /// Puts one window in front of all others, on the display that `area` belongs to. `area` is the free part of that
    /// display. A window already there keeps its place; one from another display moves over, and shrinks only if too big.
    /// A full-screen window stays on its own desktop. Nil when it could not be brought forward, else whether it moved.
    func front(_ w: SCWindow, on screen: NSScreen, area: NSRect) async -> Bool? {
        guard let owner = w.owningApplication, let app = NSRunningApplication(processIdentifier: owner.processID),
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], w.windowID) as? [[String: Any]])?.first
        let now = (info?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? w.frame
        var moves = false
        if BrowserClient.allowed(owner.bundleIdentifier) {
            let here = Self.windows(owner.processID).filter { Self.sits($0, at: now) }
            if let e = here.first(where: { (Self.value($0, kAXTitleAttribute) as? String) == w.title }) ?? here.first {
                func flip(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
                let target = flip(screen.frame), free = flip(area)
                if (Self.value(e, "AXFullScreen") as? Bool) != true, !target.contains(CGPoint(x: now.midX, y: now.midY)) {
                    let size = CGSize(width: min(now.width, free.width), height: min(now.height, free.height))
                    Self.set(e, CGRect(x: free.midX - size.width / 2, y: free.midY - size.height / 2, width: size.width, height: size.height))
                    moves = true
                }
                AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(e, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(owner.processID), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                try? await Task.sleep(for: .milliseconds(200))
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == owner.processID { return moves }
            }
        }
        guard let url = app.bundleURL else { return nil }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        return (try? await NSWorkspace.shared.openApplication(at: url, configuration: c)) == nil ? nil : moves
    }

    /// True when a window that is off screen can be brought back. Nil when the app gives no answer.
    static func canReopen(_ w: SCWindow) -> Bool? {
        guard let owner = w.owningApplication, BrowserClient.allowed(owner.bundleIdentifier) else { return nil }
        if NSRunningApplication(processIdentifier: owner.processID)?.isHidden == true { return true }
        let app = AXUIElementCreateApplication(owner.processID)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard value(app, kAXWindowsAttribute) is [AXUIElement] else { return nil }
        return minimized(w) != nil
    }

    /// Finds a minimized window by its place and size, because some apps report another title here than on screen.
    /// The title decides only between windows in the same place.
    private static func minimized(_ w: SCWindow) -> AXUIElement? {
        guard let pid = w.owningApplication?.processID else { return nil }
        let all = windows(pid).filter { (value($0, kAXMinimizedAttribute) as? Bool) == true }
        let placed = all.filter { sits($0, at: w.frame) }
        func titled(_ e: AXUIElement) -> Bool { (value(e, kAXTitleAttribute) as? String) == w.title }
        return placed.first(where: titled) ?? (placed.count == 1 ? placed[0] : nil) ?? all.first(where: titled)
    }

    // MARK: Helpers

    private static func windows(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        return value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    }
    private static func element(_ pid: pid_t, frame f: CGRect) -> AXUIElement? {
        windows(pid).first { sits($0, at: f) }
    }
    private static func sits(_ e: AXUIElement, at f: CGRect) -> Bool {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute) else { return false }
        var o = CGPoint.zero, z = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(s as! AXValue, .cgSize, &z)
        return abs(o.x - f.minX) < 3 && abs(o.y - f.minY) < 3 && abs(z.width - f.width) < 3 && abs(z.height - f.height) < 3
    }
    private static func set(_ e: AXUIElement, _ f: CGRect) {
        var o = f.origin, z = f.size
        if let v = AXValueCreate(.cgSize, &z) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) }
        if let v = AXValueCreate(.cgPoint, &o) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
    }
    private static func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
}
