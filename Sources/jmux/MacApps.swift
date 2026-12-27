import AppKit

/// Mac apps for agents: `jmux mac` reads an app's windows by name and clicks, fills, types and picks
/// menu items in it through the Accessibility API (jmux-ax). Nothing moves the mouse or brings the app
/// forward, so you can keep working. Password managers, System Settings and jmux itself are off limits.
struct MacApp {
    let name, bundle: String
    let pid: Int
    let front, hidden: Bool
    /// A menu bar app (no Dock icon): reachable by name, not listed.
    var menubar = false
}

enum Mac {
    static var path: String {
        ProcessInfo.processInfo.environment["JMUX_AX"]
            ?? Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("jmux-ax").path
    }

    /// Apps an agent may not touch: where it could change your privacy settings, read passwords, or answer its own prompts.
    static let offLimits: [String: String] = [
        "com.jaybulb.jmux": "jmux itself",
        "com.apple.systempreferences": "System Settings",
        "com.apple.keychainaccess": "Keychain Access",
        "com.apple.Passwords": "Passwords",
        "com.1password.1password": "1Password",
        "com.agilebits.onepassword7": "1Password",
        "com.bitwarden.desktop": "Bitwarden",
        "com.lastpass.LastPass": "LastPass",
        "com.dashlane.dashlanephonefinal": "Dashlane",
        "com.apple.SecurityAgent": "password prompts",
    ]

    static let untrusted = "jmux needs Accessibility access to use your Mac apps: run jmux mac allow"
    static let noScreen = "a picture needs Screen Recording access: run jmux mac allow"

    /// jmux-ax's `apps` reply as apps.
    static func apps(_ reply: String) -> [MacApp]? {
        guard reply.hasPrefix("ok "), let list = try? JSONSerialization.jsonObject(with: Data(reply.dropFirst(3).utf8)) as? [[String: Any]] else { return nil }
        return list.map {
            MacApp(name: $0["name"] as? String ?? "", bundle: $0["bundle"] as? String ?? "", pid: $0["pid"] as? Int ?? 0,
                   front: $0["front"] as? Bool ?? false, hidden: $0["hidden"] as? Bool ?? false, menubar: $0["menubar"] as? Bool ?? false)
        }
    }

    /// An app by name or bundle id, exactly, else the first whose name contains it.
    static func app(_ q: String, in list: [MacApp]) -> MacApp? {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        return list.first { $0.name.caseInsensitiveCompare(q) == .orderedSame } ?? list.first { $0.bundle.caseInsensitiveCompare(q) == .orderedSame }
            ?? list.first { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// Mac virtual key codes (a US keyboard).
    static let keyCodes: [String: Int] = {
        var k: [String: Int] = ["return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
                                "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
                                "left": 123, "right": 124, "down": 125, "up": 126]
        let chars = "asdfhgzxcv bqweryt123465=97-80]ou[ip lj'k;\\,/nm.  `"
        for (i, c) in chars.enumerated() where c != " " { k[String(c)] = i }
        for (n, c) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() { k["f\(n + 1)"] = c }
        return k
    }()

    /// "cmd+shift+s" → (code, flags: 1 cmd, 2 shift, 4 option, 8 control).
    static func combo(_ s: String) -> (code: Int, flags: Int)? {
        var parts = s.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if s.hasSuffix("++") { parts.removeLast(2); parts.append("=") }  // cmd++ is cmd and the +/= key
        guard let key = parts.popLast(), let code = keyCodes[key] else { return nil }
        var flags = 0
        for m in parts {
            switch m {
            case "cmd", "command", "⌘": flags |= 1
            case "shift", "⇧": flags |= 2
            case "opt", "option", "alt", "⌥": flags |= 4
            case "ctrl", "control", "⌃": flags |= 8
            default: return nil
            }
        }
        return (code, flags)
    }

    /// For an error: what can be clicked in the window.
    static func clickable(_ els: [SimElement]) -> String {
        let names = els.filter { $0.depth > 0 && $0.shown && Sim.actionable.contains($0.role) && !$0.name.isEmpty }.map(\.name)
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0).inserted }
        return unique.isEmpty ? "nothing to click in its windows" : "there: " + unique.prefix(15).joined(separator: ", ")
    }
}

