import Foundation

enum Toggle: String, Codable { case on, off, unknown }

/// What Meet's own page says, worked out only from the labels of its buttons.
struct MeetReading: Equatable {
    var inCall = false, lobby = false, canRejoin = false, presenting = false
    var mic = Toggle.unknown, camera = Toggle.unknown
}

enum MeetParser {
    /// The meeting's own name from the page title ("Meet - Weekly sync"). Nil when Meet shows only the code.
    static func name(from title: String) -> String? {
        let t = title.replacingOccurrences(of: "^\\s*(Google )?Meet\\s*[-\u{2013}\u{2014}:|]\\s*", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != title.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.range(of: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) == nil else { return nil }
        return t
    }

    /// Returns the meeting code when the address is a Meet call page.
    static func code(from address: String) -> String? {
        guard let url = URL(string: address), url.scheme == "https", url.host == "meet.google.com" else { return nil }
        let part = url.path.split(separator: "/").first.map(String.init) ?? ""
        return part.range(of: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) == nil ? nil : part
    }

    enum Role: Hashable { case mic, camera, leave, share, stopShare, join, rejoin, justLeave, shareWindow }

    static func role(of label: String) -> (Role, Toggle)? {
        let s = label.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { s.hasPrefix($0) } }
        func matches(_ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        // Anchored, so "Mute Sam's microphone" and "Leave call for everyone" never match.
        if matches(#"^(turn off (the |your )?(microphone|mic)|mute (myself|microphone|mic))\b"#) { return (.mic, .on) }
        if matches(#"^(turn on (the |your )?(microphone|mic)|unmute (myself|microphone|mic))\b"#) { return (.mic, .off) }
        if matches(#"^turn off (the |your )?camera\b"#) { return (.camera, .on) }
        if matches(#"^turn on (the |your )?camera\b"#) { return (.camera, .off) }
        if matches(#"^leave (call|meeting)($|\s*[(,])"#) { return (.leave, .unknown) }
        if has("just leave the call") { return (.justLeave, .unknown) }
        if has("stop presenting", "stop sharing") { return (.stopShare, .unknown) }
        if has("share screen", "present now") { return (.share, .unknown) }
        if s == "a window" || s == "window" { return (.shareWindow, .unknown) }
        if has("rejoin") { return (.rejoin, .unknown) }
        if has("join now", "ask to join", "join anyway", "switch here") { return (.join, .unknown) }
        return nil
    }

    static func read(_ labels: [String]) -> MeetReading {
        var r = MeetReading()
        for label in labels {
            guard let (role, toggle) = role(of: label) else { continue }
            switch role {
            case .mic: r.mic = toggle
            case .camera: r.camera = toggle
            case .leave: r.inCall = true
            case .stopShare: r.presenting = true
            case .join: r.lobby = true
            case .rejoin: r.canRejoin = true
            default: break
            }
        }
        if r.inCall { r.lobby = false; r.canRejoin = false }
        return r
    }
}
