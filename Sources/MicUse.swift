import CoreAudio
import Foundation

/// Whether an app or its helpers hold the microphone. Meet keeps it for the whole call, also while muted,
/// so this tells a Meet tab that is out of sight from a call that has ended. No sound is read.
enum MicUse {
    static func active(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && users().contains { $0 == bundleID || $0.hasPrefix(bundleID + ".helper") }
    }
    /// The apps and helpers that hold it now, by bundle id.
    static func users() -> Set<String> {
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return Set(ids.compactMap { id in
            var running: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size), input = address(kAudioProcessPropertyIsRunningInput)
            guard AudioObjectGetPropertyData(id, &input, 0, nil, &n, &running) == noErr, running != 0 else { return nil }
            var name: Unmanaged<CFString>?, m = UInt32(MemoryLayout<CFString?>.size), key = address(kAudioProcessPropertyBundleID)
            guard AudioObjectGetPropertyData(id, &key, 0, nil, &m, &name) == noErr, let owner = name?.takeRetainedValue() as String?, !owner.isEmpty else { return nil }
            return owner
        })
    }
    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
