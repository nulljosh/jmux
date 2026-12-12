import AppKit

/// An iOS Simulator beside the terminal. The pane is a jmux page that shows the device's screen,
/// refreshed from `simctl` screenshots, so the simulator boots headless (no Simulator window).
/// `jmux sim` lets an agent build and run its app there, look at it, and open links in it.
struct SimDevice {
    let udid, name, state, runtime: String
    var booted: Bool { state == "Booted" }
    var line: String { "\(udid)\t\(state)\t\(name)\t\(runtime)" }
}

enum Sim {
    /// xcrun, or a stand-in (QA).
    static var xcrun: String { ProcessInfo.processInfo.environment["JMUX_XCRUN"] ?? "/usr/bin/xcrun" }

    /// The Command Line Tools have no simctl: use Xcode when xcode-select points at them.
    static let env: [String: String] = {
        var e = ProcessInfo.processInfo.environment
        let xcode = "/Applications/Xcode.app/Contents/Developer"
        if e["DEVELOPER_DIR"] == nil, FileManager.default.fileExists(atPath: xcode),
           (AppState.run("/usr/bin/xcode-select", ["-p"]) ?? "").contains("CommandLineTools") {
            e["DEVELOPER_DIR"] = xcode
        }
        return e
    }()

    /// `xcrun simctl <args>`, blocking: (exit status, stdout, stderr).
    @discardableResult
    static func simctl(_ args: [String]) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: xcrun)
        p.arguments = ["simctl"] + args
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        guard (try? p.run()) != nil else { return (-1, "", "can't run \(xcrun)") }
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }

    /// simctl off the main thread; the result comes back on it.
    static func simctlAsync(_ args: [String], done: @escaping (Int32, String, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = simctl(args)
            DispatchQueue.main.async { done(r.status, r.out, r.err) }
        }
    }

    /// iPhones and iPads you can boot: booted first, then the newest iOS, iPhones before iPads.
    static func devices() -> [SimDevice] {
        let r = simctl(["list", "devices", "available", "-j"])
        guard r.status == 0, let j = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              let byRuntime = j["devices"] as? [String: [[String: Any]]] else { return [] }
        var all: [(SimDevice, [Int])] = []
        for (key, list) in byRuntime {
            // com.apple.CoreSimulator.SimRuntime.iOS-17-2 → iOS 17.2
            let id = key.components(separatedBy: ".").last ?? key
            guard id.hasPrefix("iOS") || id.hasPrefix("xrOS") || id.hasPrefix("visionOS") else { continue }
            let parts = id.components(separatedBy: "-")
            let runtime = parts.first! + " " + parts.dropFirst().joined(separator: ".")
            let version = parts.dropFirst().compactMap { Int($0) }
            for d in list where d["isAvailable"] as? Bool != false {
                guard let u = d["udid"] as? String, let n = d["name"] as? String else { continue }
                all.append((SimDevice(udid: u, name: n, state: d["state"] as? String ?? "Shutdown", runtime: runtime), version))
            }
        }
        return all.sorted { a, b in
            if a.0.booted != b.0.booted { return a.0.booted }
            if a.1 != b.1 { return a.1.lexicographicallyPrecedes(b.1) == false }
            let ai = a.0.name.hasPrefix("iPhone"), bi = b.0.name.hasPrefix("iPhone")
            if ai != bi { return ai }
            return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
        }.map(\.0)
    }

    /// A device by udid or name (exact, else the first whose name contains it); empty: booted, else the default.
    static func device(_ q: String, in list: [SimDevice]) -> SimDevice? {
        let q = q.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return list.first }
        return list.first { $0.udid == q } ?? list.first { $0.name.caseInsensitiveCompare(q) == .orderedSame }
            ?? list.first { $0.name.localizedCaseInsensitiveContains(q) }
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// The pane's page: the screen, centred, with a bar of actions on top.
    static func page(_ d: SimDevice) -> String {
        """
        <!DOCTYPE html><html><head><meta charset=utf-8><title>\(esc(d.name)) · \(esc(d.runtime))</title><style>
        :root{color-scheme:dark}
        html,body{height:100%}
        body{margin:0;background:#1e1f29;color:#d7d9e0;font:13px -apple-system,system-ui,sans-serif;display:flex;flex-direction:column}
        header{display:flex;gap:8px;align-items:center;padding:8px 12px;background:#262733;border-bottom:1px solid #34364a}
        header h1{font-size:13px;margin:0;font-weight:600;white-space:nowrap}
        #st{color:#8b8fa3;flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        button{font:inherit;border:0;border-radius:6px;padding:4px 10px;background:#34364a;color:#d7d9e0;cursor:pointer;white-space:nowrap}
        button:hover{background:#3f4259}
        main{flex:1;min-height:0;display:flex;align-items:center;justify-content:center;padding:16px}
        #s{max-width:100%;max-height:100%;border-radius:7%/3.2%;box-shadow:0 0 0 6px #0b0c10,0 0 0 7px #3a3c4d,0 12px 40px rgba(0,0,0,.45);visibility:hidden}
        #msg{color:#8b8fa3;text-align:center;max-width:300px;line-height:1.5}
        #msg:empty{display:none}
        @media (max-width:560px){header h1{display:none}}
        @media (max-width:420px){#st{display:none}}
        </style></head><body>
        <header><h1>\(esc(d.name))</h1><span id=st>\(esc(d.runtime))</span>
        <button onclick="act('shot')" title="Copy a screenshot; ⌘V in a pane pastes its path">Screenshot</button>
        <button onclick="act('appearance')" title="Switch between light and dark">Appearance</button>
        <button onclick="act('boot')" id=boot hidden>Boot</button>
        <button onclick="act('simulator')" title="Open this device in the Simulator app">Open in Simulator</button></header>
        <main><img id=s alt="\(esc(d.name)) screen"><p id=msg>Starting…</p></main>
        <script>
        const udid = "\(d.udid)", s = document.getElementById('s'), msg = document.getElementById('msg'), st = document.getElementById('st');
        let frames = 0;
        function act(a) { window.webkit.messageHandlers.jmux.postMessage({type: 'sim', udid, action: a}); }
        function show(src) { const i = new Image(); i.onload = () => { s.src = i.src; s.style.visibility = 'visible'; s.hidden = false; msg.textContent = ''; frames++; }; i.src = src; }
        function state(text, note, canBoot) {
          st.textContent = text; document.getElementById('boot').hidden = !canBoot;
          if (note) { msg.textContent = note; s.hidden = true; } else if (frames) { msg.textContent = ''; s.hidden = false; }
        }
        </script></body></html>
        """
    }
}

