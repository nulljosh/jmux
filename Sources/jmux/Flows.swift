import AppKit

/// Flows: a plain text file of simulator and Mac app steps, one per line, that jmux replays and checks.
/// A step is a `jmux sim` or `jmux mac` command without the `jmux`:
///
///     # Sign in with a pairing link
///     sim tap "Paste Link"
///     sim fill Email "me@example.com"
///     sim wait "Welcome" --timeout 5
///     mac click Invoices Send
///     sleep 1
///
/// `jmux flow run` stops at the first step that fails and takes a screenshot there. Flows come from
/// the Record button in the simulator pane (your taps become steps by name), from `jmux flow save`
/// (the steps an agent just ran in its pane), or from a text editor.
enum Flow {
    /// Shell-like words: spaces split; "…" and '…' group; in double quotes, \" \\ \n and \t escape.
    static func words(_ line: String) -> Result<[String], SimError> {
        var out: [String] = [], cur = "", inWord = false
        var quote: Character? = nil, escaped = false
        for c in line {
            if escaped {
                cur.append(c == "n" ? "\n" : c == "t" ? "\t" : c); escaped = false; continue
            }
            if let q = quote {
                if c == q { quote = nil } else if c == "\\" && q == "\"" { escaped = true } else { cur.append(c) }
                continue
            }
            if c == "\"" || c == "'" { quote = c; inWord = true; continue }
            if c == "\\" { escaped = true; inWord = true; continue }
            if c == " " || c == "\t" {
                if inWord { out.append(cur); cur = ""; inWord = false }
                continue
            }
            cur.append(c); inWord = true
        }
        if quote != nil || escaped { return .failure(SimError("a quote isn't closed")) }
        if inWord { out.append(cur) }
        return .success(out)
    }

    /// A flow ready to run: `include` inlined, `repeat N … end` unrolled, and `${NAME}` filled in from
    /// `set`, `secret` (a Keychain item) and then the environment. Steps keep their written text, so a
    /// secret never shows; `secrets` lists the values to hide in what comes back.
    struct Script {
        struct Step { let line: Int; let text: String; let words: [String] }
        var steps: [Step] = []
        var secrets: [String] = []
    }

