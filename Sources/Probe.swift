import ScreenCaptureKit

/// Asks macOS whether a window has any picture at all. The picture itself is never read or kept.
@MainActor
final class Probe: NSObject, SCStreamOutput {
    private var done: CheckedContinuation<Bool?, Never>?

    /// True: it can be shown. False: macOS has nothing for it. Nil: no answer.
    static func hasPicture(_ w: SCWindow) async -> Bool? {
        let probe = Probe(), config = SCStreamConfiguration()
        config.width = 16; config.height = 16
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: config, delegate: nil)
        guard (try? stream.addStreamOutput(probe, type: .screen, sampleHandlerQueue: .main)) != nil else { return nil }
        let answer = await withCheckedContinuation { (c: CheckedContinuation<Bool?, Never>) in
            probe.done = c
            Task {
                do { try await Captures.start(stream) } catch { return probe.finish(nil) }
                try? await Task.sleep(for: .milliseconds(800)); probe.finish(nil)
            }
        }
        await Captures.stop(stream)
        return answer
    }
    private func finish(_ v: Bool?) { done?.resume(returning: v); done = nil }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first ?? [:]
            guard let status = (info[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)) else { return }
            if status == .complete { finish(true) } else if status == .suspended { finish(false) }
        }
    }
}
