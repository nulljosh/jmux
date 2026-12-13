import Foundation

/// `jmux flow gen "sign up and open settings"`: finds a way through the app by the names on screen, writes it as
/// a flow, and replays it once so the flow it saves is one that passes. No model: a breadth-first search over
/// what can be tapped, restarting the app before each try, three taps deep at most per goal.
enum FlowGen {
    /// "sign up and open settings" → [["sign up", "create account", …], ["settings", "preferences"]]
    static func goals(_ text: String) -> [[String]] {
        let verbs = ["open ", "go to ", "tap ", "press ", "visit ", "see ", "reach ", "find ", "get to ", "the "]
        let same: [[String]] = [["sign up", "create account", "register", "get started", "join"],
                                ["log in", "sign in", "login"], ["settings", "preferences"], ["log out", "sign out"]]
        return text.lowercased().replacingOccurrences(of: " then ", with: ",").replacingOccurrences(of: " and ", with: ",")
            .split(separator: ",").map { p -> [String] in
                var g = p.trimmingCharacters(in: .whitespaces)
                var cut = true
                while cut { cut = false; for v in verbs where g.hasPrefix(v) { g = String(g.dropFirst(v.count)); cut = true } }
                return same.first { $0.contains(g) } ?? [g]
            }.filter { !($0.first ?? "").isEmpty }
    }
    static let tappable: Set<String> = ["Button", "Link", "Cell", "Tab", "MenuItem", "TabBarButton"]
    /// Taps that lose work or leave: never part of a generated flow.
    static let avoid = ["delete", "remove", "sign out", "log out", "erase", "reset", "cancel", "close", "back", "done",
                        "buy", "purchase", "subscribe", "pay", "order", "send", "post", "share", "invite", "call", "report", "block"]
    static func sample(_ label: String) -> String {
        let l = label.lowercased()
        if l.contains("mail") { return "test@example.com" }
        if l.contains("password") || l.contains("passcode") { return "Passw0rd!" }
        if l.contains("phone") { return "6045550100" }
        if l.contains("name") { return "Test User" }
        return "test"
    }
}