    static func expand(_ path: String, env: [String: String], keychain: (String) -> Result<String, SimError>) -> Result<Script, SimError> {
        var script = Script(), vars: [String: String] = [:]
        var pack = Pack.owner(path)   // inside a pack's flow: no Keychain, no environment, no files outside the pack
        func fill(_ w: String) -> Result<String, SimError> {
            var out = "", rest = Substring(w)
            while let r = rest.range(of: "${") {
                out += rest[..<r.lowerBound]
                guard let close = rest[r.upperBound...].firstIndex(of: "}") else { return .failure(SimError("a ${ isn't closed")) }
                let name = String(rest[r.upperBound..<close])
                guard let v = vars[name] ?? (pack == nil ? env[name] : nil) else {
                    return .failure(SimError(pack == nil ? "${\(name)} isn't set (set \(name) <value> in the flow, or export \(name))" : "${\(name)} isn't set: a pack's flow sees only what you give it, include … \(name)=<value>"))
                }
                out += v; rest = rest[rest.index(after: close)...]
            }
            return .success(out + rest)
        }
        /// 67: `include signin` is flows/shared/signin.flow of the repo the flow is in.
        func shared(_ name: String, from: String) -> String? {
            guard !name.contains("/"), !FileManager.default.fileExists(atPath: (from as NSString).appendingPathComponent(name)) else { return nil }
            var dir = from
            for _ in 0..<12 where dir.count > 1 {
                let f = (dir as NSString).appendingPathComponent("flows/shared/\(name.hasSuffix(".flow") ? name : name + ".flow")")
                if FileManager.default.fileExists(atPath: f) { return f }
                if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) { return nil }
                dir = (dir as NSString).deletingLastPathComponent
            }
            return nil
        }
        func read(_ file: String, top: Int?, depth: Int) -> SimError? {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return SimError("can't read \(file)") }
            let base = (file as NSString).deletingLastPathComponent, name = (file as NSString).lastPathComponent
            var open: [(n: Int, from: Int, line: Int)] = []
            for (i, raw) in text.components(separatedBy: .newlines).enumerated() {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") { continue }
                let at = top ?? i + 1
                func fail(_ m: String) -> SimError { SimError(top == nil ? "line \(at): \(m)" : "line \(at): \(name) line \(i + 1): \(m)") }
                let w: [String]
                switch words(t) { case .failure(let e): return fail(e.message); case .success(let x): w = x }
                guard let kw = w.first else { continue }
                switch kw {
                case "set":
                    guard w.count == 3, w[1].range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return fail("set <NAME> <value>") }
                    switch fill(w[2]) { case .failure(let e): return fail(e.message); case .success(let v): vars[w[1]] = v }
                case "secret":
                    if pack != nil { return fail("a pack's flow can't read your Keychain: read it in your own flow and pass it on, NAME=${NAME}") }
                    guard w.count == 3, w[1].range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return fail("secret <NAME> <Keychain item>") }
                    switch keychain(w[2]) {
                    case .failure(let e): return fail(e.message)
                    case .success(let v): vars[w[1]] = v; if !v.isEmpty { script.secrets.append(v) }
                    }
                case "include":
                    guard w.count > 1 else { return fail("include <file.flow, a name in flows/shared, or pack/flow> [NAME=value ...]") }
                    guard depth < 8 else { return fail("includes go more than 8 deep") }
                    let f: String
                    switch fill(w[1]) { case .failure(let e): return fail(e.message); case .success(let v): f = shared(v, from: base) ?? (FileManager.default.fileExists(atPath: (base as NSString).appendingPathComponent(v)) ? nil : Pack.flow(v)) ?? (v.hasPrefix("/") ? v : (base as NSString).appendingPathComponent(v)) }
                    guard FileManager.default.fileExists(atPath: f) else { return fail("no flow at \(w[1])") }
                    // Values given here are for the included flow alone.
                    var before: [(String, String?)] = []
                    for a in w.dropFirst(2) {
                        let kv = a.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                        guard kv.count == 2, kv[0].range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return fail("include \(w[1]): \(a) isn't NAME=value") }
                        switch fill(kv[1]) { case .failure(let e): return fail(e.message); case .success(let v): before.append((kv[0], vars[kv[0]])); vars[kv[0]] = v }
                    }
                    let outside = pack, all = vars
                    if let p = pack, Pack.owner(f) != p { return fail("include \(w[1]): a pack's flow includes its own flows only") }
                    if outside == nil, let p = Pack.owner(f) { pack = p; vars = vars.filter { kv in before.contains { $0.0 == kv.key } } }
                    if let e = read(f, top: at, depth: depth + 1) { return top == nil ? e : fail(e.message) }
                    if outside == nil, pack != nil { pack = nil; vars = all }
                    for (k, v) in before.reversed() { vars[k] = v }
                case "repeat":
                    guard w.count == 2, let n = Int(w[1]), (1...100).contains(n) else { return fail("repeat <1 to 100>, then the steps, then end") }
                    open.append((n, script.steps.count, at))
                case "end":
                    guard let r = open.popLast() else { return fail("end without a repeat") }
                    let block = Array(script.steps[r.from...])
                    for _ in 1..<r.n { script.steps += block }
                    if script.steps.count > 5000 { return fail("more than 5000 steps") }
                default:
                    var out: [String] = []
                    for x in w { switch fill(x) { case .failure(let e): return fail(e.message); case .success(let v): out.append(v) } }
                    script.steps.append(Script.Step(line: at, text: t, words: out))
                }
            }
            if let r = open.last { return SimError("line \(r.line): repeat without an end") }
            return nil
        }
        if let e = read(path, top: nil, depth: 0) { return .failure(e) }
        return .success(script)
    }

    /// The candidate closest to `q`, when it's close enough to be the same thing renamed ("Sign In" and
    /// "Log In", "Continue" and "Continue to Payment"): edit distance, or one inside the other.
    static func closest(_ q: String, _ candidates: [String]) -> String? {
        func lev(_ a: [Character], _ b: [Character]) -> Int {
            var p = Array(0...b.count)
            for i in 1...max(a.count, 1) where !a.isEmpty {
                var c = [i] + Array(repeating: 0, count: b.count)
                for j in stride(from: 1, through: b.count, by: 1) { c[j] = min(p[j] + 1, c[j - 1] + 1, p[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
                p = c
            }
            return a.isEmpty ? b.count : p[b.count]
        }
        let want = q.lowercased().trimmingCharacters(in: .whitespaces)
        guard !want.isEmpty else { return nil }
        var best: String?, score = 0.0
        for c in candidates {
            let l = c.lowercased()
            if l == want || l.count > 60 { continue }
            var s = 1 - Double(lev(Array(want), Array(l))) / Double(max(want.count, l.count))
            if (l.contains(want) || want.contains(l)) && min(l.count, want.count) >= 3 { s = max(s, 0.75) }
            if s > score { best = c; score = s }
        }
        return score > 0.5 ? best : nil
    }

    /// The CLI's environment, as NAME=value lines joined by \u{1F}.
    static func env(_ s: String) -> [String: String] {
        var e: [String: String] = [:]
        for kv in s.split(separator: "\u{1F}") { if let i = kv.firstIndex(of: "=") { e[String(kv[..<i])] = String(kv[kv.index(after: i)...]) } }
        return e
    }

    /// A Keychain item's password, read with `security` (JMUX_SECURITY stands in for it in QA).
    static func keychain(_ item: String) -> Result<String, SimError> {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["JMUX_SECURITY"] ?? "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", item, "-w"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(SimError("can't read the Keychain")) }
        let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            return .failure(SimError("no Keychain item called \(quote(item)) (add it: security add-generic-password -s \(quote(item)) -a $USER -w)"))
        }
        var v = String(decoding: data, as: UTF8.self)
        if v.hasSuffix("\n") { v.removeLast() }
        return .success(v)
    }

    /// A word as a flow writes it: bare when that's safe, else in double quotes.
    static func quote(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./%:,@+-=#")
        if !s.isEmpty, s.unicodeScalars.allSatisfy({ safe.contains($0) }), !s.hasPrefix("#"), !s.hasPrefix("-") { return s }
        var q = "\""
        for c in s {
            switch c {
            case "\"": q += "\\\""
            case "\\": q += "\\\\"
            case "\n": q += "\\n"
            case "\t": q += "\\t"
            default: q.append(c)
            }
        }
        return q + "\""
    }

    /// Tabs and newlines as the CLI sends them (the unit and record separators), and back.
    static func sep(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: "\u{1E}").replacingOccurrences(of: "\n", with: "\u{1F}") }
    static func unsep(_ s: String) -> String { s.replacingOccurrences(of: "\u{1E}", with: "\t").replacingOccurrences(of: "\u{1F}", with: "\n") }

    /// `wait <label> [--timeout N] [--gone]` → (label, "N gone").
    static func waitArgs(_ w: ArraySlice<String>) -> (label: String, opts: String) {
        var label: [String] = [], t = "10", gone = ""
        var i = w.startIndex
        while i < w.endIndex {
            if w[i] == "--timeout", i + 1 < w.endIndex { t = w[i + 1]; i += 2; continue }
            if w[i] == "--gone" { gone = "gone"; i += 1; continue }
            label.append(w[i]); i += 1
        }
        return (label.joined(separator: " "), "\(t) \(gone)")
    }

    /// One step as the request jmux's CLI would send for it. Relative files are relative to the flow.
    static func request(_ line: [String], pane: String, base: String) -> Result<[String], SimError> {
        var w = line[...]
        if w.first == "jmux" { w = w.dropFirst() }
        guard let kind = w.first else { return .failure(SimError("empty step")) }
        func file(_ s: String) -> String { s.isEmpty || s.hasPrefix("/") ? s : (base as NSString).appendingPathComponent(s) }
        switch kind {
        case "sleep":
            guard w.count == 2, let s = Double(w[w.startIndex + 1]), s >= 0, s <= 60 else { return .failure(SimError("sleep <seconds>, up to 60")) }
            return .success(["sleep", String(s)])
        case "perf":   // perf launch < 2s [--runs N] | perf memory < 300MB: same as sim perf, failing the flow over budget
            return request(["sim"] + Array(w), pane: pane, base: base)
        case "mock":   // mock GET /api/user user.json [status]: same as sim mock
            return request(["sim"] + Array(w), pane: pane, base: base)
        case "sim":
            guard w.count >= 2 else { return .failure(SimError("sim <step>")) }
            let sub = w[w.startIndex + 1], rest = w.dropFirst(2)
            switch sub {
            case "tap", "swipe", "type": return .success(["sim", sub, rest.joined(separator: " "), pane])
            case "fill":
                guard rest.count == 2 else { return .failure(SimError("sim fill <label> <text>")) }
                return .success(["sim", "fill", rest.first!, pane, sep(rest.last!)])
            case "wait":
                let a = waitArgs(rest)
                guard !a.label.isEmpty else { return .failure(SimError("sim wait <label> [--timeout N] [--gone]")) }
                return .success(["sim", "wait", a.label, pane, a.opts])
            case "shot": return .success(["sim", "shot", file(rest.first ?? ""), pane])
            case "match":
                guard let f = rest.first(where: { !$0.hasPrefix("--") }) else { return .failure(SimError("sim match <file.png> [--tolerance 1%] [--all]")) }
                return .success(["sim", "match", file(f), pane, rest.filter { $0 != f && $0 != "--update" }.joined(separator: " ")])
            case "expect":
                switch (rest.first, rest.count) {
                case ("text", 2): return .success(["sim", "expect", "text", pane, rest[rest.startIndex + 1], ""])
                case ("value", 3), ("count", 3): return .success(["sim", "expect", rest.first!, pane, rest[rest.startIndex + 1], rest[rest.startIndex + 2]])
                default: return .failure(SimError("sim expect text <text> | value <label> <value> | count <label> <n>"))
                }
            case "audit": return .success(["sim", "audit", "", pane])
            case "perf":
                var r = Array(rest).filter { $0 != "<" }, runs = "", app = ""
                if let i = r.firstIndex(of: "--runs"), i + 1 < r.count { runs = r[i + 1]; r.removeSubrange(i...(i + 1)) }
                if let i = r.firstIndex(of: "--app"), i + 1 < r.count { app = r[i + 1]; r.removeSubrange(i...(i + 1)) }
                guard r.count == 2, r[0] == "launch" || r[0] == "memory" else { return .failure(SimError("perf launch < 2s | perf memory < 300MB [--runs N] [--app <bundle id>]")) }
                if r[0] == "launch" && runs.isEmpty { runs = "1" }
                return .success(["sim", "perf", r[0], pane, [r[1], runs, app].joined(separator: "\u{1F}")])
            case "mock":
                guard rest.count == 3 || rest.count == 4 else { return .failure(SimError("mock <METHOD> </path> <file.json | '{...}'> [status]")) }
                let r = Array(rest), body = r[2].hasPrefix("{") || r[2].hasPrefix("[") ? r[2] : file(r[2])
                return .success(["sim", "mock", ([r[0], r[1], body] + (r.count == 4 ? [r[3]] : [])).joined(separator: "\u{1F}"), pane])
            case "key", "button", "url", "appearance", "statusbar", "ui", "size":
                return .success(["sim", sub, rest.first ?? "", pane])
            default: return .failure(SimError("sim \(sub) isn't a flow step (steps: tap, swipe, type, fill, key, button, wait, expect, audit, mock, perf, match, shot, url, appearance, statusbar, ui)"))
            }
        case "mac":
            guard w.count >= 3 else { return .failure(SimError("mac <step> <app> …")) }
            let sub = w[w.startIndex + 1], app = w[w.startIndex + 2], rest = w.dropFirst(3)
            switch sub {
            case "click", "key", "menu": return .success(["mac", sub, app, pane, rest.joined(separator: " ")])
            case "type": return .success(["mac", "type", app, pane, sep(rest.joined(separator: " "))])
            case "fill":
                guard rest.count == 2 else { return .failure(SimError("mac fill <app> <label> <text>")) }
                return .success(["mac", "fill", app, pane, rest.first!, sep(rest.last!)])
            case "wait":
                let a = waitArgs(rest)
                guard !a.label.isEmpty else { return .failure(SimError("mac wait <app> <label> [--timeout N] [--gone]")) }
                return .success(["mac", "wait", app, pane, a.label, a.opts])
            case "shot": return .success(["mac", "shot", app, pane, file(rest.first ?? "")])
            case "match":
                guard let f = rest.first(where: { !$0.hasPrefix("--") }) else { return .failure(SimError("mac match <app> <file.png> [--tolerance 1%]")) }
                return .success(["mac", "match", app, pane, file(f), rest.filter { $0 != f && $0 != "--update" }.joined(separator: " ")])
            case "ui": return .success(["mac", "ui", app, pane, ""])
            default: return .failure(SimError("mac \(sub) isn't a flow step (steps: click, fill, type, key, menu, wait, match, shot, ui)"))
            }
        case "browser":
            guard w.count >= 2 else { return .failure(SimError("browser <step>")) }
            let sub = w[w.startIndex + 1]
            var rest = Array(w.dropFirst(2)), to = ""
            if let i = rest.firstIndex(of: "--timeout"), i + 1 < rest.count { to = rest[i + 1]; rest.removeSubrange(i...(i + 1)) }
            func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
            switch sub {
            case "open", "click", "press", "eval":
                let what = ["open": "url", "click": "target", "press": "key", "eval": "js"][sub]!
                guard rest.count == 1 else { return .failure(SimError("browser \(sub) <\(what)>")) }
                var a = rest[0]
                // A page next to the flow opens from there.
                if sub == "open", !a.contains("://"), FileManager.default.fileExists(atPath: file(a)) { a = file(a) }
                return .success(["browser", sub, pane, to, b64(a)])
            case "fill":
                guard rest.count == 2 else { return .failure(SimError("browser fill <target> <value>")) }
                return .success(["browser", "fill", pane, to, b64(rest[0]), b64(rest[1])])
            case "wait":
                guard rest.count == 2, rest[0] == "text" || rest[0] == "selector" else { return .failure(SimError("browser wait text|selector <what> [--timeout N]")) }
                return .success(["browser", "wait", pane, to, b64(rest[0]), b64(rest[1])])
            case "back", "forward", "reload":
                return .success(["browser", sub, pane, to])
            case "expect":
                switch (rest.first, rest.count) {
                case ("text", 2): return .success(["browser", "expect", pane, to, b64("text"), b64(rest[1])])
                case ("value", 3), ("count", 3): return .success(["browser", "expect", pane, to, b64(rest[0]), b64(rest[1]), b64(rest[2])])
                default: return .failure(SimError("browser expect text <text> | value <field> <value> | count <selector> <n>"))
                }
            case "screenshot", "shot":
                return .success(["browser", "screenshot", pane, to, b64(file(rest.first ?? ""))])
            default: return .failure(SimError("browser \(sub) isn't a flow step (steps: open, click, fill, press, wait, expect, eval, back, forward, reload, screenshot)"))
            }
        default:
            return .failure(SimError("steps start with sim, mac, browser, mock, perf or sleep"))
        }
    }

    /// A request from the CLI as a flow step, when it's one worth replaying (it acts, or it waits).
    static func line(_ f: [String]) -> String? {
        func at(_ i: Int) -> String { f.count > i ? f[i] : "" }
        func dec(_ i: Int) -> String { Data(base64Encoded: at(i)).map { String(decoding: $0, as: UTF8.self) } ?? at(i) }
        func wait(_ label: String, _ opts: String) -> String {
            let o = opts.split(separator: " ")
            var l = "wait \(quote(label))"
            if let t = o.first, t != "10" { l += " --timeout \(t)" }
            if o.contains("gone") { l += " --gone" }
            return l
        }
        switch (at(0), at(1)) {
        case ("sim", "tap"): return Sim.isPoint(at(2)) || at(2).isEmpty ? "sim tap \(at(2))" : "sim tap \(quote(at(2)))"
        case ("sim", "swipe"): return "sim swipe \(at(2))"
        case ("sim", "type"): return "sim type \(quote(unsep(at(2))))"
        case ("sim", "fill"): return "sim fill \(quote(at(2))) \(quote(unsep(at(4))))"
        case ("sim", "wait"): return "sim " + wait(at(2), at(4))
        case ("sim", "key"), ("sim", "button"): return "sim \(at(1)) \(at(2))"
        case ("sim", "match"): return (["sim match", quote(at(2))] + at(4).split(separator: " ").map(String.init).filter { $0 != "--update" }).joined(separator: " ")
        case ("mac", "match"): return (["mac match", quote(at(2)), quote(at(4))] + at(5).split(separator: " ").map(String.init).filter { $0 != "--update" }).joined(separator: " ")
        case ("sim", "audit"): return "sim audit"
        case ("sim", "url"): return "sim url \(quote(at(2)))"
        case ("sim", "appearance") where !at(2).isEmpty: return "sim appearance \(at(2))"
        case ("mac", "click"), ("mac", "menu"): return "mac \(at(1)) \(quote(at(2))) \(quote(at(4)))"
        case ("mac", "key"): return "mac key \(quote(at(2))) \(at(4))"
        case ("mac", "type"): return "mac type \(quote(at(2))) \(quote(unsep(at(4))))"
        case ("mac", "fill"): return "mac fill \(quote(at(2))) \(quote(at(4))) \(quote(unsep(at(5))))"
        case ("mac", "wait"): return "mac wait \(quote(at(2))) " + String(wait(at(4), at(5)).dropFirst(5))
        case ("browser", "open"), ("browser", "click"), ("browser", "press"): return "browser \(at(1)) \(quote(dec(4)))"
        case ("browser", "fill"): return "browser fill \(quote(dec(4))) \(quote(dec(5)))"
        case ("browser", "wait"): return "browser wait \(dec(4)) \(quote(dec(5)))" + (at(3).isEmpty ? "" : " --timeout \(at(3))")
        case ("browser", "back"), ("browser", "forward"), ("browser", "reload"): return "browser \(at(1))"
        case ("browser", "expect"): return (["browser expect", dec(4), quote(dec(5))] + (dec(4) == "text" ? [] : [quote(dec(6))])).joined(separator: " ")
        case ("sim", "expect"): return (["sim expect", at(2), quote(at(4))] + (at(2) == "text" ? [] : [quote(at(5))])).joined(separator: " ")
        default: return nil
        }
    }

    /// The step a click on the simulator's screen means: the named element under it, if a tap by that
    /// name finds the same element; else the point.
    static func tap(at p: CGPoint, in els: [SimElement]) -> String {
        let under = els.filter { $0.depth > 0 && $0.shown && !$0.name.isEmpty && $0.frame.contains(p) }
        let pick = under.filter { Sim.actionable.contains($0.role) }.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            ?? under.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let el = pick, let found = Sim.find(el.name, in: els), found.index == el.index { return "sim tap \(quote(el.name))" }
        return "sim tap \(Int(p.x.rounded())) \(Int(p.y.rounded()))"
    }

    static func header(_ what: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
        return "# \(what), \(f.string(from: Date())). Run it with: jmux flow run <this file>\n"
    }
}

