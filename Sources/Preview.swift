import AppKit
import ScreenCaptureKit

/// A small live picture of the call for the top of the dock. It is never sent to Meet.
@MainActor
final class Preview: NSObject, SCStreamOutput, SCStreamDelegate {
    var onFrame: ((String?) -> Void)?
    private var stream: SCStream?, id: CGWindowID?, shown = BrowserClient.View(window: .zero, page: .zero, mini: false)

    /// Follows Meet's mini window while it is open, because the browser stops drawing a covered call page.
    /// Only the Meet page is shown, never the browser's tabs or another page.
    func follow(_ windows: [SCWindow], _ views: [BrowserClient.View]) async {
        let options = windows.compactMap { w in views.first { v in
            abs(v.window.minX - w.frame.minX) < 3 && abs(v.window.minY - w.frame.minY) < 3 && abs(v.window.width - w.frame.width) < 3 && abs(v.window.height - w.frame.height) < 3
        }.map { (w, $0) } }
        let pick = options.min { ($0.0.isOnScreen ? 0 : 1, $0.1.mini ? 0 : 1) < ($1.0.isOnScreen ? 0 : 1, $1.1.mini ? 0 : 1) }
        guard let (window, view) = pick else { return stop() }
        if window.windowID == id, stream != nil { return update(views) }
        let old = stream
        let next = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: Self.configuration(view), delegate: self)
        stream = next; id = window.windowID; shown = view; frames = 0
        do { try next.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main); try await Captures.start(next) } catch { if stream === next { stream = nil; id = nil } }
        if stream !== next { await Captures.stop(next) }   // the page went away while this was starting
        if let old { await Captures.stop(old) }
    }

    /// Runs on every read of the call, so the picture goes as soon as another tab is in front.
    func update(_ views: [BrowserClient.View]) {
        guard stream != nil else { return }
        guard let view = views.first(where: { $0.mini == shown.mini }) else { log.notice("preview hidden, Meet page not visible"); return stop() }
        if view.window.size != shown.window.size { return stop() }   // resized: the next refresh starts it at the new size
        shown = view
    }

    static func configuration(_ v: BrowserClient.View) -> SCStreamConfiguration {
        let c = SCStreamConfiguration(), k = min(640 / v.crop.width, 480 / v.crop.height, 2)
        c.width = Int(v.window.width * k); c.height = Int(v.window.height * k)
        c.minimumFrameInterval = CMTime(value: 1, timescale: 6)
        c.showsCursor = false; c.ignoreShadowsSingleWindow = true
        return c
    }

    /// Cuts the page out here. SCStreamConfiguration.sourceRect is shifted by the window's place on screen, so it is not used.
    static func page(of image: CIImage, _ v: BrowserClient.View) -> CIImage {
        let kx = image.extent.width / v.window.width, ky = image.extent.height / v.window.height, c = v.crop
        let r = CGRect(x: c.minX * kx, y: (v.window.height - c.maxY) * ky, width: c.width * kx, height: c.height * ky).insetBy(dx: 1, dy: 1).integral
        return image.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    func stop() {
        guard let old = stream else { return }
        stream = nil; id = nil; onFrame?(nil)
        Task { await Captures.stop(old) }
    }

    private var frames = 0
    private let context = CIContext()
    nonisolated func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            guard s === stream, let pixels = b.imageBuffer,
                  let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  (info[.status] as? Int) == SCFrameStatus.complete.rawValue,
                  let jpeg = context.jpegRepresentation(of: Self.page(of: CIImage(cvPixelBuffer: pixels), shown), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:]) else { return }
            frames += 1
            if frames == 1 || frames == 20 { log.notice("preview frame \(self.frames), mini window \(self.shown.mini)") }
            onFrame?("data:image/jpeg;base64," + jpeg.base64EncodedString())
        }
    }
    nonisolated func stream(_ s: SCStream, didStopWithError error: Error) {
        Task { @MainActor in if s === self.stream { self.stream = nil; self.id = nil; self.onFrame?(nil) } }
    }
}