extension AppDelegate {
    func flowGen(_ goal: String, out: String, pane: String, reply: @escaping (String) -> Void) {
        let goals = FlowGen.goals(goal)
        guard !goals.isEmpty else { return reply("error: say where to go, like jmux flow gen \"sign up and open settings\"") }
        guard !FileManager.default.fileExists(atPath: out) else { return reply("error: \(out) is already there; pass --out to save somewhere else") }
        var app = ""   // the bundle id, found on the first restart and kept, so a crash can't make it pick another app
        typealias Step = (kind: String, label: String, text: String)   // tap | fill
        var found: [Step] = []
        var tries = 0
        var failed: String?   // a restart that failed: the search stops and says so
        // After a restart, wait up to 10 s for the first screen.
        func settle(_ until: Date, _ then: @escaping ([SimElement]) -> Void) {
            ui { els in
                if !els.isEmpty || Date() > until { return then(els) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settle(until, then) }
            }
        }
        func ui(_ then: @escaping ([SimElement]) -> Void) {
            simCommand(["sim", "ui", "--json", pane]) { r in then((Sim.elements("ok " + r) ?? []).filter { $0.shown && $0.depth > 0 }) }
        }
        func play(_ steps: [Step], _ i: Int, _ then: @escaping (Bool) -> Void) {
            guard i < steps.count else { return then(true) }
            let s = steps[i]
            let req = s.kind == "tap" ? ["sim", "tap", s.label, pane] : ["sim", "fill", s.label, pane, s.text]
            let until = Date().addingTimeInterval(5)
            func go() {   // the screen may still be animating in: retry a missing label for 5 s, as flow run does
                self.simCommand(req) { r in
                    if !r.hasPrefix("error") { return play(steps, i + 1, then) }
                    if r.contains("nothing called"), Date() < until { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { go() } }
                    then(false)
                }
            }
            go()
        }
        // Restart the app and replay a path; then the screen it leads to.
        func reach(_ steps: [Step], _ then: @escaping ([SimElement]?) -> Void) {
            tries += 1
            simCommand(["sim", "relaunch", app, pane]) { r in
                guard r.hasPrefix("ok") else { failed = r; return then(nil) }
                if app.isEmpty { app = String(r.dropFirst(3)) }
                settle(Date().addingTimeInterval(10)) { _ in
                    play(steps, 0) { ok in
                        guard ok else { return then(nil) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ui { then($0) } }
                    }
                }
            }
        }
        // Before a tap that leaves a screen, fill its empty fields with sample values.
        func fills(_ els: [SimElement]) -> [Step] {
            els.filter { ["TextField", "SecureTextField", "SearchField", "TextArea"].contains($0.role) && $0.value.isEmpty && !$0.name.isEmpty }
                .map { ("fill", $0.name, FlowGen.sample($0.name)) }
        }
        func matches(_ e: SimElement, _ g: [String]) -> Bool { let n = e.name.lowercased(); return g.contains { n.contains($0) } }
        // Safe to tap: enabled, and not something that loses work or acts for real, unless the goal says to.
        func safe(_ e: SimElement, _ g: [String]) -> Bool {
            let n = e.name.lowercased()
            return e.enabled && !FlowGen.avoid.contains { w in n.contains(w) && !g.contains { $0.contains(w) } }
        }
        func search(_ gi: Int) {
            guard gi < goals.count else { return finish() }
            let g = goals[gi]
            var queue: [[Step]] = [[]]
            var seen: Set<String> = []
            func next() {
                guard !queue.isEmpty, tries < 60 else {
                    return reply("error: couldn't find \"\(g[0])\" within three taps (tried \(tries) paths). Steps so far:\n" + text(found))
                }
                let path = queue.removeFirst()
                reach(found + path) { els in
                    if let f = failed { return reply("error: stopped: the app wouldn't restart (\(f)). Steps so far:\n" + text(found)) }
                    guard let els else { return next() }
                    let hits = els.filter { FlowGen.tappable.contains($0.role) && matches($0, g) && safe($0, g) }
                    if let hit = hits.first(where: { g.contains($0.name.lowercased()) }) ?? hits.first {
                        found += path + fills(els) + [("tap", hit.name, "")]
                        return search(gi + 1)
                    }
                    // Arrived when the screen is titled with the goal (a whole-name match, after at least one tap).
                    if !path.isEmpty, els.contains(where: { g.contains($0.name.lowercased()) }) { found += path; return search(gi + 1) }
                    guard path.filter({ $0.kind == "tap" }).count < 3 else { return next() }
                    for e in els where FlowGen.tappable.contains(e.role) && !e.name.isEmpty && safe(e, []) {
                        let key = (path.map(\.label) + [e.name]).joined(separator: "\u{1F}")
                        if seen.insert(key).inserted { queue.append(path + fills(els) + [("tap", e.name, "")]) }
                    }
                    next()
                }
            }
            next()
        }
        func text(_ steps: [Step]) -> String {
            steps.map { $0.kind == "tap" ? "sim tap \(Flow.quote($0.label))" : "sim fill \(Flow.quote($0.label)) \(Flow.quote($0.text))" }.joined(separator: "\n")
        }
        func finish() {
            // End on something the last screen shows, so the flow checks it got there.
            reach(found) { els in
                let tapped = Set(found.map(\.label))
                let mark = els?.first { $0.role == "StaticText" && !$0.name.isEmpty && !tapped.contains($0.name) }?.name
                    ?? els?.first { !$0.name.isEmpty && !tapped.contains($0.name) }?.name
                var body = "# \(goal)\n" + text(found)
                if let mark { body += "\nsim wait \(Flow.quote(mark))" }
                body += "\n"
                do {
                    try FileManager.default.createDirectory(atPath: (out as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try body.write(toFile: out, atomically: true, encoding: .utf8)
                } catch { return reply("error: can't write \(out)") }
                self.simCommand(["sim", "relaunch", app, pane]) { _ in
                    settle(Date().addingTimeInterval(10)) { _ in
                        self.flowRun(out, pane: pane) { r in
                            let ok = r.split(separator: "\n").last?.hasPrefix("PASS") == true
                            reply(body + (ok ? "saved \(out), and it passes" : "saved \(out), but replaying it failed:\n" + r))
                        }
                    }
                }
            }
        }
        search(0)
    }
}
