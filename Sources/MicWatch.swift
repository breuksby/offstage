import Foundation

/// Tells when a browser starts using the microphone. One that already did at the first look does not count,
/// and a gap of a few seconds is still the same call. So Offstage stays closed when it is quit during a call.
struct MicWatch {
    private var seen: [String: TimeInterval]?
    mutating func started(_ users: Set<String>, at now: TimeInterval) -> Bool {
        let before = seen
        var next = (before ?? [:]).filter { now - $0.value < 8 }
        let new = before != nil && users.contains { next[$0] == nil }
        for u in users { next[u] = now }
        seen = next
        return new
    }
}
