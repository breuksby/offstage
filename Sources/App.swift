import AppKit
import ScreenCaptureKit
import ServiceManagement
import WebKit

/// Never takes the keyboard from the work app. It can only be typed into when opened from the macOS Dock.
final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { NSApp.isActive }

    /// Minimize is the only window button, in the corner where close would be.
    override func layoutIfNeeded() { super.layoutIfNeeded(); placeButtons() }
    var titleRow: CGFloat = 22   // middle of the title row from the top, moves while the dock is pulled
    var gliding = false, size = DockSize.full
    /// macOS keeps a title bar above the Dock's height. The bar may go to the very corner of the display.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { size == .bar ? r : super.constrainFrameRect(r, to: screen) }
    func placeButtons() {
        guard let close = standardWindowButton(.closeButton), let mini = standardWindowButton(.miniaturizeButton) else { return }
        close.isHidden = true; mini.isHidden = size.small || gliding; standardWindowButton(.zoomButton)?.isHidden = true
        // The title sits in the same row, 44 points high, so the button is centered on it.
        let spot = NSPoint(x: (size == .full ? 16 : 12) * frame.width / size.width, y: (mini.superview?.bounds.height ?? 32) - titleRow - mini.frame.height / 2)
        if mini.frame.origin != spot { mini.setFrameOrigin(spot) }
    }
    /// Brings the dock back, also from the macOS Dock.
    func show() { if isMiniaturized { deminiaturize(nil) }; orderFrontRegardless(); placeButtons() }
}

extension NSScreen {
    var number: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
    /// Stays the same when a display is unplugged and connected again.
    var uuid: String? { CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } }
}

/// The dock has these sizes and nothing in between.
enum DockSize: String, CaseIterable {
    case full, compact, minimal
    case bar   // minimal lying down, in the bottom right corner
    var width: CGFloat { switch self { case .full: 332; case .compact: 166; case .minimal, .bar: 52 } }   // a bar is as wide as its buttons
    var small: Bool { self == .minimal || self == .bar }   // buttons only, no list
    /// Chosen in the 3-dot menu. Offstage takes it at once and opens with it. Dragging changes the size only until it closes.
    static var byDefault: DockSize { DockSize(rawValue: UserDefaults.standard.string(forKey: "defaultSize") ?? "") ?? .full }
    static func nearest(_ width: CGFloat) -> DockSize { [full, compact, minimal].min { abs($0.width - width) < abs($1.width - width) }! }
    /// Minimal is only as large as its buttons: 44 by 44 points each, 4 between and around them.
    /// "No call" is not a button and keeps its label, which takes 8 more.
    static func height(rows: Int, label: Bool) -> CGFloat { CGFloat(rows) * 48 + 4 + (label ? 8 : 0) }
    /// How far the dock gives when it is pulled away from a size: less and less, and never past 28 points.
    static func give(_ pull: CGFloat) -> CGFloat { let most: CGFloat = 28; return (pull < 0 ? -1 : 1) * most * (1 - 1 / (abs(pull) * 0.55 / most + 1)) }
}

/// Dragging this jumps from one size to the next. There are two: a grip centered on the dock's left
/// edge, and the rest of that edge, which shows nothing itself and lights up the grip.
/// The top edge has the same pair. It only goes to the bar and back.
final class EdgeHandle: NSView {
    enum Side: CaseIterable { case left, top }
    private let side: Side
    private var cursor: NSCursor { side == .left ? .resizeLeftRight : .resizeUpDown }
    private var pointer: CGFloat { side == .left ? NSEvent.mouseLocation.x : NSEvent.mouseLocation.y }
    var onGrab: ((CGFloat) -> Void)?, onDrag: ((CGFloat) -> Void)?, onDone: (() -> Void)?, onInside: (() -> Void)?
    weak var grip: EdgeHandle?   // set on the dock's own edge
    private var inside = false { didSet { changed(); onInside?() } }
    private var dragging = false { didSet { changed() } }
    var bend: CGFloat = 0 { didSet { if bend != oldValue { needsDisplay = true } } }   // -1 pushed in, 1 pulled out
    var plain = false { didSet { if plain != oldValue { needsDisplay = true } } }   // draws nothing, but can still be dragged
    private var lit = false { didSet { needsDisplay = true } }
    private func changed() { if let grip { grip.lit = inside || dragging } else { lit = inside || dragging } }
    init(_ side: Side, frame: NSRect) {
        self.side = side; super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.splitter); setAccessibilityLabel(side == .left ? "Offstage size" : "Offstage as a bar")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with e: NSEvent) { cursor.set() }
    override func mouseEntered(with e: NSEvent) { inside = true; cursor.set() }
    override func mouseExited(with e: NSEvent) { inside = false; if !dragging { NSCursor.arrow.set() } }
    override func mouseDown(with e: NSEvent) { dragging = true; onGrab?(pointer) }
    override func mouseDragged(with e: NSEvent) { cursor.set(); onDrag?(pointer) }
    override func mouseUp(with e: NSEvent) { dragging = false; NSCursor.arrow.set(); onDone?() }
    override func draw(_ r: NSRect) {
        guard grip == nil, !plain else { return }
        // White with a dark rim, so it shows on any wallpaper.
        // Bends like a bow: the middle goes with the pointer, the ends stay behind.
        // Drawn standing up. On the top edge x and y trade places, and pulled out means up.
        let top = side == .top, thin = top ? bounds.midY : bounds.midX, y = top ? bounds.midX : bounds.midY, out = top ? -bend : bend
        if top { (NSAffineTransform(transform: AffineTransform(m11: 0, m12: 1, m21: 1, m22: 0, tX: 0, tY: 0))).concat() }
        let ends = thin + 1.75 * out, middle = thin - 1.75 * out
        let bow = NSBezierPath(); bow.lineCapStyle = .round
        bow.move(to: NSPoint(x: ends, y: y - 20))
        bow.curve(to: NSPoint(x: middle, y: y), controlPoint1: NSPoint(x: (ends + middle) / 2, y: y - 13), controlPoint2: NSPoint(x: middle, y: y - 7))
        bow.curve(to: NSPoint(x: ends, y: y + 20), controlPoint1: NSPoint(x: middle, y: y + 7), controlPoint2: NSPoint(x: (ends + middle) / 2, y: y + 13))
        bow.lineWidth = 9; NSColor.black.withAlphaComponent(0.35).setStroke(); bow.stroke()
        bow.lineWidth = 8; NSColor(white: lit ? 1 : 0.88, alpha: 1).setStroke(); bow.stroke()   // solid, or its two halves would differ
        // A thin gray line in the middle part. It is the same curve, so it bends along.
        NSBezierPath(rect: NSRect(x: 0, y: y - 9, width: 2 * thin, height: 18)).addClip()
        bow.lineWidth = 2; NSColor(white: lit ? 0 : 0.55, alpha: 1).setStroke(); bow.stroke()
    }
}