extension AppState {
    var macHelper: Helper {
        if let h = macAX { return h }
        let h = Helper(path: Mac.path, what: "the Mac helper")
        macAX = h
        return h
    }

    /// Commands to jmux-ax; its own words for a missing permission become ours.
    func macCall(_ cmds: [String], done: @escaping (Result<String, SimError>) -> Void) {
        macHelper.run({ .success(cmds) }) { r in
            switch r {
            case "error: untrusted": done(.failure(SimError(Mac.untrusted)))
            case "error: screen": done(.failure(SimError(Mac.noScreen)))
            default: done(r.hasPrefix("error: ") ? .failure(SimError(String(r.dropFirst(7)))) : .success(r))
            }
        }
    }

    func macApps(_ done: @escaping (Result<[MacApp], SimError>) -> Void) {
        macCall(["apps"]) { r in done(r.flatMap { Mac.apps($0).map { .success($0) } ?? .failure(SimError("the Mac helper didn't list apps")) }) }
    }

    /// The running app a name means, unless it's off limits.
    func macApp(_ q: String, _ done: @escaping (Result<MacApp, SimError>) -> Void) {
        macApps { r in
            switch r {
            case .failure(let e): done(.failure(e))
            case .success(let list):
                guard !q.isEmpty else { return done(.failure(SimError("which app? (jmux mac apps)"))) }
                guard let a = Mac.app(q, in: list) else {
                    return done(.failure(SimError("no app called \"\(q)\" is running (open: \(list.filter { Mac.offLimits[$0.bundle] == nil && !$0.menubar }.map(\.name).prefix(12).joined(separator: ", ")))")))
                }
                if let why = Mac.offLimits[a.bundle] { return done(.failure(SimError("\(a.name) is off limits to agents (\(why))"))) }
                done(.success(a))
            }
        }
    }

    /// The app's windows (or menu bar) as elements, and the helper's JSON.
    func macUI(_ a: MacApp, menus: Bool = false, _ done: @escaping (Result<(els: [SimElement], json: String), SimError>) -> Void) {
        macCall(["ui \(a.pid)" + (menus ? " menus" : "")]) { r in
            done(r.flatMap { reply in
                guard let els = Sim.elements(reply) else { return .failure(SimError("no accessibility tree")) }
                if els.isEmpty { return .failure(SimError(menus ? "\(a.name) has no menu bar" : "\(a.name) has no windows open")) }
                return .success((els, String(reply.dropFirst(3))))
            })
        }
    }

    /// Find what a label names in the app's windows, then send it one command (built from the element's reference).
    /// A window that changed in between is read again, once.
    func macOn(_ a: MacApp, _ label: String, retry: Bool = true, _ cmd: @escaping (String) -> String,
               done: @escaping (Result<(el: SimElement, reply: String), SimError>) -> Void) {
        macUI(a) { [weak self] r in
            switch r {
            case .failure(let e): done(.failure(e))
            case .success(let ui):
                guard let el = Sim.find(label, in: ui.els) else {
                    return done(.failure(SimError("nothing called \"\(label)\" in \(a.name) (\(Mac.clickable(ui.els)))\(Sim.closest(label, in: ui.els))")))
                }
                self?.macCall([cmd("\(a.pid):\(el.index)")]) { r in
                    if case .failure(let e) = r, e.message == "stale", retry { return self?.macOn(a, label, retry: false, cmd, done: done) ?? () }
                    if case .failure(let e) = r, e.message == "stale" { return done(.failure(SimError("\(el.title) changed while jmux reached for it: try again"))) }
                    done(r.map { (el, $0) })
                }
            }
        }
    }

