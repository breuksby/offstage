@main struct T { static func main() {
    var w = MicWatch(); var bad = 0
    func check(_ name: String, _ got: Bool, _ want: Bool) { if got != want { bad += 1 }; print(got == want ? "ok  " : "FAIL", name) }
    check("in use at the first look", w.started(["b"], at: 0), false)
    check("same call goes on", w.started(["b"], at: 2), false)
    check("mic off", w.started([], at: 4), false)
    check("back after 4 s, same call", w.started(["b"], at: 6), false)
    check("off again", w.started([], at: 20), false)
    check("a new call", w.started(["b"], at: 22), true)
    check("the new call goes on", w.started(["b"], at: 24), false)
    check("another browser joins", w.started(["b", "c"], at: 26), true)
    var e = MicWatch(); check("nothing at first", e.started([], at: 0), false); check("first call after login", e.started(["b"], at: 2), true)
    print(bad == 0 ? "all passed" : "\(bad) failed")
} }