/// Recording the simulator pane: what you do there, as flow steps.
final class FlowRecording {
    var lines: [String] = []
    var text = ""
    /// A touch in progress: where it went down, the screen's elements then, and where it came up.
    var down: CGPoint?
    var els: [SimElement]?
    var size = CGSize(width: 1, height: 1)
    var up: CGPoint?
    var pending: Bool { down != nil }

    func flushText() {
        if !text.isEmpty { lines.append("sim type \(Flow.quote(text))"); text = "" }
    }

    /// A finished touch becomes a tap (by name when it can) or a swipe, once the elements are in.
    func finish() {
        guard let d = down, let u = up, let els else { return }
        flushText()
        let p1 = CGPoint(x: d.x * size.width, y: d.y * size.height), p2 = CGPoint(x: u.x * size.width, y: u.y * size.height)
        if hypot(u.x - d.x, u.y - d.y) < 0.02 {
            lines.append(Flow.tap(at: p1, in: els))
        } else {
            lines.append("sim swipe \([p1.x, p1.y, p2.x, p2.y].map { String(Int($0.rounded())) }.joined(separator: " "))")
        }
        down = nil; up = nil; self.els = nil
    }
}

extension AppState {
    /// Note a CLI request that worked, so `jmux flow save` can write the pane's steps.
    func flowNote(_ f: [String], reply: String) {
        guard !reply.hasPrefix("error"), let l = Flow.line(f) else { return }
        // Browser requests carry the workspace third and the asking pane last.
        let pane = f.first == "browser" ? (f.count > 6 ? f[f[1] == "expect" ? min(7, f.count - 1) : 6] : "") : (f.count > 3 ? f[3] : "")
        flowSteps[pane, default: []].append(l)
        if flowSteps[pane]!.count > 500 { flowSteps[pane]!.removeFirst() }
    }