extension AppState {
    var simFolder: URL { supportDir.appendingPathComponent("sim") }

    /// The device a pane shows, if it's a sim pane (its page is sim/<udid>.html).
    func simUDID(_ p: Pane) -> String? {
        guard let u = p.url, u.isFileURL, u.pathExtension == "html",
              u.deletingLastPathComponent().standardizedFileURL.path == simFolder.standardizedFileURL.path else { return nil }
        return u.deletingPathExtension().lastPathComponent
    }

    var simPanes: [(pane: Pane, udid: String)] {
        workspaces.flatMap(\.panes).compactMap { p in simUDID(p).map { (p, $0) } }
    }

    /// The device for a command from a pane: its workspace's sim pane, else the selected one's, else a booted device.
    func simTarget(_ ws: Workspace?) -> String? {
        for w in [ws, selected].compactMap({ $0 }) {
            let mine = simPanes.filter { $0.pane.workspace === w }
            if let p = mine.first(where: { $0.pane === w.focused }) ?? mine.first { return p.udid }
        }
        return nil
    }

    /// Open a device in a pane beside the focused one (or focus the pane that has it), booting it if needed.
    @discardableResult
    func openSim(_ d: SimDevice, in ws: Workspace? = nil) -> Pane? {
        guard let ws = ws ?? selected else { return nil }
        try? FileManager.default.createDirectory(at: simFolder, withIntermediateDirectories: true)
        let url = simFolder.appendingPathComponent("\(d.udid).html")
        try? Sim.page(d).write(to: url, atomically: true, encoding: .utf8)
        if selected !== ws { select(ws) }
        let had = ws.panes.contains { $0.url == url }
        openBrowser(url)
        guard let p = ws.panes.first(where: { $0.url == url }) else { return nil }
        if !had { simShown[p.id] = nil }
        simInfo[d.udid] = d
        if !d.booted { simBoot(d.udid) }
        simResume()
        emit("sim-open", pane: p, workspace: ws, detail: "\(d.name)\t\(d.udid)")
        return p
    }

    /// Boot headless and wait until it's up (a device's first boot can take minutes).
    func simBoot(_ udid: String) {
        guard !simBooting.contains(udid) else { return }
        simBooting.insert(udid)
        simSay(udid, "Booting…", note: "Booting. A device's first boot can take a few minutes.")
        Sim.simctlAsync(["bootstatus", udid, "-b"]) { [weak self] status, _, err in
            guard let self else { return }
            self.simBooting.remove(udid)
            if status == 0 {
                for (p, u) in self.simPanes where u == udid { self.simShown[p.id] = nil }
                if let d = self.simInfo[udid] { self.simInfo[udid] = SimDevice(udid: udid, name: d.name, state: "Booted", runtime: d.runtime) }
                self.simSay(udid, self.simInfo[udid]?.runtime ?? "")
                self.emit("sim-booted", detail: udid)
            } else {
                let why = err.split(separator: "\n").first.map(String.init) ?? "it didn't boot"
                self.simSay(udid, "Shut down", note: "Couldn't boot: \(why)", canBoot: true)
            }
        }
    }

