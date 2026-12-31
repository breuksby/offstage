import ScreenCaptureKit

/// Every live capture of the app. One that is still running when the app ends stays in macOS's
/// recording menu until the next login, so all of them are stopped first.
@MainActor
enum Captures {
    private static var running: [SCStream] = []
    static var none: Bool { running.isEmpty }

    static func start(_ s: SCStream) async throws {
        running.append(s)
        do { try await s.startCapture() } catch { running.removeAll { $0 === s }; throw error }
    }
    static func stop(_ s: SCStream) async {
        try? await s.stopCapture()
        running.removeAll { $0 === s }
    }
    static func stopAll() async { for s in running { await stop(s) } }
}