    /// Where a recording from this device's pane is saved: its workspace's folder, under flows/.
    func flowFolder(_ udid: String) -> String {
        let p = simPanes.first { $0.udid == udid }?.pane
        let cwd = p?.workspace?.panes.first { !$0.isSim && $0.url == nil }?.cwd ?? p?.cwd ?? Home.path
        return (cwd as NSString).appendingPathComponent("flows")
    }

    func flowRecord(_ udid: String) {
        flowRecs[udid] = FlowRecording()
        simPage(udid, "recording(true)")
    }

    /// Stop recording and write the flow (to `file`, or the workspace's flows folder). done: the path, or why not.
    func flowStop(_ udid: String, to file: String?, tries: Int = 0, done: @escaping (Result<String, SimError>) -> Void) {
        guard let r = flowRecs[udid] else { return done(.failure(SimError("not recording (jmux flow record)"))) }
        // A touch still waiting for the screen's elements: give it a moment.
        if r.pending, tries < 15 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.flowStop(udid, to: file, tries: tries + 1, done: done) }
            return
        }
        flowRecs[udid] = nil
        simPage(udid, "recording(false)")
        r.flushText()
        guard !r.lines.isEmpty else { return done(.failure(SimError("nothing recorded"))) }
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
        let path = file.flatMap { $0.isEmpty ? nil : $0 } ?? (flowFolder(udid) as NSString).appendingPathComponent("recording-\(df.string(from: Date())).flow")
        let name = simInfo[udid]?.name ?? "the simulator"
        done(Flow.write(Flow.header("Recorded on \(name)") + r.lines.joined(separator: "\n") + "\n", to: path).map { _ in path })
    }

    /// Run JS in every pane showing this device.
    func simPage(_ udid: String, _ js: String) {
        for p in simPanes where p.udid == udid { p.pane.view.browser?.evaluateJavaScript(js) }
    }

    /// Input from the pane, while recording.
    func flowSaw(_ udid: String, _ action: String, _ body: [String: Any]) {
        guard let r = flowRecs[udid] else { return }
        switch action {
        case "touch":
            guard let phase = body["phase"] as? String, let x = body["x"] as? Double, let y = body["y"] as? Double else { return }
            if phase == "down" {
                r.down = CGPoint(x: x, y: y); r.up = nil; r.els = nil
                // The helper is serial: this reads the screen after the touch goes down and before it lifts.
                simUI(udid) { res in
                    guard r.down != nil else { return }
                    if case .success(let ui) = res { r.els = ui.els; r.size = ui.size } else { r.els = [] }
                    r.finish()
                }
            } else if phase == "up", r.down != nil {
                r.up = CGPoint(x: x, y: y)
                r.finish()
            }
        case "text":
            if let t = body["text"] as? String { r.text += t }
        case "key":
            if let k = body["key"] as? String { r.flushText(); r.lines.append("sim key \(k)") }
        case "home":
            r.flushText(); r.lines.append("sim button home")
        default: break
        }
    }
}

