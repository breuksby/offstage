@main struct Tests {
    static func main() {
        var failed = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "pass" : "FAIL", name); if !ok { failed += 1 } }
        check("call code", MeetParser.code(from: "https://meet.google.com/abc-defg-hij?authuser=0") == "abc-defg-hij")
        check("landing page is not a call", MeetParser.code(from: "https://meet.google.com/landing") == nil)
        check("lookalike host is refused", MeetParser.code(from: "https://meet.google.com.evil.test/abc-defg-hij") == nil)
        let call = MeetParser.read(["Turn off microphone (⌘ + d)", "Turn on camera (⌘ + e)", "Share screen", "Leave call"])
        check("in call, mic on, camera off", call.inCall && call.mic == .on && call.camera == .off && !call.presenting)
        let lobby = MeetParser.read(["Turn on microphone", "Turn off camera", "Join now"])
        check("lobby is not a call", lobby.lobby && !lobby.inCall && lobby.mic == .off)
        check("left page offers rejoin", MeetParser.read(["Rejoin", "Return to home screen"]).canRejoin)
        check("presenting", MeetParser.read(["Leave call", "Stop presenting"]).presenting)
        check("missing mic stays unknown", MeetParser.read(["Leave call"]).mic == .unknown)
        check("other people's controls are ignored", MeetParser.role(of: "Mute Sam's microphone") == nil && MeetParser.role(of: "Leave call for everyone") == nil && MeetParser.role(of: "Microphone settings") == nil)
        check("alternate mic labels", MeetParser.read(["Leave call", "Turn on your microphone"]).mic == .off)
        check("meeting name from the page title", MeetParser.name(from: "Meet - Weekly sync") == "Weekly sync" && MeetParser.name(from: "Meet \u{2013} Design: Q1 - part 2") == "Design: Q1 - part 2")
        check("code only is not a name", MeetParser.name(from: "Meet - abc-defg-hij") == nil && MeetParser.name(from: "Meet") == nil && MeetParser.name(from: "Google Meet") == nil)
        if failed > 0 { fatalError("\(failed) failed") }
    }
}