    /// Log what an agent did in an app, show it on the agent's pane and emit a `mac` event.
    func macDid(_ text: String, app: MacApp, pane: Pane?) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        macLog.append("\(f.string(from: Date()))\t\(app.name)\t\(text)\t\(pane?.workspace?.displayName ?? "")")
        if macLog.count > 200 { macLog.removeFirst(macLog.count - 200) }
        pane?.view.flash("\(app.name): \(text)")
        emit("mac", pane: pane, workspace: pane?.workspace, detail: "\(app.name): \(text)")
    }

    func pane(_ id: String) -> Pane? {
        guard !id.isEmpty else { return nil }
        return workspaces.lazy.flatMap(\.panes).first { $0.id.uuidString == id }
    }
}

extension AppDelegate {
    /// `jmux mac …`: apps | ui <app> [--menus] [--json] | click <app> <label> | fill <app> <label> <text> | type <app> <text>
    /// | key <app> <combo> | menu <app> <path> | wait <app> <label> | shot <app> [file] | log | allow
    /// Fields: mac, sub, app, pane, a, b.
    func macCommand(_ f: [String], reply: @escaping (String) -> Void) {
        let sub = f.count > 1 ? f[1] : "apps"
        let q = f.count > 2 ? f[2] : ""
        let pane = state.pane(f.count > 3 ? f[3] : "")
        let a = f.count > 4 ? f[4] : ""
        let b = f.count > 5 ? f[5] : ""
        let st = state
        let unsep = { (s: String) in s.replacingOccurrences(of: "\u{1E}", with: "\t").replacingOccurrences(of: "\u{1F}", with: "\n") }
        func withApp(_ then: @escaping (MacApp) -> Void) {
            st.macApp(q) { r in
                switch r {
                case .failure(let e): reply("error: " + e.message)
                case .success(let app): then(app)
                }
            }
        }
        func answer(_ r: Result<String, SimError>, _ ok: String) {
            switch r {
            case .failure(let e): reply("error: " + e.message)
            case .success: reply(ok)
            }
        }

        switch sub {
        case "apps":
            st.macApps { r in
                switch r {
                case .failure(let e): reply("error: " + e.message)
                case .success(let list):
                    reply(list.filter { !$0.menubar }.map { a in
                        [a.name, a.bundle, String(a.pid), Mac.offLimits[a.bundle] != nil ? "off limits" : a.front ? "front" : a.hidden ? "hidden" : ""]
                            .joined(separator: "\t").trimmingCharacters(in: .whitespaces)
                    }.joined(separator: "\n"))
                }
            }
        case "ui": // a: "--menus", "--json" or both
            withApp { app in
                st.macUI(app, menus: a.contains("menus")) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let ui): reply(a.contains("json") ? ui.json : ui.els.filter(\.shown).map(\.line).joined(separator: "\n"))
                    }
                }
            }
        case "click":
            guard !a.isEmpty else { return reply("error: mac click <app> <label>") }
            withApp { app in
                st.macOn(app, a, { "press \($0)" }) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let x):
                        let how = x.reply.dropFirst(3)
                        let verb = how == "select" ? "selected" : how == "focus" ? "focused" : "clicked"
                        st.macDid("\(verb) \(x.el.title)", app: app, pane: pane)
                        reply("\(verb) \(x.el.title) in \(app.name)")
                    }
                }
            }
        case "fill":
            guard !a.isEmpty else { return reply("error: mac fill <app> <label> <text>") }
            withApp { app in
                st.macOn(app, a, { "set \($0) \(b)" }) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let x):
                        st.macDid("filled \(x.el.title)", app: app, pane: pane)
                        reply("filled \(x.el.title) in \(app.name)")
                    }
                }
            }
        case "type":
            guard !a.isEmpty else { return reply("error: mac type <app> <text>") }
            withApp { app in
                st.macCall(["type \(app.pid) \(a)"]) { r in
                    if case .success = r { st.macDid("typed \(unsep(a).count) characters", app: app, pane: pane) }
                    answer(r, "ok")
                }
            }
        case "key":
            guard let k = Mac.combo(a) else { return reply("error: mac key <app> <key>: a name (return, tab, escape, up, f5…) or a letter, with cmd+, shift+, opt+, ctrl+") }
            withApp { app in
                st.macCall(["key \(app.pid) \(k.code) \(k.flags)"]) { r in
                    if case .success = r { st.macDid("pressed \(a)", app: app, pane: pane) }
                    answer(r, "ok")
                }
            }
        case "menu":
            guard !a.isEmpty else { return reply("error: mac menu <app> \"File > Save\"") }
            withApp { app in
                st.macCall(["menu \(app.pid) \(a)"]) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let path):
                        st.macDid("chose \(path.dropFirst(3))", app: app, pane: pane)
                        reply("chose \(path.dropFirst(3)) in \(app.name)")
                    }
                }
            }
        case "wait": // b: "secs [gone]"
            guard !a.isEmpty else { return reply("error: mac wait <app> <label> [--timeout N] [--gone]") }
            let opts = b.split(separator: " ")
            let secs = opts.first.flatMap { Double($0) } ?? 10
            let gone = opts.contains("gone")
            let deadline = Date().addingTimeInterval(secs)
            withApp { app in
                func poll() {
                    st.macUI(app) { r in
                        var why = ""
                        switch r {
                        case .success(let ui):
                            let el = Sim.find(a, in: ui.els)
                            if gone, el == nil { return reply("gone") }
                            if !gone, let el { return reply("found \(el.title) at \(el.at)") }
                            why = gone ? "\"\(a)\" still there" : "nothing called \"\(a)\" in \(app.name) (\(Mac.clickable(ui.els)))\(Sim.closest(a, in: ui.els))"
                        case .failure(let e):
                            if e.message == Mac.untrusted { return reply("error: " + e.message) }
                            if gone, e.message.hasSuffix("has no windows open") { return reply("gone") }
                            why = e.message
                        }
                        guard Date() < deadline else { return reply("error: after \(Int(secs))s, \(why)") }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { poll() }
                    }
                }
                poll()
            }
        case "shot":
            withApp { app in
                let dir = st.supportDir.appendingPathComponent("mac")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
                let out = a.isEmpty ? dir.appendingPathComponent("\(app.name.replacingOccurrences(of: " ", with: "-"))-\(df.string(from: Date())).png").path : a
                st.macCall(["shot \(app.pid) \(out)"]) { r in answer(r, out) }
            }
        case "match": // a: the baseline, b: "--tolerance N% --update"
            guard !a.isEmpty else { return reply("error: mac match <app> <file.png> [--tolerance 1%] [--update]") }
            withApp { app in
                let tmp = Match.scratch(st)
                st.macCall(["shot \(app.pid) \(tmp)"]) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success: Match.checkAsync(now: tmp, baseline: a, Match.Options(b), skipTop: 0, done: reply)
                    }
                }
            }
        case "log":
            reply(st.macLog.isEmpty ? "nothing yet" : st.macLog.suffix(50).joined(separator: "\n"))
        case "allow":
            st.macCall(["trusted"]) { r in
                let access = (try? r.get()) == "ok yes"
                st.macCall(["screen"]) { s in
                    let screen = (try? s.get()) != nil
                    if access && screen { return reply("jmux can use your Mac apps.") }
                    if ProcessInfo.processInfo.environment["JMUX_QA"] == nil {
                        // Each request adds jmux to that list (switched off); then open the first one still missing it.
                        if !access { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) }
                        if !screen { _ = CGRequestScreenCaptureAccess() }
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (access ? "ScreenCapture" : "Accessibility"))!)
                    }
                    let missing = [access ? nil : "Accessibility", screen ? nil : "Screen Recording"].compactMap { $0 }.joined(separator: " and ")
                    reply("Turn on jmux in System Settings > Privacy & Security > \(missing), then try again" + ". If it's on already, remove it with the minus button and run jmux mac allow again.")
                }
            }
        default:
            reply("error: mac apps | ui <app> [--menus] [--json] | click <app> <label> | fill <app> <label> <text> | type <app> <text> | key <app> <key> | menu <app> <path> | wait <app> <label> [--timeout N] [--gone] | shot <app> [file] | match <app> <file.png> | log | allow")
        }
    }
}