extension Flow {
    /// Write a flow, making its folder; never over an existing file.
    static func write(_ text: String, to path: String) -> Result<Void, SimError> {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return .failure(SimError("\(path) already exists")) }
        do {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            return .success(())
        } catch { return .failure(SimError("can't write \(path)")) }
    }
}

extension AppDelegate {
    /// `jmux flow …`: run <file> | save [file] | steps | record | stop [file]. Fields: flow, sub, file, pane.
    func flowCommand(_ f: [String], reply: @escaping (String) -> Void) {
        let sub = f.count > 1 ? f[1] : "steps"
        let file = f.count > 2 ? f[2] : ""
        let pane = f.count > 3 ? f[3] : ""
        let st = state
        // record and stop act on this workspace's simulator, else the booted one.
        func device(_ then: @escaping (String) -> Void) {
            simCommand(["sim", "device", "", pane]) { r in
                guard !r.hasPrefix("error"), let u = r.split(separator: "\t").first.map(String.init) else { return reply(r) }
                then(u)
            }
        }
        switch sub {
        case "gen": // gen <goal> <out file> <pane>: explore the app by name and save a flow that gets there
            flowGen(file, out: pane, pane: f.count > 4 ? f[4] : "", reply: reply)
        case "fix": // fix <file> <pane> <env>: run it; where a step missed a renamed label, rewrite the line and run again
            flowFix(file, pane: pane, env: Flow.env(f.count > 4 ? f[4] : ""), changes: [], reply: reply)
        case "run": // run <file> <pane> <env: NAME=value lines, \u{1F}-separated>
            flowRun(file, pane: pane, env: Flow.env(f.count > 4 ? f[4] : ""), reply: reply)
        case "steps":
            let s = st.flowSteps[pane] ?? []
            reply(s.isEmpty ? "no steps yet: sim, mac and browser commands that work in this pane are kept here" : s.joined(separator: "\n"))
        case "save":
            let s = st.flowSteps[pane] ?? []
            guard !s.isEmpty else { return reply("error: nothing to save yet: this pane hasn't run a jmux sim or mac step that worked") }
            guard !file.isEmpty else { return reply("error: flow save <file>") }
            switch Flow.write(Flow.header("Saved from an agent's steps") + s.joined(separator: "\n") + "\n", to: file) {
            case .failure(let e): reply("error: " + e.message)
            case .success:
                st.flowSteps[pane] = []
                reply("saved \(s.count) step\(s.count == 1 ? "" : "s") to \(file)")
            }
        case "record":
            device { u in
                st.flowRecord(u)
                reply("recording \(st.simInfo[u]?.name ?? "the simulator"): use it in its pane, then jmux flow stop")
            }
        case "stop":
            device { u in
                st.flowStop(u, to: file) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let path): reply("saved \(path)")
                    }
                }
            }
        case "test": // test <files, \u{1F}-separated> <pane> <junit> <out> <base> <gh> <env> <shots dir> <label> <retries> <facts for the history>
            let paths = file.split(separator: "\u{1F}").map(String.init)
            guard !paths.isEmpty else { return reply("error: no flows to run") }
            flowTest(paths, pane: pane, junit: f.count > 4 ? f[4] : "", out: f.count > 5 ? f[5] : "",
                     base: f.count > 6 ? f[6] : "", github: f.count > 7 && f[7] == "1", env: Flow.env(f.count > 8 ? f[8] : ""),
                     shots: f.count > 9 ? f[9] : "", label: f.count > 10 ? f[10] : "", retries: f.count > 11 ? Int(f[11]) ?? 0 : 0,
                     record: AppState.runRecord(f.count > 12 ? f[12] : ""), reply: reply)
        default:
            reply("error: flow run <file> | fix <file> | save <file> | steps | record | stop [file] | test <files>")
        }
    }

    /// Run several flows one after another (jmux test): a line per flow, the failing step under a failure,
    /// a JUnit report for CI, and GitHub annotations on the failing line when asked.
    func flowTest(_ paths: [String], pane: String, junit: String, out: String, base: String, github: Bool,
                  env: [String: String] = [:], shots: String = "", label: String = "", retries: Int = 0, record kept: RunRecord? = nil, reply: @escaping (String) -> Void) {
        struct Case { var name: String; var time: Double; var failure: String?; var why = ""; var line = 0 }
        var cases: [Case] = [], lines: [String] = [], tried: [RunRecord.Flow] = []
        let start = Date()
        func rel(_ p: String) -> String {
            guard !base.isEmpty else { return (p as NSString).lastPathComponent }
            let b = base.hasSuffix("/") ? base : base + "/"
            return p.hasPrefix(b) ? String(p.dropFirst(b.count)) : p
        }
        func finish() {
            let failed = cases.filter { $0.failure != nil }.count
            let t = Date().timeIntervalSince(start)
            if !junit.isEmpty {
                func x(_ s: String) -> String {
                    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
                }
                var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                xml += String(format: "<testsuites name=\"jmux\" tests=\"%d\" failures=\"%d\" time=\"%.2f\">\n", cases.count, failed, t)
                xml += String(format: "  <testsuite name=\"%@\" tests=\"%d\" failures=\"%d\" time=\"%.2f\">\n", x(label.isEmpty ? "jmux flows" : "jmux flows · " + label), cases.count, failed, t)
                for c in cases {
                    let head = String(format: "    <testcase classname=\"jmux.flows\" name=\"%@\" file=\"%@\" time=\"%.2f\"", x(label.isEmpty ? c.name : c.name + " · " + label), x(c.name), c.time)
                    if let f = c.failure {
                        xml += head + ">\n      <failure message=\"\(x(c.why))\">\(x(f))</failure>\n    </testcase>\n"
                    } else { xml += head + "/>\n" }
                }
                xml += "  </testsuite>\n</testsuites>\n"
                try? FileManager.default.createDirectory(atPath: (junit as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                if (try? xml.write(toFile: junit, atomically: true, encoding: .utf8)) == nil { lines.append("(couldn't write \(junit))") }
            }
            let n = cases.count, flows = n == 1 ? "flow" : "flows"
            lines.append(String(format: failed == 0 ? "PASS %d/%d \(flows) in %.1fs" : "FAIL %d/%d \(flows) passed in %.1fs", n - failed, n, t))
            if var k = kept {
                k.when = start; k.seconds = t; k.label = label; k.flows = tried
                if let r = state.runs.add(k) { state.emit("run-done", detail: "\(r.passed)/\(r.flows.count) here, run \(r.n)") }
            }
            reply(lines.joined(separator: "\n"))
        }
        /// In the history a flow goes by its place in the repo, whatever folder the run was started from.
        func inRepo(_ path: String) -> String {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path, top = URL(fileURLWithPath: kept?.repo ?? "/").resolvingSymlinksInPath().path + "/"
            return real.hasPrefix(top) ? String(real.dropFirst(top.count)) : rel(path)
        }
        func next(_ i: Int) {
            guard i < paths.count else { return finish() }
            record(i) { video in run(i, video) }
        }
        // --video: only flows that use the simulator have a screen to record.
        let filming = env["JMUX_VIDEO"] ?? ""
        func record(_ i: Int, then: @escaping (FlowVideo?) -> Void) {
            let text = (try? String(contentsOfFile: paths[i], encoding: .utf8)) ?? ""
            guard !filming.isEmpty, !out.isEmpty, text.range(of: #"(?m)^\s*(jmux\s+)?(sim|include)\s"#, options: .regularExpression) != nil else { return then(nil) }
            simCommand(["sim", "device", "", pane]) { r in
                guard !r.hasPrefix("error"), let u = r.split(separator: "\t").first.map(String.init) else { return then(nil) }
                let slug = label.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: "-")
                let dir = ((out as NSString).appendingPathComponent("videos") as NSString).appendingPathComponent(slug)
                let file = String(format: "%02d-", i + 1) + ((paths[i] as NSString).lastPathComponent as NSString).deletingPathExtension + ".mp4"
                var video: FlowVideo?
                video = FlowVideo(device: u, to: (dir as NSString).appendingPathComponent(file)) { then(video) }
                if video == nil { then(nil) }
            }
        }
        func run(_ i: Int, _ video: FlowVideo?, go: Int = 1, before: String? = nil) {
            let t0 = Date(), name = rel(paths[i])
            flowRun(paths[i], pane: pane, env: env) { [weak self] r in
                guard self != nil else { return }
                let onward = {
                    guard let video else { return next(i + 1) }
                    video.stop(keep: filming != "failed" || cases.last?.failure != nil || go > 1) {
                        if let v = $0 { lines.append("    video: " + v); tried[tried.count - 1].video = v }
                        next(i + 1)
                    }
                }
                var r = r
                let rows = r.components(separatedBy: "\n")
                let last = rows.last ?? ""
                let dt = Date().timeIntervalSince(t0)
                if last.hasPrefix("PASS") {
                    let steps = last.split(separator: " ").dropFirst().first.map { String($0.split(separator: "/").last ?? "") } ?? ""
                    lines.append(String(format: "PASS %@ (%@ step%@, %.1fs%@)", name, steps, steps == "1" ? "" : "s", dt, go > 1 ? ", try \(go)" : ""))
                    cases.append(Case(name: name, time: dt, failure: nil))
                    tried.append(RunRecord.Flow(name: inRepo(paths[i]), ok: true, seconds: dt, tries: go, why: before))
                } else {
                    var picture: String?
                    if let m = r.range(of: " · screenshot: ") { picture = String(r[m.upperBound...]).components(separatedBy: "\n")[0] }
                    // Keep the screenshot where the caller wants it (a hidden jmux's folder goes away).
                    if !out.isEmpty, let m = r.range(of: " · screenshot: ") {
                        let shot = String(r[m.upperBound...]).components(separatedBy: "\n")[0]
                        let dest = (out as NSString).appendingPathComponent((shot as NSString).lastPathComponent)
                        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
                        try? FileManager.default.removeItem(atPath: dest)
                        if (try? FileManager.default.moveItem(atPath: shot, toPath: dest)) != nil { r = r.replacingOccurrences(of: shot, with: dest); picture = dest }
                    }
                    let detail = r.components(separatedBy: "\n").filter { !$0.hasPrefix("✓") }
                    var c = Case(name: name, time: dt, failure: r)
                    if let x = detail.firstIndex(where: { $0.hasPrefix("✗") }), x + 1 < detail.count {
                        c.why = detail[x + 1].trimmingCharacters(in: .whitespaces)
                    } else { c.why = (detail.first ?? "").replacingOccurrences(of: "error: ", with: "") }
                    if let lr = r.range(of: #"\(line (\d+)\)"#, options: .regularExpression) {
                        c.line = Int(r[lr].filter(\.isNumber)) ?? 0
                    } else if let lr = r.range(of: #"^error: line (\d+):"#, options: .regularExpression) {
                        c.line = Int(r[lr].filter(\.isNumber)) ?? 0
                    }
                    if go <= retries { return run(i, video, go: go + 1, before: before ?? c.why) }
                    tried.append(RunRecord.Flow(name: inRepo(paths[i]), ok: false, seconds: dt, tries: go, why: c.why, line: c.line > 0 ? c.line : nil, shot: picture))
                    lines.append("FAIL \(name)\(go > 1 ? " (\(go) tries)" : "")")
                    lines += detail.map { "    " + $0.trimmingCharacters(in: .whitespaces) }
                    if github {
                        let msg = c.why.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "\n", with: "%0A")
                        lines.append("::error file=\(name)\(c.line > 0 ? ",line=\(c.line)" : ""),title=jmux flow failed::\(msg)")
                    }
                    cases.append(c)
                }
                // For the device matrix's contact sheet: the screen each flow ended on.
                guard !shots.isEmpty, let self else { return onward() }
                try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
                let png = (shots as NSString).appendingPathComponent(String(format: "%02d-", i + 1) + ((name as NSString).lastPathComponent as NSString).deletingPathExtension + ".png")
                self.simCommand(["sim", "shot", png, pane]) { _ in onward() }
            }
        }
        next(0)
    }

    /// Run a flow's steps in order; stop at the first that fails, with a screenshot.
    /// `jmux flow fix`: run the flow; when a step missed a label and something close is there ("did you
    /// mean"), put that in the line and run again, up to 10 times. Lines that use ${NAME} or live in an
    /// included flow are left for a person.
    func flowFix(_ path: String, pane: String, env: [String: String], changes: [String], reply: @escaping (String) -> Void) {
        flowRun(path, pane: pane, env: env) { [weak self] r in
            let lines = r.components(separatedBy: "\n")
            func finish(_ note: String? = nil) {
                let head = changes.isEmpty ? ["nothing to fix"] : changes
                reply((head + (note.map { [$0] } ?? []) + lines).joined(separator: "\n"))
            }
            guard let fail = lines.last, fail.hasPrefix("FAIL at step"),
                  let why = lines.first(where: { $0.contains("; did you mean \"") }),
                  let ln = fail.range(of: #"\(line (\d+)\)"#, options: .regularExpression).flatMap({ Int(fail[$0].dropFirst(6).dropLast()) }),
                  changes.count < 10 else { return finish() }
            // What it looked for, and what's there now.
            let new = String(why[why.range(of: "; did you mean \"")!.upperBound...].dropLast(2))
            var old = ""
            if let r = why.range(of: #"nothing called "[^"]*""#, options: .regularExpression) { old = String(why[r].dropFirst(16).dropLast()) }
            else if let a = why.range(of: "nothing matches "), let b = why.range(of: "; did you mean") { old = String(why[a.upperBound..<b.lowerBound]) }
            guard !old.isEmpty, var text = try? String(contentsOfFile: path, encoding: .utf8) else { return finish() }
            var rows = text.components(separatedBy: "\n")
            guard rows.indices.contains(ln - 1) else { return finish() }
            let row = rows[ln - 1]
            guard case .success(var w) = Flow.words(row.trimmingCharacters(in: .whitespaces)), let i = w.lastIndex(of: old) else {
                return finish("can't fix line \(ln) by itself (it uses ${…} or an included flow): \"\(old)\" is now \"\(new)\"")
            }
            w[i] = new
            let indent = String(row.prefix { $0 == " " || $0 == "\t" })
            let fixed = indent + w.map(Flow.quote).joined(separator: " ")
            rows[ln - 1] = fixed
            text = rows.joined(separator: "\n")
            guard (try? text.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return finish("can't write \(path)") }
            self?.flowFix(path, pane: pane, env: env, changes: changes + ["line \(ln): \(row.trimmingCharacters(in: .whitespaces)) → \(fixed.trimmingCharacters(in: .whitespaces))"], reply: reply)
        }
    }

    func flowRun(_ path: String, pane: String, env: [String: String] = [:], reply: @escaping (String) -> Void) {
        guard !path.isEmpty, FileManager.default.isReadableFile(atPath: path) else { return reply("error: can't read \(path.isEmpty ? "the flow" : path)") }
        // Reading the Keychain can wait on a prompt: off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Flow.expand(path, env: env, keychain: Flow.keychain)
            DispatchQueue.main.async { self.flowRun(path, r, pane: pane, reply: reply) }
        }
    }

    private func flowRun(_ path: String, _ expanded: Result<Flow.Script, SimError>, pane: String, reply: @escaping (String) -> Void) {
        let script: Flow.Script
        switch expanded { case .failure(let e): return reply("error: \(e.message)"); case .success(let s): script = s }
        let base = (path as NSString).deletingLastPathComponent
        var steps: [(line: Int, text: String, req: [String])] = []
        for s in script.steps {
            switch Flow.request(s.words, pane: pane, base: base) {
            case .failure(let e): return reply("error: line \(s.line): \(e.message)")
            case .success(let r): steps.append((s.line, s.text, r))
            }
        }
        guard !steps.isEmpty else { return reply("error: no steps in \(path)") }
        let st = state, start = Date(), n = steps.count
        var out: [String] = []
        // Secrets never come back in what a step says.
        func hide(_ r: String) -> String { script.secrets.reduce(r) { $0.replacingOccurrences(of: $1, with: "••••") } }
        func send(_ f: [String], _ done: @escaping (String) -> Void) {
            if f[0] == "sim" { simCommand(f, reply: done) } else if f[0] == "browser" { browserCommand(f, reply: done) } else { macCommand(f, reply: done) }
        }
        func step(_ i: Int) {
            guard i < n else {
                out.append(String(format: "PASS %d/%d steps in %.1fs", n, n, Date().timeIntervalSince(start)))
                return reply(out.joined(separator: "\n"))
            }
            let s = steps[i]
            if s.req[0] == "sleep" {
                out.append("✓ \(i + 1) \(s.text)")
                DispatchQueue.main.asyncAfter(deadline: .now() + (Double(s.req[1]) ?? 0)) { step(i + 1) }
                return
            }
            func done(_ r: String) {
                guard r.hasPrefix("error") else {
                    out.append("✓ \(i + 1) \(s.text)")
                    return step(i + 1)
                }
                out.append("✗ \(i + 1) \(s.text)")
                out.append("    " + hide(r.hasPrefix("error: ") ? String(r.dropFirst(7)) : r))
                // A step that failed because the app crashed says where.
                if s.req[0] == "sim", let c = Crashes.recent(since: start.addingTimeInterval(-2)).first {
                    out.append("    the app crashed during the flow: \(c.summary)")
                    out.append("    report: \(c.file)")
                }
                if r.contains("; did you mean \"") { out.append("    jmux flow fix \(Flow.quote((path as NSString).lastPathComponent)) puts that in the flow") }
                // A picture of where it stopped.
                let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
                let dir = st.supportDir.appendingPathComponent("flows")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let shot = dir.appendingPathComponent(((path as NSString).lastPathComponent as NSString).deletingPathExtension + "-\(df.string(from: Date())).png").path
                let shotReq = s.req[0] == "sim" ? ["sim", "shot", shot, pane]
                    : s.req[0] == "browser" ? ["browser", "screenshot", pane, "", Data(shot.utf8).base64EncodedString()]
                    : ["mac", "shot", s.req[2], pane, shot]
                send(shotReq) { r in
                    let pic = r.hasPrefix("error") ? "" : " · screenshot: \(r)"
                    out.append("FAIL at step \(i + 1) of \(n) (line \(s.line))\(pic)")
                    reply(out.joined(separator: "\n"))
                }
            }
            // A step whose element isn't there yet (a sheet still sliding in or out), or a screen still
            // settling before a match or an audit, tries again for a few seconds. Waits have their own timeout.
            let deadline = Date().addingTimeInterval(s.req[1] == "wait" ? 0 : 5)
            func attempt() {
                send(s.req) { r in
                    if r.hasPrefix("error"), r.contains("nothing called") || r.contains("didn't answer") || r.contains("no app on screen") || r.contains("of the screen differs") || r.contains("nothing matches") || r.contains("expected ") || r.contains("on this screen (") || r.contains("nothing on screen to check yet"),
                       Date() < deadline {
                        return DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { attempt() }
                    }
                    done(r)
                }
            }
            attempt()
        }
        step(0)
    }
}
