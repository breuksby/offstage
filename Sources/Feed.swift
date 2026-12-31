import AppKit
import ScreenCaptureKit

/// What a tile stands for: a window's number, or minus a display's number. The two kinds of number can be equal.
typealias SourceID = Int

enum Picture {
    case window(SCWindow)
    case display(SCDisplay, without: [SCWindow])
    var id: SourceID {
        switch self { case .window(let w): SourceID(w.windowID); case .display(let d, _): -SourceID(d.displayID) }
    }
}

/// The one window Meet captures. It sits under the wallpaper, so nobody sees it on this Mac,
/// and its picture is swapped when a tile is clicked. Meet never has to change its source.
@MainActor
final class Feed: NSObject, SCStreamDelegate, SCStreamOutput {
    nonisolated static let title = "Offstage Feed"
    private let window: NSWindow
    private let layer = CALayer()
    private var stream: SCStream?
    private(set) var liveID: SourceID?
    var onLive: ((SourceID) -> Void)?
    var onEnded: ((SourceID?) -> Void)?
    var windowNumber: CGWindowID { CGWindowID(window.windowNumber) }

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        window.title = Self.title
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(); view.wantsLayer = true
        layer.backgroundColor = NSColor.black.cgColor
        layer.contentsGravity = .resizeAspect
        layer.actions = ["contents": NSNull()]
        view.layer = layer
        window.contentView = view
    }

    /// Browsers offer only ordinary windows for sharing, never one under the wallpaper. So while a share starts,
    /// the feed is an ordinary window behind all others, with 4 points of one corner on screen.
    func open() {
        window.level = .normal
        park()
        window.orderBack(nil)
    }

    /// Puts the feed at the screen corner where the least of it shows: 4 points. Mission Control draws
    /// this window where it is, so anywhere else it would appear there at full size.
    func park() {
        let screens = NSScreen.screens.map(\.frame), size = window.frame.size
        let corners = screens.flatMap { s in [
            NSPoint(x: s.maxX - 4, y: s.minY - size.height + 4), NSPoint(x: s.minX - size.width + 4, y: s.minY - size.height + 4),
            NSPoint(x: s.maxX - 4, y: s.maxY - 4), NSPoint(x: s.minX - size.width + 4, y: s.maxY - 4)] }
        func visible(_ p: NSPoint) -> CGFloat { screens.reduce(0) { $0 + { $0.isNull ? 0 : $0.width * $0.height }($1.intersection(NSRect(origin: p, size: size))) } }
        if let spot = corners.min(by: { visible($0) < visible($1) }) { window.setFrameOrigin(spot) }
    }

    /// Once the browser is capturing it, the feed goes under the wallpaper. The capture carries on.
    func tuck() {
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        park()
        window.orderFrontRegardless()
    }

    func close() {
        let old = [stream, candidate?.stream].compactMap { $0 }
        candidate?.done?.resume(throwing: CancellationError())
        candidate = nil; stream = nil; liveID = nil
        layer.contents = nil
        window.orderOut(nil)
        Task { for s in old { await Captures.stop(s) } }
    }

    struct NotShowing: Error {}
    private struct Candidate { var stream: SCStream; var id: SourceID; var done: CheckedContinuation<Void, Error>? }
    private var candidate: Candidate?

    /// Switches the picture. The current source stays on air until the new one delivers a frame, so
    /// people in the call never see a gap. Streams work for windows on other desktops; stills do not.
    /// A minimized, hidden or closed window delivers nothing, and is reported as `NotShowing`.
    func show(_ target: Picture) async throws {
        if let old = candidate { candidate = nil; old.done?.resume(throwing: CancellationError()); Task { await Captures.stop(old.stream) } }
        if liveID == target.id, stream != nil { return }
        let (filter, config) = Self.setup(target)
        let next = SCStream(filter: filter, configuration: config, delegate: self)
        try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            candidate = Candidate(stream: next, id: target.id, done: c)
            Task {
                do { try await Captures.start(next) } catch { fail(next, error); return }
                if candidate?.stream !== next, stream !== next { return await Captures.stop(next) }   // another tile was picked while this one was starting
                try? await Task.sleep(for: .milliseconds(1500))
                fail(next, NotShowing())
            }
        }
    }

    /// Matches the live capture to a window that moved or changed size, or to what a display share leaves out.
    func refit(_ target: Picture) async {
        guard liveID == target.id, let stream else { return }
        let (filter, config) = Self.setup(target)
        try? await stream.updateConfiguration(config)
        try? await stream.updateContentFilter(filter)
    }

    private static func setup(_ target: Picture) -> (SCContentFilter, SCStreamConfiguration) {
        let filter: SCContentFilter, size: CGSize, config = SCStreamConfiguration()
        switch target {
        case .window(let w): filter = SCContentFilter(desktopIndependentWindow: w); size = w.frame.size
        case .display(let d, let without): filter = SCContentFilter(display: d, excludingWindows: without); size = d.frame.size
        }
        let scale = min(2560 / max(size.width, 1), 1440 / max(size.height, 1), CGFloat(filter.pointPixelScale))
        config.width = Int(size.width * scale); config.height = Int(size.height * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = true
        config.ignoreShadowsSingleWindow = true
        return (filter, config)
    }

    /// Drops a candidate that never delivered. Does nothing once it is on air.
    private func fail(_ s: SCStream, _ error: Error) {
        guard let c = candidate, c.stream === s else { return }
        candidate = nil
        c.done?.resume(throwing: error)
        Task { await Captures.stop(s) }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first ?? [:]
            if (info[.status] as? Int) == SCFrameStatus.suspended.rawValue, candidate?.stream === stream { return fail(stream, NotShowing()) }
            guard let pixels = buffer.imageBuffer,
                  (info[.status] as? Int) == SCFrameStatus.complete.rawValue,
                  let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return }
            if let c = candidate, c.stream === stream {
                let old = self.stream
                candidate = nil; self.stream = stream; liveID = c.id
                layer.contents = surface
                onLive?(c.id)
                c.done?.resume()
                Task { if let old { await Captures.stop(old) } }
            } else if stream === self.stream { layer.contents = surface }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if self.candidate?.stream === stream { return self.fail(stream, error) }
            guard stream === self.stream else { return }
            let was = self.liveID
            self.stream = nil; self.liveID = nil
            self.layer.contents = nil
            self.onEnded?(was)
        }
    }
}