/// Holds the grip, half on the dock and half on the desktop. It is its own window because a window cannot draw past its edge.
final class GripPanel: NSPanel {
    let handle: EdgeHandle
    private let side: EdgeHandle.Side
    init(_ side: EdgeHandle.Side) {
        self.side = side
        handle = EdgeHandle(side, frame: side == .left ? NSRect(x: 0, y: 0, width: 16, height: 72) : NSRect(x: 0, y: 0, width: 72, height: 16))
        super.init(contentRect: handle.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; hidesOnDeactivate = false; isOpaque = false; hasShadow = false
        backgroundColor = NSColor.black.withAlphaComponent(0.01)   // fully clear parts would let clicks through
        ignoresMouseEvents = true; alphaValue = 0   // until the pointer is near the edge
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)   // always above the dock
        collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .fullScreenDisallowsTiling, .ignoresCycle]
        contentView = handle
    }
    override var canBecomeKey: Bool { false }
    private(set) var revealed = false
    func reveal(_ on: Bool) {
        guard on != revealed else { return }
        revealed = on; ignoresMouseEvents = !on
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = on ? 1 : 0 }
    }
    /// Follows the dock. Shown only while the dock is, and while its size can change.
    /// `ceiling` is the menu bar: a grip on the top edge stays below it, because the menu bar would cover half of it.
    func follow(_ dock: NSWindow, on: Bool, ceiling: CGFloat) {
        guard on, dock.isVisible, !dock.isMiniaturized else { return orderOut(nil) }
        setFrameOrigin(side == .left ? NSPoint(x: dock.frame.minX - frame.width / 2, y: (dock.frame.midY - frame.height / 2).rounded())
            : NSPoint(x: (dock.frame.midX - frame.width / 2).rounded(), y: min(dock.frame.maxY - frame.height / 2, ceiling - frame.height)))
        if !isVisible { orderFrontRegardless() }
    }
}

/// Lets the first click land on a button.
final class DockWebView: WKWebView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

/// Follows the pointer over the dock while another app is active, which WebKit does not do.
final class HoverTracker: NSResponder {
    var onMove: (() -> Void)?
    private var marked = false
    private weak var web: WKWebView?
    init(_ web: WKWebView) {
        self.web = web; super.init()
        web.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseMoved(with e: NSEvent) {
        onMove?()
        guard let web else { return }
        let p = web.convert(e.locationInWindow, from: nil)
        marked = true
        web.evaluateJavaScript("window.meetDockHover?.(\(p.x), \(web.isFlipped ? p.y : web.bounds.height - p.y))")
    }
    override func mouseExited(with e: NSEvent) { onMove?(); leave() }
    /// Also called when the pointer moves elsewhere, in case the exit was missed.
    func leave() { if marked { marked = false; web?.evaluateJavaScript("window.meetDockHover?.()") } }
}

final class UIFiles: NSObject, WKURLSchemeHandler {
    func webView(_ v: WKWebView, start task: WKURLSchemeTask) {
        let root = Bundle.main.resourceURL!.appendingPathComponent("ui").standardizedFileURL
        let url = task.request.url!, file = root.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "woff2": "font/woff2", "png": "image/png", "jpg": "image/jpeg"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": types[file.pathExtension] ?? "application/octet-stream"])!)
        task.didReceive(data); task.didFinish()
    }
    func webView(_ v: WKWebView, stop task: WKURLSchemeTask) {}
}

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    static func main() { let app = NSApplication.shared, d = AppDelegate(); app.delegate = d; app.setActivationPolicy(.regular); app.run(); _ = d }

