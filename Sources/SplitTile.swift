import AppKit

/// Tells whether a display shows a full-screen app. macOS has no public call for it.
@MainActor
enum Spaces {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func call<T>(_ name: String, as type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
    private static let connection = call("SLSMainConnectionID", as: (@convention(c) () -> Int32).self)?()
    private static let current = call("SLSManagedDisplayGetCurrentSpace", as: (@convention(c) (Int32, CFString) -> UInt64).self)
    private static let kind = call("SLSSpaceGetType", as: (@convention(c) (Int32, UInt64) -> Int32).self)

    /// The full-screen space on this display, nil on a normal desktop.
    static func fullScreen(on screen: NSScreen) -> UInt64? {
        guard let connection, let current, let kind, let uuid = screen.uuid else { return nil }
        let space = current(connection, uuid as CFString)
        return space != 0 && kind(connection, space) == 4 ? space : nil
    }
}

/// The dock's half of a macOS Split View, next to an app that is full screen. A window in a split cannot be on the
/// desktops as well, so this is a second window, and the dock's page moves between the two.
/// Joining another app's full-screen space is an AppKit call that is not public. Without it, the dock is just not shown there.
final class SplitTile: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: DockSize.full.width, height: 800), styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Offstage"
        isReleasedWhenClosed = false; hidesOnDeactivate = false
        backgroundColor = .black; appearance = NSAppearance(named: .darkAqua)
        minSize = NSSize(width: DockSize.minimal.width, height: 200)
        collectionBehavior = [.fullScreenPrimary, .fullScreenAllowsTiling]
    }
    override var canBecomeKey: Bool { NSApp.isActive }

    private static let canJoin = NSSelectorFromString("_canJoinActiveFullScreenSpace")
    private static let join = NSSelectorFromString("_joinActiveFullScreenSpaceUsingPosition:")
    private static let right: UInt = 1

    var joined: Bool { isVisible && styleMask.contains(.fullScreen) }
    func shows(on s: NSScreen) -> Bool { joined && isOnActiveSpace && screen == s }

    /// Becomes the right side of the full-screen space that is showing.
    func join(width: CGFloat) -> Bool {
        guard responds(to: Self.canJoin), responds(to: Self.join) else { return false }
        limit(width)
        typealias Can = @convention(c) (AnyObject, Selector) -> Bool
        typealias Join = @convention(c) (AnyObject, Selector, UInt) -> Bool
        guard unsafeBitCast(method(for: Self.canJoin), to: Can.self)(self, Self.canJoin) else { return false }
        return unsafeBitCast(method(for: Self.join), to: Join.self)(self, Self.join, Self.right)
    }
    /// The app on the left takes up or gives the difference.
    func setWidth(_ width: CGFloat) {
        guard joined, abs(frame.width - width) > 0.5 else { return }
        limit(width)
        setFrame(NSRect(x: frame.maxX - width, y: frame.minY, width: width, height: frame.height), display: true)
    }
    private func limit(_ width: CGFloat) {
        minFullScreenContentSize = NSSize(width: width, height: 200); maxFullScreenContentSize = NSSize(width: width, height: 10000)
    }
    /// The app on the left gets the whole screen back. Only closing works: a window that is just hidden still counts
    /// as full screen, and macOS then never lets it join again. It is ready for the next split a moment later.
    func leave() { partner = nil; if isVisible || styleMask.contains(.fullScreen) { close() } }
    var ready: Bool { !isVisible && !styleMask.contains(.fullScreen) }

    /// True when the user took it out of the split. macOS then leaves it on the desktop as an ordinary, empty window.
    var takenOut: Bool { isVisible && !styleMask.contains(.fullScreen) }

    /// The app's window on the left, and when the split began.
    var partner: (window: CGWindowID, since: CFTimeInterval)?
    /// True once that window has left the split or is closed. Its frame stays the same while another space is showing.
    var abandoned: Bool {
        guard joined, let partner, CACurrentMediaTime() - partner.since > 2, let screen else { return false }
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], partner.window) as? [[String: Any]])?.first,
              let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return true }
        return abs(r.width + frame.width - screen.frame.width) > 40 || abs(r.height - frame.height) > 40
    }
}

/// The visible part of the macOS Dock. Its window covers the whole display, so its size comes from Accessibility.
@MainActor
enum MacDock {
    private(set) static var frame: NSRect?
    /// True when it changed. While the pointer is on the Dock its icons may be magnified, so that size does not count.
    @discardableResult static func refresh() -> Bool {
        if let frame, frame.insetBy(dx: -40, dy: -40).contains(NSEvent.mouseLocation) { return false }
        guard let now = read(), now != frame else { return false }   // no answer this time: the last size still counts
        frame = now
        log.notice("macOS Dock at \(NSStringFromRect(now), privacy: .public)")
        return true
    }
    private static func read() -> NSRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let e = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(e, 0.3)
        func value(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        guard let list = (value(e, kAXChildrenAttribute) as? [AXUIElement])?.first(where: { (value($0, kAXRoleAttribute) as? String) == kAXListRole }),
              let p = value(list, kAXPositionAttribute), let z = value(list, kAXSizeAttribute) else { return nil }
        var o = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(z as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return NSRect(x: o.x, y: top - o.y - size.height, width: size.width, height: size.height)
    }
}