    /// Set the bar's state text (and a note in place of the screen) in every pane showing this device.
    func simSay(_ udid: String, _ text: String, note: String? = nil, canBoot: Bool = false) {
        let js = "state(\(Self.jsString(text)), \(note.map(Self.jsString) ?? "null"), \(canBoot))"
        for (p, u) in simPanes where u == udid { p.view.browser?.evaluateJavaScript(js) }
    }

    static func jsString(_ s: String) -> String {
        (try? String(decoding: JSONSerialization.data(withJSONObject: [s]), as: UTF8.self)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    /// Keep refreshing sim panes while any are open.
    func simResume() {
        guard simTimer == nil, !simPanes.isEmpty else { return }
        simTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.simTick() }
        simTick()
    }

    /// One screenshot per visible device per tick; a frame that didn't change isn't sent to the page.
    private func simTick() {
        let panes = simPanes
        if panes.isEmpty { simTimer?.invalidate(); simTimer = nil; return }
        let qa = ProcessInfo.processInfo.environment["JMUX_QA"] != nil
        var shown = Set<String>()
        for (p, udid) in panes where p.workspace === selected && p.view.window != nil && !p.view.isHiddenOrHasHiddenAncestor {
            if !qa, let w = p.view.window, !w.isVisible || w.isMiniaturized || !NSApp.isActive && !w.occlusionState.contains(.visible) { continue }
            shown.insert(udid)
        }
        for udid in shown where !simBusy.contains(udid) && !simBooting.contains(udid) {
            simBusy.insert(udid)
            let n = (simFrames[udid]?.n ?? 0) + 1
            let file = simFolder.appendingPathComponent("\(udid)-\(n % 2).png")
            Sim.simctlAsync(["io", udid, "screenshot", "--type=png", file.path]) { [weak self] status, _, err in
                guard let self else { return }
                self.simBusy.remove(udid)
                guard status == 0, let data = try? Data(contentsOf: file) else {
                    // Not booted (shut down from elsewhere, or never booted): say so, and offer to boot.
                    if err.contains("Shutdown") || err.contains("not booted") || err.contains("Invalid device state") {
                        self.simSay(udid, "Shut down", note: "This simulator isn't running.", canBoot: true)
                    }
                    return
                }
                // A new frame goes to every pane; an unchanged one only to a page that hasn't shown it yet.
                if self.simFrames[udid]?.data != data { self.simFrames[udid] = (n, data) }
                guard let cur = self.simFrames[udid] else { return }
                let src = "\(udid)-\(cur.n % 2).png?\(cur.n)"
                let runtime = Self.jsString(self.simInfo[udid]?.runtime ?? "")
                for (p, u) in self.simPanes where u == udid && self.simShown[p.id] != cur.n {
                    p.view.browser?.evaluateJavaScript("show(\(Self.jsString(src))); if (st.textContent === 'Shut down' || st.textContent.startsWith('Booting')) state(\(runtime), null, false); true") { [weak self] r, e in
                        if e == nil, r as? Bool == true { self?.simShown[p.id] = cur.n }
                    }
                }
            }
        }
    }

    /// A screenshot to a file (default: jmux's sim/shots folder), for `jmux sim shot` and the page's button.
    func simShot(_ udid: String, to path: String?, done: @escaping (String) -> Void) {
        let name = (simInfo[udid]?.name ?? "Simulator").replacingOccurrences(of: " ", with: "-")
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let shots = simFolder.appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let out = path.flatMap { $0.isEmpty ? nil : $0 } ?? shots.appendingPathComponent("\(name)-\(f.string(from: Date())).png").path
        Sim.simctlAsync(["io", udid, "screenshot", "--type=png", out]) { status, _, err in
            done(status == 0 && FileManager.default.fileExists(atPath: out) ? out : "error: " + (err.split(separator: "\n").last.map(String.init) ?? "no screenshot"))
        }
    }

    /// The page's buttons.
    func simAction(_ action: String, udid: String, from p: Pane) {
        switch action {
        case "shot":
            simShot(udid, to: nil) { path in
                guard !path.hasPrefix("error") else { p.view.flash("No screenshot: the simulator isn't running"); return }
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
                p.view.flash("Screenshot copied · ⌘V in a pane pastes its path")
                self.emit("sim-shot", pane: p, workspace: p.workspace, detail: path)
            }
        case "appearance":
            Sim.simctlAsync(["ui", udid, "appearance"]) { _, out, _ in
                let next = out.contains("dark") ? "light" : "dark"
                Sim.simctlAsync(["ui", udid, "appearance", next]) { _, _, _ in p.view.flash(next == "dark" ? "Dark" : "Light") }
            }
        case "boot":
            simBoot(udid)
        case "simulator":
            let o = Process()
            o.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            o.arguments = ["-a", "Simulator", "--args", "-CurrentDeviceUDID", udid]
            o.environment = Sim.env
            try? o.run()
        default: break
        }
    }
}

extension AppDelegate {
    /// File → Open Simulator: the booted device, else the newest iPhone.
    @objc func openSimAction(_ sender: Any?) {
        simCommand(["sim", "open", "", ""]) { r in
            guard r.hasPrefix("error: ") else { return }
            let a = NSAlert(); a.messageText = "No simulator"; a.informativeText = String(r.dropFirst(7)); a.runModal()
        }
    }