    /// Minimal has no list and no room for alerts, so it opens for those and then closes again.
    private enum Peek: String { case pick, alert }
    private var peek: Peek?
    private var chosenSize = DockSize.byDefault
    private var openSize = !DockSize.byDefault.small ? DockSize.byDefault : DockSize(rawValue: UserDefaults.standard.string(forKey: "openSize") ?? "") ?? .full   // the last one with a list
    private var beforeBar = DockSize(rawValue: UserDefaults.standard.string(forKey: "beforeBar") ?? "") ?? .full   // where the bar goes back to
    private var sizeAtRoom: DockSize?
    private var pointer: CGFloat = 0   // its last place during a drag
    private var coasting = false, pause: DispatchWorkItem?
    private var grab: CGFloat?, stretch: CGFloat = 0, spring: Timer?   // grab: pointer to edge, set while dragging
    private var side = EdgeHandle.Side.left   // the edge that is or was pulled
    /// Only setup needs the full width.
    private var resizable: Bool { model.state.phase != "setup" }
    private var size: DockSize { !resizable ? .full : peek != nil && chosenSize.small ? openSize : tiled && chosenSize == .bar ? .minimal : chosenSize }   // a split is as high as the screen, so the bar stands up there
    private var hasAlert: Bool { model.state.notice != nil || (model.state.phase != "setup" && !model.state.covered.isEmpty) }
    /// Minimal shows five buttons in a call, one at other times, and one more for an alert.
    private var rows: Int { (model.state.phase == "call" ? 5 : 1) + (hasAlert ? 1 : 0) }
    private var noCall: Bool { model.state.phase == "idle" && model.state.blocked.isEmpty }
    private var minimalHeight: CGFloat { DockSize.height(rows: rows, label: noCall) }
    private func baseSize(in area: NSRect) -> NSSize {
        switch size {
        case .minimal: NSSize(width: size.width, height: minimalHeight)
        case .bar: NSSize(width: DockSize.height(rows: rows, label: false), height: DockSize.height(rows: 1, label: noCall))
        default: NSSize(width: size.width, height: area.height)
        }
    }
    private let model = Model()
    private let updates = Updates()
    private let grips: [EdgeHandle.Side: GripPanel] = [.left: GripPanel(.left), .top: GripPanel(.top)]
    private var edges: [EdgeHandle.Side: EdgeHandle] = [:]
    private let tile = SplitTile()
    private var tiled = false   // the page is in the split, not in the window on the desktops
    private var place: NSWindow { tiled ? tile : window }
    private var declined: UInt64?   // the user took the dock out of this full-screen space
    /// A window in a split has no buttons of its own, so this one stands in the same place as on the desktop.
    private lazy var tileMinimize: NSButton? = {
        let b = NSWindow.standardWindowButton(.miniaturizeButton, for: [.titled, .miniaturizable])
        b?.target = self; b?.action = #selector(minimizeTile); b?.isEnabled = true
        return b
    }()
    @objc private func minimizeTile() {
        host(inTile: false); tile.leave()
        window.alphaValue = 1; window.miniaturize(nil)
        log.notice("minimized from the split")
    }
    private var joins: [CFTimeInterval] = []   // splits of the last seconds. After four it waits, so it can never go back and forth between spaces
    private var fullSpace: (id: UInt64, since: CFTimeInterval, tries: Int)?
    private var content: NSView!
    private var window: DockPanel!, web: DockWebView!, hover: HoverTracker?
    private var recent: [NSRunningApplication] = []
    /// The last app that is not the browser holding the call: the left half.
    private var splitApp: NSRunningApplication? { recent.first { !$0.isTerminated && $0.bundleIdentifier != model.state.browser.id } }
    private var last = Data()

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid(), app.activationPolicy == .regular else { return }
        recent = Array(([app] + recent.filter { $0.processIdentifier != app.processIdentifier }).prefix(6))
    }

    private func joined() {
        afterMeeting?.cancel()
        if window.isMiniaturized { chosenSize = .byDefault; if !chosenSize.small { openSize = chosenSize } }   // opening again counts as a new start
        pin(to: chosenScreen ?? workScreen()); window.show(); placeGrip(); fitSpace()
    }

    /// Fixes the dock to the right edge, so the rest of the screen stays a normal desktop.
    private func pin(to screen: NSScreen? = nil) {
        if tiled { return fillTile() }
        guard let target = screen ?? chosenScreen ?? window.screen ?? NSScreen.main else { return }
        let area = freeArea(target)
        let base = baseSize(in: area), top = side == .top
        // The tall sizes already reach the menu bar, so they cannot be pulled up.
        let pull = top && !size.small ? min(0, stretch) : stretch, soft: CGFloat = size.small ? 0.35 : 0.15
        // Pulled, the dock behaves like a pillow: squeezed on two sides it gets a little larger on the others, and the other way around.
        let along = top ? (base.height + pull) / base.height : (base.width + pull) / base.width, across = 1 - (along - 1) * soft
        let wide = top ? across : along, tall = top ? along : across
        let width = (base.width * wide).rounded(), height = top || size.small ? (base.height * tall).rounded() : base.height
        let corner = size == .bar ? barCorner(base, on: target, area: area) : NSPoint(x: area.maxX, y: area.minY)
        // Another size, another number of buttons, or a macOS Dock that grew: glide there from where the dock is now.
        if let old = lastBase, old.size != base || old.kind != size || old.corner != corner, old.area == area, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            startGlide(fade: old.kind != size)
        } else if lastBase?.area != area { endGlide() }
        lastBase = (base, area, size, corner)
        // The bar sits in the corner and minimal in the middle. A pull at the top leaves the bottom edge where it is.
        let bottom = size == .bar ? corner.y : (area.midY - (top ? base.height : height) / 2).rounded()
        var frame = NSRect(x: corner.x - width, y: bottom, width: width, height: height)
        if let g = glide {
            let left = glideLeft
            func mix(_ to: CGFloat, _ from: CGFloat) -> CGFloat { (to + (from - to) * left).rounded() }
            frame.size = NSSize(width: mix(width, g.from.width), height: mix(height, g.from.height))
            frame.origin = NSPoint(x: mix(corner.x, g.from.maxX) - frame.width, y: mix(bottom, g.from.minY))
        }
        window.size = size
        if window.frame != frame { window.setFrame(frame, display: true) }
        window.titleRow = (height - base.height * tall) / 2 + 22 * tall; window.gliding = glide != nil; window.placeButtons()
        placeContent(base, wide: wide, tall: tall, at: NSPoint(x: frame.width - width, y: bottom - frame.minY + (height - base.height * tall) / 2))
        placeGrip()
    }

    /// Where the bar's bottom right corner goes: the corner of the display, or above the macOS Dock when the Dock reaches that far.
    private func barCorner(_ bar: NSSize, on screen: NSScreen, area: NSRect) -> NSPoint {
        let all = screen.frame, wanted = NSRect(x: all.maxX - bar.width, y: all.minY, width: bar.width, height: bar.height)
        if area.minY == all.minY, area.maxX == all.maxX { return NSPoint(x: all.maxX, y: all.minY) }   // no Dock on this side
        // Some room beside the Dock. Without knowing where it ends, the bar stays clear of it.
        guard let dock = MacDock.frame, !dock.insetBy(dx: -12, dy: -12).intersects(wanted) else { return NSPoint(x: area.maxX, y: area.minY) }
        return NSPoint(x: all.maxX, y: all.minY)
    }

    /// In a split macOS sets the height and moves the app on the left, so the dock only picks its width.
    private func fillTile() {
        endGlide(); lastBase = nil
        tile.setWidth(size.width)
        let all = tile.frame.size, height = size == .minimal ? min(all.height, minimalHeight) : all.height
        content.frame = NSRect(origin: .zero, size: all)
        CATransaction.begin(); CATransaction.setDisableActions(true); content.layer?.sublayerTransform = CATransform3DIdentity; CATransaction.commit()
        web.alphaValue = 1
        web.frame = NSRect(x: 0, y: ((all.height - height) / 2).rounded(), width: size.width, height: height)
        if let b = tileMinimize {
            b.isHidden = size == .minimal
            b.setFrameOrigin(NSPoint(x: size == .full ? 16 : 12, y: all.height - 22 - b.frame.height / 2))
        }
        placeGrip()
    }

    /// Moves the page between the split and the window on the desktops.
    private func host(inTile: Bool) {
        guard inTile != tiled else { return }
        let old = place
        tiled = inTile
        old.contentView = NSView()
        place.contentView = content
        content.frame = NSRect(origin: .zero, size: place.frame.size)
        if let b = tileMinimize { if inTile { content.addSubview(b) } else { b.removeFromSuperview() } }
        stretch = 0; pin()
        if !inTile, sizeAtRoom != nil, grab == nil { settled() }   // the size changed in the split, so the desktop's windows follow now
    }

    /// The part of a display without the menu bar and the macOS Dock. After a split, macOS goes on giving this app the area
    /// of the full-screen space for a while, so until that changes the last one from a desktop counts.
    private var deskArea: [String: NSRect] = [:], fullArea: [String: NSRect] = [:], areaNoted = false
    private func freeArea(_ screen: NSScreen) -> NSRect {
        let now = screen.visibleFrame
        guard let id = screen.uuid else { return now }
        if Spaces.fullScreen(on: screen) != nil { fullArea[id] = now; return deskArea[id] ?? now }
        if fullArea[id] == now, let desk = deskArea[id] { return desk }
        // While spaces change, macOS can report an area that includes the Dock. Only the bar may go there.
        if let dock = MacDock.frame, now.contains(NSPoint(x: dock.midX, y: dock.midY)) {
            if !areaNoted { areaNoted = true; log.notice("macOS reported an area with the Dock in it") }
            if let desk = deskArea[id] { return desk }
            var clear = now
            if dock.width >= dock.height { clear.origin.y = dock.maxY; clear.size.height = now.maxY - dock.maxY }
            else if dock.midX > now.midX { clear.size.width = dock.minX - now.minX }
            else { clear.origin.x = dock.maxX; clear.size.width = now.maxX - dock.maxX }
            return clear
        }
        fullArea[id] = nil; deskArea[id] = now; areaNoted = false
        return now
    }

    /// Next to a full-screen app the dock is the right half of a macOS split. On a desktop it is the window at the edge.
    private func fitSpace() {
        guard let screen = window.screen else { return }
        let space = window.isVisible ? Spaces.fullScreen(on: screen) : nil
        if tile.takenOut { declined = fullSpace?.id; host(inTile: false); tile.leave(); log.notice("taken out of the split") }
        if tile.abandoned { host(inTile: false); tile.leave(); log.notice("split over") }
        host(inTile: space != nil && tile.shows(on: screen))
        // macOS shows the dock's window over full-screen apps as well, so it is made invisible there.
        window.alphaValue = space == nil ? 1 : 0; window.ignoresMouseEvents = space != nil
        placeGrip()
        guard let space else {
            fullSpace = nil
            let dockMoved = MacDock.refresh()
            if window.isVisible, let area = lastBase?.area, area != freeArea(chosenScreen ?? screen) || (size == .bar && dockMoved) { pin() }
            return
        }
        if fullSpace?.id != space { fullSpace = (space, CACurrentMediaTime(), 0) }
        guard !tiled, model.state.fullScreen, space != declined, let f = fullSpace, f.tries < 3, model.state.phase == "call", !window.isMiniaturized, NSEvent.pressedMouseButtons == 0,
              CACurrentMediaTime() - f.since > 1, joins.filter({ CACurrentMediaTime() - $0 < 12 }).count < 4, let partner = fullWindow(on: screen) else { return }   // macOS first finishes moving there
        guard tile.ready else { return tile.leave() }   // it can be in one split only, so it joins this one on the next pass
        fullSpace?.tries += 1
        guard tile.join(width: size.width) else { log.notice("split not possible here"); return }
        tile.partner = (partner.window, CACurrentMediaTime())
        joins = joins.filter { CACurrentMediaTime() - $0 < 12 } + [CACurrentMediaTime()]
        log.notice("split with a full-screen app")
        host(inTile: true)
        // Joining makes Offstage the active app. The keyboard goes to the app on the left. It must be that one: activating
        // an app that is full screen elsewhere, such as the one before a swipe, would make macOS go back there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard NSApp.isActive, let self, self.tiled, Spaces.fullScreen(on: screen) == space, let app = NSRunningApplication(processIdentifier: partner.owner) else { return }
            NSApp.yieldActivation(to: app); app.activate()
        }
    }
    /// Turned off inside a split, the dock leaves it and the app gets the whole screen back.
    private func setFullScreen(_ on: Bool) {
        model.setFullScreen(on)
        log.notice("in full-screen apps \(on)")
        if on { declined = nil; fullSpace?.tries = 0 }
        else {
            // The menu that was just used would otherwise still be open on the desktop later.
            if tiled { web.evaluateJavaScript("window.dispatchEvent(new Event('closemenu'))") }
            host(inTile: false); tile.leave()
        }
        fitSpace()
    }
    /// One app over the whole display, so not a split the user made with two apps, and not a slideshow.
    private func fullWindow(on screen: NSScreen) -> (window: CGWindowID, owner: pid_t)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]], let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let found = list.first { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            return abs(r.minX - screen.frame.minX) < 2 && r.width >= screen.frame.width - 2 && r.height > screen.frame.height * 0.8 && r.midY > top - screen.frame.maxY && r.midY < top - screen.frame.minY
        }
        guard let w = found, let id = w[kCGWindowNumber as String] as? CGWindowID, let owner = w[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        return (id, owner)
    }

    /// The page keeps the layout of its size, and its picture is stretched over the window, so nothing reflows during a pull.
    /// During a glide it already is where it will end up, and the window opens or closes over it.
    private func placeContent(_ base: NSSize, wide: CGFloat, tall: CGFloat, at spot: NSPoint) {
        guard let content, let web else { return }
        if web.frame.size != base || web.frame.origin != .zero { web.frame = NSRect(origin: .zero, size: base) }
        web.alphaValue = glide.map { $0.fade ? max(0, min(1, (CACurrentMediaTime() - $0.start - 0.05) / 0.2)) : 1 } ?? 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.layer?.sublayerTransform = stretch == 0 && glide == nil ? CATransform3DIdentity
            : CATransform3DConcat(CATransform3DMakeScale(wide, tall, 1), CATransform3DMakeTranslation(spot.x, spot.y, 0))
        CATransaction.commit()
    }

    private static let glideTime = 0.32
    private var lastBase: (size: NSSize, area: NSRect, kind: DockSize, corner: NSPoint)?
    private var glide: (from: NSRect, start: CFTimeInterval, fade: Bool, bend: CGFloat)?, glideTimer: Timer?

    /// From 1 to 0, quick at first and then slowing down.
    private var glideLeft: CGFloat { glide.map { pow(1 - min(1, (CACurrentMediaTime() - $0.start) / Self.glideTime), 3) } ?? 0 }

    private func startGlide(fade: Bool) {
        glideTimer?.invalidate()
        glide = (window.frame, CACurrentMediaTime(), fade, grips[side]!.handle.bend)
        var last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Drawing the new layout can hold up a frame. The glide then waits, so it never skips ahead.
                let now = CACurrentMediaTime()
                self.glide?.start += max(0, now - last - 1 / 30); last = now
                guard let g = self.glide else { return }
                if CACurrentMediaTime() - g.start < Self.glideTime { return self.pin() }
                self.endGlide(); self.pin()
                if self.grab == nil, self.spring == nil { self.settled() }   // the drag ended before the glide did
            }
        }
        glideTimer = t; RunLoop.main.add(t, forMode: .common)
    }
    private func endGlide() { glideTimer?.invalidate(); glideTimer = nil; glide = nil }

    /// A grip shows while the pointer is near its edge, on either side of it, and during a drag.
    private static let gripReach: CGFloat = 24
    private func gripOn(_ s: EdgeHandle.Side) -> Bool { resizable && (tiled ? s == .left : window.alphaValue > 0 && (s == .top || size != .bar)) }
    private func gripWanted(_ s: EdgeHandle.Side, at p: NSPoint) -> Bool {
        let f = place.frame
        if grab != nil { return s == side }
        guard gripOn(s), place.isVisible else { return false }
        if s == .left { return abs(p.x - f.minX) <= Self.gripReach && p.y >= f.minY && p.y <= f.maxY }
        return p.y <= f.maxY + Self.gripReach && p.y >= f.maxY - 16 && p.x >= f.minX && p.x <= f.maxX   // less inside, where the title is
    }
    /// Called for every move of the pointer, on the dock and outside it.
    private func pointerMoved() { if grips.contains(where: { gripWanted($0.key, at: NSEvent.mouseLocation) != $0.value.revealed || arriving[$0.key] != nil }) { updateGrip() } }
    /// macOS also reports moves over the dock here, because the dock is never the active app.
    private func movedElsewhere() {
        pointerMoved()
        if !place.frame.contains(NSEvent.mouseLocation) { hover?.leave() }
    }
    private var arriving: [EdgeHandle.Side: DispatchWorkItem] = [:]   // the pointer has to stay near the edge for a moment, so passing it shows nothing
    private func updateGrip() { for s in EdgeHandle.Side.allCases { updateGrip(s, grips[s]!) } }
    /// Hiding waits a moment, so a short slip off the edge does not make the grip blink.
    private func updateGrip(_ s: EdgeHandle.Side, _ grip: GripPanel) {
        if gripWanted(s, at: NSEvent.mouseLocation) {
            if grab != nil || grip.revealed { return grip.reveal(true) }
            guard arriving[s] == nil else { return }
            let a = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.arriving[s] = nil
                    if self.gripWanted(s, at: NSEvent.mouseLocation) { grip.reveal(true) }
                }
            }
            arriving[s] = a; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: a)
            return
        }
        arriving[s]?.cancel(); arriving[s] = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.gripWanted(s, at: NSEvent.mouseLocation) else { return }
            grip.reveal(false)
        }
    }

    private func placeGrip() {
        let ceiling = lastBase?.area.maxY ?? place.frame.maxY
        for (s, grip) in grips {
            grip.handle.plain = tiled   // macOS shows its own handle there, which cannot change the size by itself
            grip.handle.bend = s != side ? 0 : glide.map { $0.bend * glideLeft } ?? max(-1, min(1, stretch / 18))
            grip.follow(place, on: gripOn(s), ceiling: ceiling)
            edges[s]?.isHidden = !gripOn(s)
        }
    }

    private func grabbed(_ s: EdgeHandle.Side, at p: CGFloat) {
        guard gripOn(s) else { return }
        spring?.invalidate(); spring = nil; stretch = 0
        side = s
        if glide != nil { endGlide() }
        pin()
        pause?.cancel(); coasting = false
        pointer = p; grab = s == .left ? place.frame.minX - p : p
        updateGrip()
    }

    /// Called while an edge is dragged, with the pointer's place on that axis.
    private func drag(_ s: EdgeHandle.Side, to p: CGFloat) {
        guard resizable, s == side, grab != nil else { return }
        pointer = p
        if s == .left { dragLeft(to: p) } else { dragTop(to: p) }
        pin()
        if coasting { waitForPause() }
    }

    /// The edge gives a little toward the pointer, then jumps when another size is nearer. Past the largest and
    /// smallest it only gives.
    private func dragLeft(to x: CGFloat) {
        let pulled = place.frame.maxX - x - (grab ?? 0), next = DockSize.nearest(pulled)
        if next != size { choose(next); coasting = true }
        stretch = coasting ? 0 : DockSize.give(pulled - next.width)
    }

    /// Down makes it the bar, up brings back the size from before. Here `grab` is where the pull began.
    private func dragTop(to y: CGFloat) {
        let isBar = size == .bar
        if coasting { grab = isBar ? min(grab ?? y, y) : max(grab ?? y, y) }   // turning around counts from the farthest point
        let pull = y - (grab ?? y), far: CGFloat = coasting ? 45 : 90
        if isBar ? pull > far : pull < -far { choose(isBar ? beforeBar : .bar); grab = y; coasting = true }
        stretch = coasting ? 0 : DockSize.give(pull)
    }

    /// A drag that reached a size leaves the dock at rest, however far the pointer goes on. Once the pointer
    /// has paused, pulls count from where it is.
    private func waitForPause() {
        pause?.cancel()
        let p = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.grab != nil else { return }
                if self.glide != nil { return self.waitForPause() }
                self.grab = self.side == .left ? self.place.frame.minX - self.pointer : self.pointer; self.coasting = false
            }
        }
        pause = p; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: p)
    }

    /// Picked in the 3-dot menu: Offstage takes this size now and opens with it from then on.
    private func resize(to next: DockSize) {
        model.setDefaultSize(next.rawValue)
        guard resizable, grab == nil, next != chosenSize else { return }
        spring?.invalidate(); spring = nil; stretch = 0; side = .left
        choose(next); pin()
        if glide == nil { settled() }   // otherwise the end of the glide does this
    }

    private func choose(_ next: DockSize) {
        if next == .bar { MacDock.refresh() }
        if sizeAtRoom == nil { sizeAtRoom = size }
        if next == .bar, chosenSize != .bar { beforeBar = size; UserDefaults.standard.set(size.rawValue, forKey: "beforeBar") }
        peek = nil; chosenSize = next
        if !next.small { openSize = next; UserDefaults.standard.set(next.rawValue, forKey: "openSize") }
        log.notice("size \(next.rawValue, privacy: .public)")
    }

    /// Windows moved aside get their place back first, so a smaller dock also gives them their room back.
    private func dragged() {
        guard grab != nil else { return }
        grab = nil
        guard stretch != 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return settled() }
        let from = stretch, start = CACurrentMediaTime()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = CACurrentMediaTime() - start
                if t > 0.45 { return self.settled() }
                self.stretch = from * exp(-11 * t) * cos(17 * t); self.pin()
            }
        }
        spring = t; RunLoop.main.add(t, forMode: .common)
    }

    private func settled() {
        spring?.invalidate(); spring = nil
        stretch = 0; pin(); updateGrip()
        guard glide == nil else { return }   // the end of the glide comes back here
        guard !tiled, let old = sizeAtRoom else { return }
        sizeAtRoom = nil
        if old != size { model.tools.putBack(); makeRoom() }
    }

    /// The display picked in the menu. It is kept for later calls, and used whenever it is connected.
    private var chosenScreen: NSScreen? {
        guard let id = UserDefaults.standard.string(forKey: "display") else { return nil }
        return NSScreen.screens.first { $0.uuid == id }
    }

    /// Windows moved aside on the old display go back first. Then the dock makes room on the new one.
    private func move(to id: CGDirectDisplayID) {
        guard let screen = NSScreen.screens.first(where: { $0.number == id }) else { return }
        UserDefaults.standard.set(screen.uuid, forKey: "display")
        host(inTile: false); tile.leave(); fullSpace = nil
        model.tools.putBack()
        pin(to: screen); window.show(); fitSpace()
        log.notice("moved to another display")
        model.publish()
    }

    private var minimizing = false   // the window still counts as visible while it shrinks into the macOS Dock
    /// Whenever Offstage is showing, also without a call.
    private func makeRoom() {
        // In a full-screen space nothing is under the dock. The bar is small and floats over the windows, which keep their place.
        if window.alphaValue == 0 || size == .bar { return model.setCovered([]) }
        guard !minimizing, peek == nil, stretch == 0, glide == nil else { return }   // a peek is short, so windows stay put
        // Opened by the helper, it may close again in a few seconds. Until it finds a Meet page, windows keep their place.
        if opened, model.state.phase == "idle" || model.state.phase == "setup" { return }
        model.setCovered(model.tools.makeRoom(for: window))
    }

    /// The display holding the work app's front window, so both halves land on the same screen.
    private func workScreen() -> NSScreen? {
        guard let pid = splitApp?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let w = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let bounds = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bounds),
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let mid = NSPoint(x: r.midX, y: top - r.midY)
        return NSScreen.screens.first { $0.frame.contains(mid) }
    }

    /// Prints what Meet exposes (recognised controls only, no names or titles) and saves a picture of the dock itself.
    private func inspect(shot: String, owner: pid_t) async {
        setvbuf(stdout, nil, _IONBF, 0)
        for app in BrowserClient.running() {
            let c = BrowserClient(app)
            for pass in 1...3 {
                let t = ContinuousClock.now
                let (snap, report) = await withCheckedContinuation { k in c.queue.async { let s = c.snapshot(); k.resume(returning: (s, c.report())) } }
                print(c.name, "pass", pass, "found:", snap.found, "inCall:", snap.reading.inCall, "lobby:", snap.reading.lobby, "mic:", snap.reading.mic, "cam:", snap.reading.camera, "presenting:", snap.reading.presenting, "in", t.duration(to: .now))
                if pass == 3 { print(report); print(await withCheckedContinuation { k in c.queue.async { k.resume(returning: c.tabReport()) } }) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
           let w = content.windows.filter({ $0.owningApplication?.processID == owner && $0.windowLayer >= 0 && $0.isOnScreen && $0.frame.height > 200 && $0.frame.width > 60 }).min(by: { $0.windowLayer < $1.windowLayer }) {
            let c = SCStreamConfiguration(); c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2)
            print("dock window", w.frame, "on screen", w.isOnScreen)
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
            }
        }
        NSApp.terminate(nil)
    }

    /// Checks the hidden feed without a call: switches it between two real windows and captures the
    /// feed window the way a browser does. Prints numbers only, and saves no picture.
    private func feedTest() async {
        setvbuf(stdout, nil, _IONBF, 0)
        print("screen recording:", CGPreflightScreenCaptureAccess(), "| all-app access:", BrowserClient.allowed(nil))
        model.updateBrowsers()
        print("browsers open:", BrowserClient.running().compactMap(\.localizedName).sorted().joined(separator: ", "), "| still blocked:", BrowserClient.blocked().compactMap(\.localizedName))
        if CommandLine.arguments.contains("--access") { return NSApp.terminate(nil) }
        await model.list.refresh(call: ("", []), thumbnails: false)
        print("app order:", model.list.items.map(\.app).joined(separator: ", "))
        print("tiles:", model.list.items.count, "| with app icon:", model.list.items.filter { $0.icon != nil }.count, "| thumbnails while off:", model.list.items.filter { $0.thumb != nil }.count)
        var shown: SourceID?, clock = ContinuousClock.now
        model.feed.onLive = { id in shown = id; print("  live after", clock.duration(to: .now)) }
        model.feed.open()
        var previous: [UInt8]?
        for item in model.list.items {
            guard let w = model.list.windows[item.id] else { continue }
            clock = .now
            do { try await model.feed.show(.window(w)) } catch { print("  source", item.app, "| was on this desktop:", w.isOnScreen, "| not switched:", error is Feed.NotShowing ? "minimized or hidden" : error.localizedDescription, "| kept previous:", model.feed.liveID == shown); continue }
            try? await Task.sleep(for: .milliseconds(150))
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  let me = content.windows.first(where: { $0.windowID == model.feed.windowNumber }) else { print("  the feed is not listed for capture"); continue }
            let c = SCStreamConfiguration(); c.width = 64; c.height = 36
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: me), configuration: c) else { print("  the feed could not be captured"); continue }
            var px = [UInt8](repeating: 0, count: 64 * 36)
            CGContext(data: &px, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
            let lit = px.filter { $0 > 12 }.count
            let changed = previous.map { p in zip(p, px).filter { abs(Int($0) - Int($1)) > 12 }.count }
            print("  source", item.app, "| was on this desktop:", w.isOnScreen, "| matches click:", shown == SourceID(item.id), "| lit pixels:", lit, "/ 2304 | changed from last:", changed.map(String.init) ?? "first")
            previous = px
        }
        NSApp.terminate(nil)
    }

    private var ready = false, showWhenReady = false
    private var opened = CommandLine.arguments.contains("--auto")   // by the helper, not by the user

    private var afterMeeting: Task<Void, Never>?
    private static let quitDelay = 30.0
    /// Minimizes as soon as the meeting is over, and quits a little later. Time in the lobby does not count.
    /// Joining again keeps Offstage open, and so does bringing it back from the macOS Dock.
    private func meetingOver() {
        host(inTile: false); tile.leave()
        grips.values.forEach { $0.orderOut(nil) }; model.tools.putBack()
        window.alphaValue = 1; window.miniaturize(nil)
        log.notice("meeting over, minimized")
        afterMeeting?.cancel()
        afterMeeting = Task { [weak self] in
            var quitAt = CACurrentMediaTime() + Self.quitDelay
            while CACurrentMediaTime() < quitAt {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                if !self.window.isMiniaturized, CACurrentMediaTime() > quitAt - Self.quitDelay + 2 { log.notice("brought back, staying open"); return }
                if self.model.state.phase == "lobby" || self.updates.busy { quitAt = CACurrentMediaTime() + Self.quitDelay }
            }
            log.notice("quitting after the meeting")
            NSApp.terminate(nil)
        }
    }

    /// The helper only knows that a browser uses the microphone. Without a Meet call Offstage closes again.
    private func quitUnlessMeeting() {
        Task {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                if !opened || model.state.phase == "lobby" || model.state.phase == "call" { return }
            }
            log.notice("opened by the helper, no meeting found")
            if opened { NSApp.terminate(nil) }
        }
    }

    private static let helper = SMAppService.agent(plistName: "\(Bundle.main.bundleIdentifier!).helper.plist")   // named by build.sh
    /// Always on, because opening by itself for a call is the point of the app. Only macOS can turn it off, in
    /// System Settings under Login Items, and Offstage respects that.
    private static func keepHelper() {
        guard helper.status != .enabled, helper.status != .requiresApproval else { return }
        do { try helper.register(); log.notice("helper on") } catch { log.error("helper not on: \(error.localizedDescription, privacy: .public)") }
    }
    /// After the app is replaced, macOS can keep failing to start the helper until it is registered again.
    private static func repairHelper() {
        Task {
            try? await Task.sleep(for: .seconds(15))
            guard helper.status == .enabled, !helperRuns() else { return }
            log.notice("helper is not running, registering it again")
            do { try await helper.unregister(); try await Task.sleep(for: .seconds(1)); try helper.register() }
            catch { log.error("helper not on: \(error.localizedDescription, privacy: .public)"); return }
            try? await Task.sleep(for: .seconds(3))
            log.notice("helper running \(helperRuns())")
        }
    }
    /// After an update macOS still runs the old version's helper. This starts the new one.
    private static func renewHelper() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "", last = UserDefaults.standard.string(forKey: "build")
        UserDefaults.standard.set(build, forKey: "build")
        guard let last, last != build, helper.status == .enabled else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = ["kickstart", "-k", "gui/\(getuid())/\(Bundle.main.bundleIdentifier!).helper"]
        do { try p.run(); log.notice("new version, helper restarted") } catch { log.error("helper not restarted: \(error.localizedDescription, privacy: .public)") }
    }
    private static func helperRuns() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", "offstage-helper"]
        p.standardOutput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return true }
        p.waitUntilExit(); return p.terminationStatus == 0
    }
    /// Only the app itself can take its helper and login item out of macOS. The uninstall script runs this first.
    private static func unregister() async {
        for (name, item) in [("helper", helper), ("login item", SMAppService.mainApp)] where item.status != .notRegistered && item.status != .notFound {
            do { try await item.unregister(); print(name, "removed") } catch { print(name, "not removed:", error.localizedDescription) }
        }
        exit(0)
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--uninstall") { Task { await Self.unregister() }; return }
        quitOnSignal(); buildMenu(); buildWindow()
        remember(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.remember(app) }
        }
        model.onChange = { [weak self] in self?.push($0) }
        model.freeArea = { [weak self] screen in
            var r = self?.freeArea(screen) ?? screen.visibleFrame
            if let w = self?.window, w.isVisible, w.size != .bar, w.screen == screen { r.size.width = min(r.maxX, w.frame.minX) - r.minX }
            return r
        }
        model.onJoin = { [weak self] in self?.joined() }
        model.onNeedAccess = { [weak self] id in self?.grant("Privacy_Accessibility", apps: [id]) }
        model.onLeave = { [weak self] in self?.meetingOver(); self?.updates.callEnded(); self?.updates.check() }
        updates.allowed = { [weak self] in !["call", "lobby"].contains(self?.model.state.phase ?? "") }
        Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.fitSpace(); self?.makeRoom(); self?.updateGrip() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.fitSpace() } }
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: tile, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if self?.tile.takenOut == true { self?.fitSpace() } else if self?.tiled == true { self?.pin() } } }
        model.preview.onFrame = { [weak self] in self?.web.evaluateJavaScript("window.meetDockPreview?.(\($0.map { "\"\($0)\"" } ?? "null"))") }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.fullArea = [:]; self?.pin(); self?.window.placeButtons(); self?.model.feed.park(); self?.model.publish() } }
        NotificationCenter.default.addObserver(forName: NSWindow.willMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.minimizing = true; self?.model.tools.putBack() } }
        for n in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.minimizing = false } }
        }
        for n in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.window.placeButtons(); self?.placeGrip() } }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--inspect") { Task { await inspect(shot: CommandLine.arguments[i + 1], owner: pid_t(CommandLine.arguments[i + 2]) ?? 0) }; return }
        if CommandLine.arguments.contains("--feed-test") { Task { await feedTest() }; return }
        model.start()
        Self.keepHelper()
        Self.repairHelper()
        if opened { quitUnlessMeeting() }
        else if !BrowserClient.blocked().isEmpty || !CGPreflightScreenCaptureAccess() { window.makeKeyAndOrderFront(nil); NSApp.activate() }
        if !opened { Task { try? await Task.sleep(for: .seconds(5)); updates.check() } }   // by then a running call has been found
        Self.renewHelper()
        ready = true
        if showWhenReady { window.show(); placeGrip() }
    }

    /// Opening the app twice in a row can get here before the window exists. It then shows as soon as it is built.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        opened = false; declined = nil; afterMeeting?.cancel()
        guard ready else { showWhenReady = true; return false }
        window.show(); placeGrip(); return false
    }
    private var quitting = false, term: DispatchSourceSignal?
    /// Ends the captures before the app goes, for at most 2 seconds.
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateLater }
        if ready { model.feed.close() }
        if Captures.none { return .terminateNow }
        quitting = true
        var replied = false
        let reply = { @MainActor in if !replied { replied = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        Task { await Captures.stopAll(); reply() }
        Task { try? await Task.sleep(for: .seconds(2)); reply() }
        return .terminateLater
    }
    /// `kill` and the install script end the app the same way as Quit.
    private func quitOnSignal() {
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Not straight from the main queue: quitting waits for the captures, and they need that queue to be free.
        s.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        s.resume(); term = s
    }
    func applicationWillTerminate(_ n: Notification) { guard ready else { return }; model.tools.putBack(); model.feed.close(); model.releaseAll() }

    private func buildWindow() {
        window = DockPanel(contentRect: NSRect(x: 0, y: 0, width: DockSize.full.width, height: 860), styleMask: [.titled, .miniaturizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Offstage"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.level = .floating
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .fullScreenDisallowsTiling]   // beside a full-screen app it is a SplitTile
        window.sharingType = model.state.visible ? .readOnly : .none; grips.values.forEach { $0.sharingType = window.sharingType }; tile.sharingType = window.sharingType
        MacDock.refresh()
        pin()
        let c = WKWebViewConfiguration()
        c.setURLSchemeHandler(UIFiles(), forURLScheme: "dock")
        c.userContentController.add(self, name: "dock")
        web = DockWebView(frame: .zero, configuration: c)
        web.navigationDelegate = self
        web.underPageBackgroundColor = .black
        web.setValue(false, forKey: "drawsBackground")
        content = NSView(frame: NSRect(origin: .zero, size: window.frame.size)); content.wantsLayer = true
        web.frame = content.bounds; web.autoresizingMask = []
        content.addSubview(web)
        let all = content.bounds
        for (s, grip) in grips {
            let edge = EdgeHandle(s, frame: s == .left ? NSRect(x: 0, y: 0, width: 6, height: all.height) : NSRect(x: 0, y: all.height - 6, width: all.width, height: 6))
            edge.autoresizingMask = s == .left ? [.height] : [.width, .minYMargin]
            content.addSubview(edge)
            edge.grip = grip.handle; edges[s] = edge
            for h in [edge, grip.handle] {
                h.onGrab = { [weak self] in self?.grabbed(s, at: $0) }
                h.onInside = { [weak self] in self?.updateGrip() }
                h.onDrag = { [weak self] in self?.drag(s, to: $0) }
                h.onDone = { [weak self] in self?.dragged() }
            }
        }
        window.contentView = content
        pin()
        hover = HoverTracker(web)
        hover?.onMove = { [weak self] in self?.pointerMoved() }
        NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in MainActor.assumeIsolated { self?.movedElsewhere() } }
        web.load(URLRequest(url: URL(string: "dock://app/index.html")!))
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy { a.request.url?.scheme == "dock" ? .allow : .cancel }

    private func push(_ s: DockState) {
        if (peek == .pick && (s.share == "live" || s.phase != "call")) || (peek == .alert && !hasAlert) { peek = nil }
        window.sharingType = s.visible ? .readOnly : .none; grips.values.forEach { $0.sharingType = window.sharingType }; tile.sharingType = window.sharingType
        pin()
        var s = s
        s.displays = NSScreen.screens.filter { $0 != window.screen }.map { DisplayOption(id: $0.number, name: $0.localizedName, builtIn: CGDisplayIsBuiltin($0.number) != 0) }
        guard let data = try? JSONEncoder().encode(s), data != last else { return }
        last = data
        web.evaluateJavaScript("window.meetDockReceive?.(\(String(decoding: data, as: UTF8.self)))")
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let body = m.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready": last = Data(); model.publish(); return
        case "grantAccessibility": grant("Privacy_Accessibility"); return
        case "grantScreen": grant("Privacy_ScreenCapture"); return
        case "makeRoom":
            let apps = model.state.covered
            guard !apps.isEmpty else { return }
            grant("Privacy_Accessibility", apps: apps.map(\.id))
            model.note("info", "Turn on \(apps.map(\.name).joined(separator: ", ")) for Offstage in Settings. Offstage then moves it by itself.")
            return
        case "showApp": showInFinder(); return
        case "dismiss": model.dismiss()
        case "peek": peek = Peek(rawValue: body["reason"] as? String ?? ""); pin(); return
        case "display": if let id = (body["id"] as? NSNumber)?.uint32Value { move(to: id) }; return
        case "fullScreen": setFullScreen(body["on"] as? Bool ?? true)
        case "visible": model.setVisible(body["on"] as? Bool ?? true)
        case "thumbnails": model.setThumbnails(body["on"] as? Bool ?? false)
        case "defaultSize": if let s = DockSize(rawValue: body["size"] as? String ?? ""), s != .bar { resize(to: s) }; return
        case "author": NSWorkspace.shared.open(URL(string: "https://www.linkedin.com/in/ajmlkp/")!); return
        case "openMeet": Task { await model.openMeet() }; return
        default: model.act(type, id: (body["id"] as? NSNumber)?.intValue)
        }
    }

    /// macOS shows its own prompt once at most, and stays silent after a refusal. So this always
    /// files the request, then opens the Settings page where it can be turned on.
    private func grant(_ page: String, apps: [String]? = nil) {
        if page == "Privacy_ScreenCapture" { CGRequestScreenCaptureAccess() } else { BrowserClient.requestAccess(to: apps) }
        let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let opened = NSWorkspace.shared.open(link)
            if CommandLine.arguments.contains("--grant-test") { print(page, "settings opened:", opened) }
        }
    }

    /// The dock is never the active app, so macOS would leave Finder behind everything.
    /// Opening Finder the way any app is opened brings it to the front.
    private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSWorkspace.shared.openApplication(at: finder, configuration: c) }
    }

    private func buildMenu() {
        let main = NSMenu(), app = NSMenu(), win = NSMenu(title: "Window")
        let login = app.addItem(withTitle: "Open at Login", action: #selector(toggleLogin(_:)), keyEquivalent: ""); login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if let item = updates.menuItem() { app.addItem(item) }
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Offstage", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Offstage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "")
        for m in [app, win] { let i = NSMenuItem(); i.submenu = m; main.addItem(i) }
        NSApp.mainMenu = main; NSApp.windowsMenu = win
    }

    @objc private func toggleLogin(_ item: NSMenuItem) {
        do { try item.state == .on ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register() } catch { NSSound.beep() }
        item.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}

