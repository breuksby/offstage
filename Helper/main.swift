import AppKit

// Runs from login, with no window or icon, and opens Offstage when a browser starts using the microphone.
// It reads no sound and no pages. Offstage itself then looks for a Meet call, and closes again when there is none.

setvbuf(stdout, nil, _IOLBF, 0)
let appID = Bundle.main.bundleIdentifier!   // Offstage's own
let app = Bundle.main.bundleURL   // the helper is inside Offstage. macOS starts it with a relative path, so its first argument is no use

func browsers(in users: Set<String>) -> Set<String> {
    guard !users.isEmpty else { return [] }
    let known = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://meet.google.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier })
    // Safari's microphone is held by a WebKit process.
    return users.filter { user in user.hasPrefix("com.apple.WebKit") || known.contains { user == $0 || user.hasPrefix($0 + ".") } }
}

func openOffstage() {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty else { return }
    let c = NSWorkspace.OpenConfiguration()
    c.activates = false; c.addsToRecentItems = false; c.arguments = ["--auto"]
    NSWorkspace.shared.openApplication(at: app, configuration: c) { _, error in print(error.map { "not opened: \($0.localizedDescription)" } ?? "opened") }
}

var watch = MicWatch()
if CommandLine.arguments.contains("--list") { print("app:", app.path, "| microphone in use by:", MicUse.users().sorted(), "| browsers:", browsers(in: MicUse.users()).sorted()); exit(0) }
if CommandLine.arguments.contains("--open") { openOffstage() }
let timer = Timer(timeInterval: 2, repeats: true) { _ in
    if watch.started(browsers(in: MicUse.users()), at: ProcessInfo.processInfo.systemUptime) { openOffstage() }
}
timer.tolerance = 0.5
RunLoop.main.add(timer, forMode: .common)
RunLoop.main.run()