    /// `jmux sim …`: list | open [device] | device | shot [file] | url <url> | appearance [light|dark] | statusbar clean|reset | close
    func simCommand(_ f: [String], reply: @escaping (String) -> Void) {
        let sub = f.count > 1 ? f[1] : "list"
        let a = f.count > 2 ? f[2] : ""
        let ws = f.count > 3 ? workspaceFor(f[3]) : nil
        let st = state

        // Listing runs simctl, so do it off the main thread.
        func withDevices(_ then: @escaping ([SimDevice]) -> Void) {
            DispatchQueue.global(qos: .userInitiated).async {
                let d = Sim.devices()
                DispatchQueue.main.async { then(d) }
            }
        }
        func open(_ q: String) {
            withDevices { list in
                guard !list.isEmpty else { return reply("error: no simulators (install one in Xcode → Settings → Platforms)") }
                guard let d = Sim.device(q, in: list) else { return reply("error: no simulator matches \(q) (jmux sim list)") }
                guard let p = st.openSim(d, in: ws) else { return reply("error: no workspace") }
                reply("\(d.udid)\t\(d.name)\t\(d.runtime)\t\(p.id.uuidString)")
            }
        }
        // Commands that act on a device: the workspace's sim pane, else the booted one.
        func target(_ then: @escaping (String) -> Void) {
            if let u = st.simTarget(ws) { return then(u) }
            withDevices { list in
                guard let d = list.first(where: \.booted) else { return reply("error: no simulator running (jmux sim open)") }
                st.simInfo[d.udid] = d
                then(d.udid)
            }
        }

        switch sub {
        case "list":
            withDevices { list in reply(list.isEmpty ? "" : list.map(\.line).joined(separator: "\n")) }
        case "open":
            open(a)
        case "device": // for `jmux sim run`: this workspace's device, opening the default one if there's none
            if let u = st.simTarget(ws) { return reply("\(u)\t\(st.simInfo[u]?.name ?? "")") }
            open("")
        case "shot":
            target { u in st.simShot(u, to: a) { reply($0) } }
        case "url":
            guard !a.isEmpty else { return reply("error: sim url <url>") }
            target { u in Sim.simctlAsync(["openurl", u, a]) { s, _, e in reply(s == 0 ? "ok" : "error: " + e.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        case "appearance":
            target { u in
                guard !a.isEmpty else { return Sim.simctlAsync(["ui", u, "appearance"]) { _, o, _ in reply(o.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                guard a == "light" || a == "dark" else { return reply("error: sim appearance light|dark") }
                Sim.simctlAsync(["ui", u, "appearance", a]) { s, _, e in reply(s == 0 ? "ok" : "error: " + e.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        case "statusbar": // clean: 9:41, full bars and battery, for App Store screenshots; reset: back to live
            target { u in
                let args = a == "reset" ? ["status_bar", u, "clear"]
                    : ["status_bar", u, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
                       "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100"]
                guard a == "clean" || a == "reset" else { return reply("error: sim statusbar clean|reset") }
                Sim.simctlAsync(args) { s, _, e in reply(s == 0 ? "ok" : "error: " + e.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        case "close":
            let w = ws ?? st.selected
            guard let p = st.simPanes.first(where: { $0.pane.workspace === w })?.pane, let w else { return reply("error: no simulator pane") }
            w.focused = p
            st.closePane(p)
            reply("ok")
        default:
            reply("error: sim list | open [device] | run [--scheme S] [dir] | shot [file] | url <url> | appearance [light|dark] | statusbar clean|reset | close")
        }
    }

    /// A workspace by pane or workspace id (what the CLI sends as $JMUX_PANE_ID).
    func workspaceFor(_ id: String) -> Workspace? {
        guard !id.isEmpty else { return nil }
        return state.workspaces.first { $0.id.uuidString == id || $0.panes.contains { $0.id.uuidString == id } }
            ?? Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
    }
}
