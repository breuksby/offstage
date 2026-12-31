import AppKit
import Darwin

/// Chromium browsers can be started with a setting that picks one window by title when a page asks to share.
/// It names only the dock's feed. That window can be picked only while the dock is starting a share, so at any
/// other time a page that asks gets the browser's normal share window.
@MainActor
enum InstantShare {
    private static let key = "--auto-select-desktop-capture-source="

    static func isOn(_ pid: pid_t) -> Bool { arguments(pid).contains(key + Feed.title) }

    static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var raw = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &raw, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(raw.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = 4
        while i < size, raw[i] != 0 { i += 1 }   // the path of the program
        while i < size, raw[i] == 0 { i += 1 }
        var out: [String] = []
        while i < size, out.count < count {
            let end = raw[i..<size].firstIndex(of: 0) ?? size
            out.append(String(decoding: raw[i..<end], as: UTF8.self)); i = end + 1
        }
        return Array(out.dropFirst())
    }
}
