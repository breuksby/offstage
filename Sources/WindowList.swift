import AppKit
import ScreenCaptureKit

@MainActor
final class WindowList {
    struct Item: Encodable, Equatable { var id: CGWindowID; var app: String; var title: String; var thumb: String?; var icon: String? }
    private(set) var items: [Item] = []
    private(set) var windows: [CGWindowID: SCWindow] = [:]
    private(set) var meet: [SCWindow] = []   // the call page and its mini window
    private(set) var displays: [CGDirectDisplayID: SCDisplay] = [:]
    private(set) var displayThumbs: [CGDirectDisplayID: String] = [:]
    private var order: [CGWindowID] = []
    private var busy = false

    func window(_ id: SourceID) -> SCWindow? { id > 0 ? windows[CGWindowID(id)] : nil }
    func exists(_ id: SourceID) -> Bool { id < 0 ? displays[CGDirectDisplayID(-id)] != nil : window(id) != nil }

    /// A display as people see it, without the feed, and without the dock when it should stay hidden.
    func display(_ id: SourceID, feed: CGWindowID, showDock: Bool) async -> Picture? {
        guard id < 0, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let d = content.displays.first(where: { -SourceID($0.displayID) == id }) else { return nil }
        return .display(d, without: content.windows.filter { $0.windowID == feed || (!showDock && $0.owningApplication?.processID == getpid()) })
    }

    /// Includes windows in other Spaces, because the work app and Keynote are often full screen.
    func refresh(call: (browser: String, frames: [CGRect]), thumbnails: Bool) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        displays = Dictionary(content.displays.map { ($0.displayID, $0) }, uniquingKeysWith: { a, _ in a })
        displayThumbs = thumbnails ? displayThumbs.filter { displays[$0.key] != nil } : [:]
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        meet = content.windows.filter { w in
            // Titles are unreliable, so the call is matched by the place its page reported.
            guard w.owningApplication?.bundleIdentifier == call.browser else { return false }
            return call.frames.contains { f in abs(f.minX - w.frame.minX) < 3 && abs(f.minY - w.frame.minY) < 3 && abs(f.width - w.frame.width) < 3 && abs(f.height - w.frame.height) < 3 }
        }
        let callIDs = Set(meet.map(\.windowID))
        let found = content.windows.filter { w in
            guard let app = w.owningApplication, let title = w.title else { return false }
            return w.windowLayer == 0 && !title.isEmpty && w.frame.width >= 240 && w.frame.height >= 160
                && regular.contains(app.processID) && app.processID != getpid() && app.bundleIdentifier != Bundle.main.bundleIdentifier
                && !callIDs.contains(w.windowID) && !BrowserClient.isPicker(title)
        }
        await findLeftovers(found)
        let usable = found.filter { $0.isOnScreen || leftovers[$0.windowID]?.is != true }
        windows = Dictionary(usable.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        order = order.filter { windows[$0] != nil } + usable.map(\.windowID).filter { !order.contains($0) }
        let old = Dictionary(items.map { ($0.id, $0.thumb) }, uniquingKeysWith: { a, _ in a })
        items = order.compactMap { id in windows[id].map { Item(id: id, app: $0.owningApplication?.applicationName ?? "", title: $0.title ?? "", thumb: thumbnails ? old[id] ?? nil : nil, icon: icon($0.owningApplication)) } }
        items.sort { a, b in
            let app = Self.plain(a.app).localizedStandardCompare(Self.plain(b.app))
            if app != .orderedSame { return app == .orderedAscending }
            let title = Self.plain(a.title).localizedStandardCompare(Self.plain(b.title))
            return title == .orderedSame ? a.id < b.id : title == .orderedAscending
        }
        guard thumbnails else { return }   // off means no window is captured for the tiles
        for d in displays.values { if let data = await thumbnail(SCContentFilter(display: d, excludingWindows: []), d.frame.size) { displayThumbs[d.displayID] = data } }
        for i in items.indices.prefix(24) {
            guard let w = windows[items[i].id], let data = await thumbnail(SCContentFilter(desktopIndependentWindow: w), w.frame.size) else { continue }
            if i < items.count { items[i].thumb = data }
        }
    }

    /// Some apps keep windows they never show. Those are not minimized and have no picture, so nobody can share them.
    /// Windows on other desktops do have a picture. Each off-screen window is checked again every 20 seconds.
    private var leftovers: [CGWindowID: (is: Bool, at: Date)] = [:]
    private func findLeftovers(_ found: [SCWindow]) async {
        let ids = Set(found.map(\.windowID))
        leftovers = leftovers.filter { ids.contains($0.key) }
        for w in found {
            if w.isOnScreen { leftovers[w.windowID] = nil; continue }
            if let known = leftovers[w.windowID], Date().timeIntervalSince(known.at) < 20 { continue }
            var leftover = false
            if WindowTools.canReopen(w) == false { leftover = await Probe.hasPicture(w) == false }
            leftovers[w.windowID] = (leftover, Date())
        }
    }

    /// Some names start with an invisible mark or an emoji, which would upset A-Z order.
    private static func plain(_ s: String) -> String {
        let t = String(s.drop { !$0.isLetter && !$0.isNumber })
        return t.isEmpty ? s : t
    }


    private var icons: [String: String] = [:]
    private func icon(_ owner: SCRunningApplication?) -> String? {
        guard let owner else { return nil }
        if let known = icons[owner.bundleIdentifier] { return known }
        guard let image = NSRunningApplication(processIdentifier: owner.processID)?.icon,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        let data = "data:image/png;base64," + png.base64EncodedString()
        icons[owner.bundleIdentifier] = data
        return data
    }

    private func thumbnail(_ filter: SCContentFilter, _ size: CGSize) async -> String? {
        let c = SCStreamConfiguration(), k = min(1, max(320 / size.width, 180 / size.height))   // fills a 16:9 card
        c.width = max(1, Int(size.width * k)); c.height = max(1, Int(size.height * k))
        c.showsCursor = false; c.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}
