import AppKit

/// An iOS Simulator beside the terminal. The pane is a jmux page that shows the device's screen,
/// refreshed from `simctl` screenshots, so the simulator boots headless (no Simulator window).
/// `jmux sim` lets an agent build and run its app there, look at it, and open links in it.
struct SimDevice {
    let udid, name, state, runtime: String
    var booted: Bool { state == "Booted" }
    var line: String { "\(udid)\t\(state)\t\(name)\t\(runtime)" }
}

struct SimError: Error {
    let message: String
    init(_ m: String) { message = m }
}

/// jmux-simhid for one device: a helper that touches, types and presses buttons through Xcode's
/// SimulatorKit. It starts on first use and stays up; one that fails (the device rebooted) is replaced next time.
final class SimHID {
    static var path: String {
        ProcessInfo.processInfo.environment["JMUX_SIMHID"]
            ?? Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("jmux-simhid").path
    }
    let udid: String
    private let helper: Helper

    init(udid: String) {
        self.udid = udid
        var env = Sim.env
        env["DEVELOPER_DIR"] = Sim.developerDir
        helper = Helper(path: Self.path, args: [udid], env: env, what: "the simulator helper") { Self.points($0) != nil }
    }

    /// The screen in points, from the helper's first line: "ready W H scale" (pixels).
    static func points(_ ready: String) -> CGSize? {
        let f = ready.split(separator: " ")
        guard f.count == 4, f[0] == "ready", let w = Double(f[1]), let h = Double(f[2]), let sc = Double(f[3]), sc > 0, w > 0, h > 0 else { return nil }
        return CGSize(width: w / sc, height: h / sc)
    }

    /// Build commands once the screen size is known, then send them in order. done runs on the main
    /// thread with the last reply ("ok", or "ok " and data) or the first "error: …".
    func run(_ make: @escaping (CGSize) -> Result<[String], SimError>, done: @escaping (String) -> Void) {
        helper.run({ make(Self.points(self.helper.first) ?? CGSize(width: 1, height: 1)) }, done: done)
    }

    /// The screen size in points (starting the helper if needed).
    func size(_ done: @escaping (Result<CGSize, SimError>) -> Void) {
        helper.ensure { r in done(r.map { Self.points($0) ?? CGSize(width: 1, height: 1) }) }
    }

    func stop() { helper.stop() }
}

/// One element of an accessibility tree, from jmux-simhid's or jmux-ax's `ui`. Frames are in points.
struct SimElement {
    let role, label, value, id: String
    let frame: CGRect
    let depth: Int
    /// Its place in the helper's list (jmux-ax presses by it).
    var index = 0
    var enabled = true
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    var shown: Bool { depth == 0 || (frame.width > 0 && frame.height > 0) }
    /// What a person would call it: its label, else its id, else its value.
    var name: String { Sim.oneLine(label.isEmpty ? (id.isEmpty ? value : id) : label) }
    /// Button "Paste Link"
    var title: String { "\(role) \"\(name)\"" }
    var at: String { "\(Int(center.x.rounded())),\(Int(center.y.rounded()))" }
    /// For `jmux sim ui`: Button "Paste Link" #paste 24,722 345x80
    var line: String {
        var l = String(repeating: "  ", count: depth) + role
        if !label.isEmpty { l += " \"\(Sim.oneLine(label))\"" }
        if !value.isEmpty, value != label { l += " = \"\(Sim.oneLine(value))\"" }
        if !id.isEmpty { l += " #\(id)" }
        return l + " \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))" + (enabled ? "" : " dimmed")
    }
}

enum Sim {
    /// When input last asked for quick frames.
    static var pokedAt = Date.distantPast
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
        var pe = env
        // With `jmux sim net` up, every launch (sim run, relaunch, flow gen, perf) hands the app its address.
        if args.first == "launch", let url = MockServer.shared.url { pe["SIMCTL_CHILD_JMUX_API"] = url }
        p.environment = pe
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

    /// The Xcode that has SimulatorKit, for jmux-simhid.
    static let developerDir: String = env["DEVELOPER_DIR"]
        ?? (AppState.run("/usr/bin/xcode-select", ["-p"])?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        ?? "/Applications/Xcode.app/Contents/Developer"

    /// Keys by name, as USB HID keyboard usages.
    static let namedKeys: [String: Int] = [
        "return": 40, "enter": 40, "escape": 41, "esc": 41, "delete": 42, "backspace": 42, "tab": 43, "space": 44,
        "forwarddelete": 76, "right": 79, "left": 80, "down": 81, "up": 82, "home": 74, "end": 77, "pageup": 75, "pagedown": 78,
    ]

    /// A character on a US keyboard: its usage, and whether it needs shift.
    static func key(for c: Character) -> (usage: Int, shift: Bool)? {
        if c == "\n" || c == "\r" || c == "\r\n" || c == "\u{1F}" { return (40, false) }
        if c == "\t" || c == "\u{1E}" { return (43, false) }
        guard let a = c.asciiValue else { return nil }
        switch a {
        case 97...122: return (Int(a) - 97 + 4, false)        // a-z
        case 65...90: return (Int(a) - 65 + 4, true)          // A-Z
        case 49...57: return (Int(a) - 49 + 30, false)        // 1-9
        case 48: return (39, false)                           // 0
        default: break
        }
        let plain: [Character: Int] = [" ": 44, "-": 45, "=": 46, "[": 47, "]": 48, "\\": 49, ";": 51, "'": 52, "`": 53, ",": 54, ".": 55, "/": 56]
        let shifted: [Character: Int] = ["!": 30, "@": 31, "#": 32, "$": 33, "%": 34, "^": 35, "&": 36, "*": 37, "(": 38, ")": 39,
                                         "_": 45, "+": 46, "{": 47, "}": 48, "|": 49, ":": 51, "\"": 52, "~": 53, "<": 54, ">": 55, "?": 56]
        if let u = plain[c] { return (u, false) }
        if let u = shifted[c] { return (u, true) }
        return nil
    }

    /// Helper commands that type the text, or the first character a US keyboard can't type.
    static func typing(_ text: String) -> Result<[String], SimError> {
        var cmds: [String] = []
        for c in text {
            guard let k = key(for: c) else { return .failure(SimError("can't type \(c): only what a US keyboard types (letters, digits, punctuation)")) }
            cmds.append("key \(k.usage) \(k.shift ? 1 : 0)")
        }
        return .success(cmds)
    }

    /// A coordinate as a fraction of the screen: points (393), or a percentage (50%).
    static func fraction(_ s: Substring, of points: Double) -> Double? {
        let v: Double?
        if s.hasSuffix("%") { v = Double(s.dropLast()).map { $0 / 100 } } else { v = Double(s).map { $0 / points } }
        guard let v, v >= 0, v <= 1 else { return nil }
        return v
    }

    static func f4(_ v: Double) -> String { String(format: "%.4f", v) }

    static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// jmux-simhid's `ui` reply ("ok [...]") as elements.
    static func elements(_ reply: String) -> [SimElement]? {
        guard reply.hasPrefix("ok "), let list = try? JSONSerialization.jsonObject(with: Data(reply.dropFirst(3).utf8)) as? [[String: Any]] else { return nil }
        return list.enumerated().map { i, e in
            let f = (e["frame"] as? [Double]) ?? [0, 0, 0, 0]
            return SimElement(role: e["role"] as? String ?? "", label: e["label"] as? String ?? "", value: e["value"] as? String ?? "",
                              id: e["id"] as? String ?? "", frame: f.count == 4 ? CGRect(x: f[0], y: f[1], width: f[2], height: f[3]) : .zero,
                              depth: e["depth"] as? Int ?? 0, index: i, enabled: e["enabled"] as? Bool ?? true)
        }
    }

    /// Roles you act on, preferred when a label matches more than one element.
    static let actionable: Set<String> = ["Button", "TextField", "SecureTextField", "SearchField", "TextArea", "Link", "Cell", "Switch",
                                          "CheckBox", "Slider", "RadioButton", "PopUpButton", "MenuButton", "MenuItem", "Tab", "ComboBox", "Incrementor",
                                          "Row", "DisclosureTriangle", "ColorWell", "MenuBarItem"]

    /// The element a person means by q: label, then id, then value, exactly; then a label containing it.
    static func find(_ q: String, in els: [SimElement]) -> SimElement? {
        let norm = { (s: String) in oneLine(s).lowercased() }
        let q = norm(q)
        guard !q.isEmpty else { return nil }
        let on = els.filter { $0.depth > 0 && $0.shown }
        func best(_ m: [SimElement]) -> SimElement? {
            m.first { actionable.contains($0.role) && $0.enabled } ?? m.first { actionable.contains($0.role) } ?? m.first
        }
        return best(on.filter { norm($0.label) == q }) ?? best(on.filter { norm($0.id) == q })
            ?? best(on.filter { norm($0.value) == q }) ?? best(on.filter { norm($0.label).contains(q) })
    }

    /// For an error: what can be tapped on screen.
    /// "; did you mean "Log In"?" when a name on screen is close to the one asked for (a label that changed).
    static func closest(_ q: String, in els: [SimElement]) -> String {
        let names = Set(els.filter { $0.depth > 0 && $0.shown && !$0.name.isEmpty }.map(\.name)).sorted()
        return Flow.closest(q, names).map { "; did you mean \"\($0)\"?" } ?? ""
    }

    static func tappable(_ els: [SimElement]) -> String {
        let names = els.filter { $0.depth > 0 && $0.shown && actionable.contains($0.role) && !$0.name.isEmpty }.map(\.name)
        return names.isEmpty ? "nothing to tap on screen" : "on screen: " + names.prefix(12).joined(separator: ", ")
    }

    /// "x y" or "x y ms" in points or percentages, as opposed to a label.
    static func isPoint(_ a: String) -> Bool {
        let p = a.split(whereSeparator: { $0 == " " || $0 == "," })
        guard p.count == 2 || p.count == 3 else { return false }
        return p.prefix(2).allSatisfy { Double($0.hasSuffix("%") ? $0.dropLast() : $0) != nil } && (p.count == 2 || Int(p[2]) != nil)
    }

    /// QA must not touch the clipboard of the Mac it runs on.
    static var pasteboard: NSPasteboard {
        ProcessInfo.processInfo.environment["JMUX_QA"] == nil ? .general : NSPasteboard(name: NSPasteboard.Name("jmux.qa"))
    }

    /// `sim tap X Y [ms]` and `sim swipe X1 Y1 X2 Y2 [ms]` (or `swipe up|down|left|right`) as helper commands.
    static func gesture(_ sub: String, _ args: String, screen: CGSize) -> Result<[String], SimError> {
        let a = args.split(whereSeparator: { $0 == " " || $0 == "," })
        let w = Double(screen.width), h = Double(screen.height)
        let size = "\(Int(w.rounded()))x\(Int(h.rounded())) points"
        if sub == "tap" {
            guard a.count >= 2, let x = fraction(a[0], of: w), let y = fraction(a[1], of: h) else {
                return .failure(SimError("sim tap X Y [ms]: points inside \(size), or percentages like 50% 80%"))
            }
            let ms = a.count > 2 ? Int(a[2]).map { " \(max(1, $0))" } ?? "" : ""
            return .success(["tap \(f4(x)) \(f4(y))" + ms])
        }
        // A named swipe scrolls the middle of the screen: "up" moves the finger up, so the page moves down.
        let named: [String: (Double, Double, Double, Double)] = [
            "up": (0.5, 0.7, 0.5, 0.3), "down": (0.5, 0.3, 0.5, 0.7), "left": (0.8, 0.5, 0.2, 0.5), "right": (0.2, 0.5, 0.8, 0.5),
        ]
        if let first = a.first, let n = named[String(first)] {
            let ms = a.count > 1 ? Int(a[1]).map { " \(max(50, $0))" } ?? "" : ""
            return .success(["swipe \(f4(n.0)) \(f4(n.1)) \(f4(n.2)) \(f4(n.3))" + ms])
        }
        guard a.count >= 4, let x1 = fraction(a[0], of: w), let y1 = fraction(a[1], of: h),
              let x2 = fraction(a[2], of: w), let y2 = fraction(a[3], of: h) else {
            return .failure(SimError("sim swipe X1 Y1 X2 Y2 [ms] (points inside \(size), or percentages), or swipe up|down|left|right"))
        }
        let ms = a.count > 4 ? Int(a[4]).map { " \(max(50, $0))" } ?? "" : ""
        return .success(["swipe \(f4(x1)) \(f4(y1)) \(f4(x2)) \(f4(y2))" + ms])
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
        #s{cursor:pointer;user-select:none;-webkit-user-select:none;-webkit-user-drag:none;touch-action:none;max-width:100%;max-height:100%;border-radius:7%/3.2%;box-shadow:0 0 0 6px #0b0c10,0 0 0 7px #3a3c4d,0 12px 40px rgba(0,0,0,.45);visibility:hidden}
        #insp.on{background:#5b8cff;color:#fff}
        #rec.on{background:#e5484d;color:#fff}
        #ov{position:fixed;pointer-events:none}
        .el{position:absolute;box-sizing:border-box;border:1.5px solid #5b8cff;background:rgba(91,140,255,.10);border-radius:4px;pointer-events:auto;cursor:copy}
        .el:hover{background:rgba(91,140,255,.28);z-index:2}
        .el:hover::after{content:attr(data-l);position:absolute;left:-1.5px;top:calc(100% + 4px);background:#5b8cff;color:#fff;font-size:11px;padding:2px 6px;border-radius:4px;white-space:nowrap}
        #msg{color:#8b8fa3;text-align:center;max-width:300px;line-height:1.5}
        #msg:empty{display:none}
        @media (max-width:680px){header h1{display:none}}
        @media (max-width:540px){#st{display:none}}
        @media (max-width:480px){header{gap:6px;padding:8px}button{padding:4px 7px}}
        </style></head><body>
        <header><h1>\(esc(d.name))</h1><span id=st>\(esc(d.runtime))</span>
        <button onclick="act('home')" title="Go to the Home Screen">Home</button>
        <button onclick="inspectToggle()" id=insp title="Outline what's on screen; click one to copy a jmux sim tap for it">Inspect</button>
        <button onclick="act('record')" id=rec title="Record your taps and typing as a flow; press Stop to save it">Record</button>
        <button onclick="act('shot')" title="Copy a screenshot; ⌘V in a pane pastes its path">Screenshot</button>
        <button onclick="act('appearance')" title="Switch between light and dark">Appearance</button>
        <button onclick="act('boot')" id=boot hidden>Boot</button>
        <button onclick="act('simulator')" title="Open this device in the Simulator app">Simulator</button></header>
        <div id=ov></div><main><img id=s alt="\(esc(d.name)) screen"><p id=msg>Starting…</p></main>
        <script>
        const udid = "\(d.udid)", s = document.getElementById('s'), msg = document.getElementById('msg'), st = document.getElementById('st');
        let frames = 0;
        function act(a, more) { window.webkit.messageHandlers.jmux.postMessage(Object.assign({type: 'sim', udid, action: a}, more || {})); }
        // Click and drag on the screen to touch it; type while the pane has focus.
        let down = false, last = 0;
        function at(e) { const r = s.getBoundingClientRect(); return {x: Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)), y: Math.min(1, Math.max(0, (e.clientY - r.top) / r.height))}; }
        s.addEventListener('pointerdown', e => { if (e.button !== 0) return; down = true; try { s.setPointerCapture(e.pointerId); } catch (_) {} act('touch', Object.assign({phase: 'down'}, at(e))); e.preventDefault(); });
        s.addEventListener('pointermove', e => { if (!down || e.timeStamp - last < 25) return; last = e.timeStamp; act('touch', Object.assign({phase: 'move'}, at(e))); });
        const lift = e => { if (!down) return; down = false; act('touch', Object.assign({phase: 'up'}, at(e))); };
        s.addEventListener('pointerup', lift); s.addEventListener('pointercancel', lift);
        const keyNames = {Enter: 'return', Backspace: 'delete', Tab: 'tab', Escape: 'escape', ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Delete: 'forwarddelete'};
        document.addEventListener('keydown', e => {
          if (e.metaKey || e.ctrlKey || !frames || e.isComposing) return;
          if (keyNames[e.key]) act('key', {key: keyNames[e.key]});
          else if (e.key.length === 1) act('text', {text: e.key});
          else return;
          e.preventDefault();
        });
        function show(src) { const i = new Image(); i.onload = () => { s.src = i.src; s.style.visibility = 'visible'; s.hidden = false; msg.textContent = ''; frames++; if (inspecting) act('inspect'); else draw(); }; i.src = src; }
        // Inspect: outline the app's elements over the screen; a click copies the command that taps one.
        const ov = document.getElementById('ov');
        let inspecting = false, els = [], pw = 1, ph = 1;
        function inspectToggle() { inspecting = !inspecting; document.getElementById('insp').classList.toggle('on', inspecting); if (inspecting) act('inspect'); draw(); }
        function inspect(list, w, h) { els = list; pw = w; ph = h; draw(); }
        function draw() {
          ov.textContent = '';
          if (!inspecting || s.hidden || !frames) return;
          const r = s.getBoundingClientRect();
          Object.assign(ov.style, {left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'});
          for (const e of els) {
            const [x, y, w, h] = e.frame, name = (e.label || e.id).replace(/\\s+/g, ' ').trim();
            if (!e.depth || !name || w <= 0 || h <= 0) continue;
            const b = document.createElement('div');
            b.className = 'el'; b.dataset.l = e.role + ' "' + name + '"';
            Object.assign(b.style, {left: x / pw * 100 + '%', top: y / ph * 100 + '%', width: w / pw * 100 + '%', height: h / ph * 100 + '%'});
            b.onclick = () => act('copytap', {label: name});
            ov.appendChild(b);
          }
        }
        window.addEventListener('resize', draw);
        function recording(on) { const r = document.getElementById('rec'); r.classList.toggle('on', on); r.textContent = on ? 'Stop' : 'Record'; }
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
    func simTick() {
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

    func simHID(_ udid: String) -> SimHID {
        if let h = simHIDs[udid] { return h }
        let h = SimHID(udid: udid)
        simHIDs[udid] = h
        return h
    }

    /// Input to a device, then a few quick frames so the pane keeps up with it.
    func simInput(_ udid: String, _ make: @escaping (CGSize) -> Result<[String], SimError>, done: @escaping (String) -> Void) {
        simHID(udid).run(make) { [weak self] r in
            self?.simPoke()
            done(r)
        }
    }

    /// The frontmost app's elements, and the screen size in points.
    func simUI(_ udid: String, done: @escaping (Result<(els: [SimElement], json: String, size: CGSize), SimError>) -> Void) {
        var size = CGSize(width: 1, height: 1)
        simHID(udid).run({ s in size = s; return .success(["ui"]) }) { r in
            guard let els = Sim.elements(r) else { return done(.failure(SimError(r.hasPrefix("error: ") ? String(r.dropFirst(7)) : "no accessibility tree"))) }
            done(.success((els, String(r.dropFirst(3)), size)))
        }
    }

    /// Tap the element a label names; done gets what was tapped, or why not.
    /// Tap by name. iOS drops a tap on something still moving (a sheet sliding up), so this waits until the
    /// element is in the same place on three reads in a row (a slow machine can make one step of an animation
    /// look still), for up to 2.5 seconds.
    func simTapLabel(_ udid: String, _ label: String, done: @escaping (Result<SimElement, SimError>) -> Void) {
        let deadline = Date().addingTimeInterval(2.5)
        var last: CGRect?, steady = 0
        func read() {
            simUI(udid) { [weak self] r in
                guard let self else { return }
                switch r {
                case .failure(let e): done(.failure(e))
                case .success(let ui):
                    guard let el = Sim.find(label, in: ui.els) else {
                        return done(.failure(SimError("nothing called \"\(label)\" on screen (\(Sim.tappable(ui.els)))\(Sim.closest(label, in: ui.els))")))
                    }
                    let still = last.map { abs($0.minX - el.frame.minX) < 1 && abs($0.minY - el.frame.minY) < 1 && abs($0.width - el.frame.width) < 1 } ?? false
                    steady = still ? steady + 1 : 0
                    if steady >= 2 || Date() >= deadline { return self.simTapAt(udid, el, size: ui.size, done: done) }
                    last = el.frame
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { read() }
                }
            }
        }
        read()
    }

    private func simTapAt(_ udid: String, _ el: SimElement, size: CGSize, done: @escaping (Result<SimElement, SimError>) -> Void) {
        let x = el.center.x / size.width, y = el.center.y / size.height
        guard x >= 0, x <= 1, y >= 0, y <= 1 else {
            return done(.failure(SimError("\(el.title) is off screen at \(el.at): swipe to it first")))
        }
        simInput(udid, { _ in .success(["tap \(Sim.f4(x)) \(Sim.f4(y))"]) }) { r in
            done(r.hasPrefix("error: ") ? .failure(SimError(String(r.dropFirst(7)))) : .success(el))
        }
    }

    /// Refresh sooner than the once-a-second timer for a moment after input.
    func simPoke() {
        guard Date().timeIntervalSince(Sim.pokedAt) > 0.3 else { return }
        Sim.pokedAt = Date()
        for t in [0.15, 0.4, 0.7, 1.1, 1.6, 2.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.simTick() }
        }
    }

    /// The page's buttons, and touches and keys from the pane.
    func simAction(_ action: String, udid: String, from p: Pane, body: [String: Any] = [:]) {
        let failed: (String) -> Void = { r in if r.hasPrefix("error: ") { p.view.flash(String(r.dropFirst(7))) } }
        flowSaw(udid, action, body)
        switch action {
        case "touch":
            guard let phase = body["phase"] as? String, ["down", "move", "up"].contains(phase),
                  let x = body["x"] as? Double, let y = body["y"] as? Double else { return }
            simInput(udid, { _ in .success(["\(phase) \(Sim.f4(x)) \(Sim.f4(y))"]) }, done: phase == "move" ? { _ in } : failed)
        case "text":
            guard let t = body["text"] as? String else { return }
            simInput(udid, { _ in Sim.typing(t) }, done: failed)
        case "key":
            guard let k = (body["key"] as? String).flatMap({ Sim.namedKeys[$0] }) else { return }
            simInput(udid, { _ in .success(["key \(k) 0"]) }, done: failed)
        case "home":
            simInput(udid, { _ in .success(["button home"]) }, done: failed)
        case "inspect":
            guard !simInspecting.contains(udid) else { return }
            simInspecting.insert(udid)
            simUI(udid) { [weak self] r in
                self?.simInspecting.remove(udid)
                switch r {
                case .failure(let e): p.view.flash(e.message)
                case .success(let ui):
                    p.view.browser?.evaluateJavaScript("inspect(\(ui.json), \(ui.size.width), \(ui.size.height))")
                }
            }
        case "copytap":
            guard let label = body["label"] as? String, !label.isEmpty else { return }
            let cmd = "jmux sim tap \"" + label.replacingOccurrences(of: "\"", with: "\\\"") + "\""
            let pb = Sim.pasteboard
            pb.clearContents()
            pb.setString(cmd, forType: .string)
            p.view.flash("Copied: \(cmd)")
            emit("sim-copy", pane: p, workspace: p.workspace, detail: cmd)
        case "shot":
            simShot(udid, to: nil) { path in
                guard !path.hasPrefix("error") else { p.view.flash("No screenshot: the simulator isn't running"); return }
                let pb = Sim.pasteboard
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
        case "record":
            guard flowRecs[udid] != nil else {
                flowRecord(udid)
                return p.view.flash("Recording: your taps and typing become a flow. Press Stop to save it.")
            }
            let folder = (flowFolder(udid) as NSString).deletingLastPathComponent
            flowStop(udid, to: nil) { [weak self] r in
                switch r {
                case .failure(let e): p.view.flash(e.message.prefix(1).uppercased() + e.message.dropFirst())
                case .success(let path):
                    let rel = path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : path
                    let cmd = "jmux flow run " + Flow.quote(rel)
                    let pb = Sim.pasteboard
                    pb.clearContents()
                    pb.setString(cmd, forType: .string)
                    p.view.flash("Saved \(rel) · copied: \(cmd)")
                    self?.emit("flow-saved", pane: p, workspace: p.workspace, detail: path)
                }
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

    /// `jmux sim …`: list | open [device] | device | shot [file] | tap | swipe | type | fill | key | button | ui | wait | size | url <url> | appearance [light|dark] | statusbar clean|reset | close
    func simCommand(_ f: [String], reply: @escaping (String) -> Void) {
        let sub = f.count > 1 ? f[1] : "list"
        let a = f.count > 2 ? f[2] : ""
        let ws = f.count > 3 ? workspaceFor(f[3]) : nil
        let extra = f.count > 4 ? f[4] : ""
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
            // A sim pane named by id (jmux test's device matrix runs one at a time): that device.
            if f.count > 3, let sp = st.simPanes.first(where: { $0.pane.id.uuidString == f[3] }) { return then(sp.udid) }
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
        case "audit": // what VoiceOver users and everyone else trip on, on this screen
            target { u in
                st.simUI(u) { r in
                    let ui: (els: [SimElement], json: String, size: CGSize)
                    switch r { case .failure(let e): return reply("error: \(e.message)"); case .success(let x): ui = x }
                    let tmp = NSTemporaryDirectory() + "jmux-audit-\(UUID().uuidString).png"
                    st.simShot(u, to: tmp) { shot in
                        DispatchQueue.global(qos: .userInitiated).async {
                            guard !shot.hasPrefix("error"), Match.pixels(tmp) != nil else {
                                try? FileManager.default.removeItem(atPath: tmp)
                                return DispatchQueue.main.async { reply("error: couldn't take a screenshot, so contrast wasn't checked (\(shot.hasPrefix("error: ") ? String(shot.dropFirst(7)) : "no picture"))") }
                            }
                            let issues = Audit.run(ui.els, screen: ui.size, png: tmp)
                            try? FileManager.default.removeItem(atPath: tmp)
                            let n = ui.els.filter { $0.depth > 0 && $0.shown }.count
                            let text: String
                            if n == 0 { text = "error: nothing on screen to check yet (is the app still launching?)" }
                            else if issues.isEmpty { text = "no issues on this screen (\(n) elements checked)" } else {
                                let kinds = [("label", "unlabeled"), ("size", "small"), ("contrast", "low contrast")]
                                    .compactMap { k, w in let c = issues.filter { $0.kind == k }.count; return c > 0 ? "\(c) \(w)" : nil }
                                text = "error: \(issues.count) issue\(issues.count == 1 ? "" : "s") on this screen (\(kinds.joined(separator: ", "))):\n" + issues.map { "  " + $0.text }.joined(separator: "\n")
                            }
                            DispatchQueue.main.async { reply(text) }
                        }
                    }
                }
            }
        case "relaunch": // relaunch [bundle id] [pane]: restart your app on the simulator (flow gen tries each path from the start)
            target { u in
                Sim.simctlAsync(["spawn", u, "launchctl", "list"]) { _, out, _ in
                    guard let bid = a.isEmpty ? Perf.apps(out).first(where: { !$0.bid.hasPrefix("com.apple.") })?.bid : a else {
                        return reply("error: no app of yours is running on this simulator (jmux sim run first)")
                    }
                    Sim.simctlAsync(["launch", "--terminate-running-process", u, bid]) { code, _, err in
                        reply(code == 0 ? "ok \(bid)" : "error: couldn't launch \(bid): \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
                    }
                }
            }
        case "perf": // perf <launch|memory|""> [pane] <budget \u{1F} runs \u{1F} bundle id>
            let o = extra.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard ["", "launch", "memory"].contains(a) else { return reply("error: sim perf measures launch or memory") }
            let runs = max(1, min(10, Int(o.count > 1 ? o[1] : "") ?? 3))
            target { u in self.simPerf(a, udid: u, budget: o.first ?? "", runs: runs, app: o.count > 2 ? o[2] : "", reply: reply) }
        case "net": // net <upstream \u{1F} port | stop | url> [pane]: the HTTP server the app talks to, its log in a pane
            let srv = MockServer.shared
            if a == "url" { return reply(srv.url ?? "") }
            if a == "stop" { srv.stop(); return reply("ok") }
            let p = a.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            let up = p.first.flatMap { $0.isEmpty ? nil : URL(string: $0.contains("://") ? $0 : "https://" + $0) }
            guard let port = UInt16(p.count > 1 && !p[1].isEmpty ? p[1] : "8765") else { return reply("error: --port takes a number up to 65535") }
            srv.logPath = st.supportDir.appendingPathComponent("net.log").path
            srv.start(port: port, upstream: up) { r in
                DispatchQueue.main.async {
                    switch r {
                    case .failure(let e): reply("error: \(e.message)")
                    case .success(let url):
                        guard let run = st.runPane("network", cwd: NSHomeDirectory()) else { return reply("listening on \(url)") }
                        if !run.fresh { run.pane.view.term.send(txt: "\u{3}") }
                        st.sendWhenReady(run.pane, "clear; tail -n 40 -F '\(srv.logPath)'\n")
                        let to = srv.upstreamURL.map { ", the rest go to \($0.absoluteString)" } ?? ""
                        reply("listening on \(url): mocked routes answer from their file\(to). Apps started with jmux sim run get it as JMUX_API. Requests show in pane \(run.pane.id)")
                    }
                }
            }
        case "mock": // mock <METHOD \u{1F} path \u{1F} file-or-json \u{1F} status | clear | list>
            let srv = MockServer.shared
            if a == "clear" { srv.clearMocks(); return reply("ok") }
            if a == "list" || a.isEmpty {
                let l = srv.list
                return reply(l.isEmpty ? "no mocks" : l.map { "\($0.method) \($0.path) → \($0.body.hasPrefix("/") ? ($0.body as NSString).lastPathComponent : $0.body) (\($0.status))" }.joined(separator: "\n"))
            }
            let p = a.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 3, !p[1].isEmpty, p[1].hasPrefix("/") else { return reply("error: mock <METHOD> </path> <file.json | '{...}'> [status]") }
            let method = p[0].uppercased(), status = Int(p.count > 3 ? p[3] : "") ?? 200
            guard ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "*"].contains(method) else { return reply("error: \(p[0]) isn't an HTTP method (GET, POST, PUT, PATCH, DELETE or * for any)") }
            guard FileManager.default.fileExists(atPath: p[2]) || p[2].hasPrefix("{") || p[2].hasPrefix("[") else { return reply("error: no file at \(p[2]) (or give the JSON itself, in quotes)") }
            guard (100...599).contains(status) else { return reply("error: status \(status) isn't an HTTP status") }
            srv.mock(.init(method: method, path: p[1], body: p[2], status: status))
            func done(_ url: String) { reply("\(method) \(p[1]) answers \(status) from \(p[2].hasPrefix("/") ? (p[2] as NSString).lastPathComponent : "that JSON") on \(url)") }
            if let url = srv.url { return done(url) }
            srv.logPath = st.supportDir.appendingPathComponent("net.log").path
            srv.start(port: 8765, upstream: nil) { r in DispatchQueue.main.async { if case .success(let u) = r { done(u) } else if case .failure(let e) = r { reply("error: \(e.message)") } } }
        case "crashes": // [minutes]: simulator app crashes in that long (default 60), with where they happened
            let mins = Double(a) ?? 60
            target { u in
                let cs = Crashes.recent(since: Date().addingTimeInterval(-mins * 60), udid: u)
                let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
                reply(cs.isEmpty ? "no app crashes on this simulator in the last \(Int(mins)) minutes"
                      : cs.map { "\(df.string(from: $0.when))  \($0.summary)\n          \($0.file)" }.joined(separator: "\n"))
            }
        case "log": // [process]: a pane streaming the log of the apps you installed (not the system's)
            target { u in
                guard let run = st.runPane("log", cwd: NSHomeDirectory()) else { return reply("error: no window for a log pane") }
                var pred = "processImagePath CONTAINS \"/Containers/Bundle/Application/\""
                if !a.isEmpty { pred += " AND process == \"\(a.replacingOccurrences(of: "\"", with: ""))\"" }
                let cmd = "'\(Sim.xcrun)' simctl spawn \(u) log stream --style compact --level debug --predicate '\(pred)'\n"
                if run.fresh { st.sendWhenReady(run.pane, cmd) } else { run.pane.view.term.send(txt: "\u{3}"); st.sendWhenReady(run.pane, cmd) }
                reply("streaming the log in pane \(run.pane.id)")
            }
        case "textsize": // default | large | huge | a simctl content size; nothing: what it is now
            target { u in
                guard !a.isEmpty else { return Sim.simctlAsync(["ui", u, "content_size"]) { _, o, _ in reply(o.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                let sizes = ["extra-small", "small", "medium", "large", "extra-large", "extra-extra-large", "extra-extra-extra-large",
                             "accessibility-medium", "accessibility-large", "accessibility-extra-large", "accessibility-extra-extra-large", "accessibility-extra-extra-extra-large"]
                let size = ["default": "large", "large": "extra-extra-extra-large", "huge": "accessibility-extra-extra-extra-large"][a] ?? a
                guard sizes.contains(size) else { return reply("error: sim textsize default|large|huge (or a size like accessibility-large)") }
                Sim.simctlAsync(["ui", u, "content_size", size]) { s, _, e in reply(s == 0 ? "ok" : "error: " + e.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        case "statusbar": // clean: 9:41, full bars and battery, for App Store screenshots; reset: back to live
            target { u in
                let args = a == "reset" ? ["status_bar", u, "clear"]
                    : ["status_bar", u, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
                       "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100"]
                guard a == "clean" || a == "reset" else { return reply("error: sim statusbar clean|reset") }
                Sim.simctlAsync(args) { s, _, e in reply(s == 0 ? "ok" : "error: " + e.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
        case "tap" where !a.isEmpty && !Sim.isPoint(a):
            target { u in
                st.simTapLabel(u, a) { r in
                    switch r {
                    case .success(let el): reply("tapped \(el.title) at \(el.at)")
                    case .failure(let e): reply("error: " + e.message)
                    }
                }
            }
        case "tap", "swipe":
            target { u in st.simInput(u, { Sim.gesture(sub, a, screen: $0) }, done: reply) }
        case "ui":
            target { u in
                st.simUI(u) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let ui): reply(a == "--json" ? ui.json : ui.els.filter(\.shown).map(\.line).joined(separator: "\n"))
                    }
                }
            }
        case "expect": // sim expect text <text> | value <label> <value> | count <label> <n>: a check, now
            let want = f.count > 5 ? f[5] : ""
            guard ["text", "value", "count"].contains(a), !extra.isEmpty else { return reply("error: sim expect text <text> | value <label> <value> | count <label> <n>") }
            target { u in
                st.simUI(u) { r in
                    guard case .success(let ui) = r else { if case .failure(let e) = r { reply("error: \(e.message)") }; return }
                    let norm = { (s: String) in Sim.oneLine(s).lowercased() }
                    let on = ui.els.filter { $0.depth > 0 && $0.shown }
                    switch a {
                    case "text":
                        let q = norm(extra)
                        reply(on.contains { norm($0.label).contains(q) || norm($0.value).contains(q) } ? "ok" : "error: expected \"\(extra)\" on screen (\(Sim.tappable(ui.els)))")
                    case "value":
                        guard let el = Sim.find(extra, in: ui.els) else { return reply("error: expected \"\(extra)\" on screen (\(Sim.tappable(ui.els)))") }
                        reply(el.value == want ? "ok" : "error: expected \(el.title) to be \"\(want)\", it's \"\(Sim.oneLine(el.value))\"")
                    default:
                        guard let n = Int(want) else { return reply("error: sim expect count <label> <n>") }
                        let c = on.filter { norm($0.label) == norm(extra) }.count
                        reply(c == n ? "ok" : "error: expected \(n) called \"\(extra)\", there \(c == 1 ? "is" : "are") \(c)")
                    }
                }
            }
        case "wait": // sim wait <label> [seconds] [gone]
            guard !a.isEmpty else { return reply("error: sim wait <label> [--timeout N] [--gone]") }
            let opts = extra.split(separator: " ")
            let secs = opts.first.flatMap { Double($0) } ?? 10
            let gone = opts.contains("gone")
            let deadline = Date().addingTimeInterval(secs)
            target { u in
                func poll() {
                    st.simUI(u) { r in
                        var why = ""
                        switch r {
                        case .success(let ui):
                            let el = Sim.find(a, in: ui.els)
                            if gone, el == nil { return reply("gone") }
                            if !gone, let el { return reply("found \(el.title) at \(el.at)") }
                            why = gone ? "\"\(a)\" still on screen" : "nothing called \"\(a)\" (\(Sim.tappable(ui.els)))\(Sim.closest(a, in: ui.els))"
                        case .failure(let e): why = e.message
                        }
                        guard Date() < deadline else { return reply("error: after \(Int(secs))s, \(why)") }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { poll() }
                    }
                }
                poll()
            }
        case "fill": // sim fill <label> <text>: tap it, select what's there, type over it
            let text = extra.replacingOccurrences(of: "\u{1E}", with: "\t").replacingOccurrences(of: "\u{1F}", with: "\n")
            guard !a.isEmpty else { return reply("error: sim fill <label> <text>") }
            if case .failure(let e) = Sim.typing(text) { return reply("error: " + e.message) }
            target { u in
                st.simTapLabel(u, a) { r in
                    switch r {
                    case .failure(let e): reply("error: " + e.message)
                    case .success(let el):
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            st.simInput(u, { _ in Sim.typing(text).map { ["key 4 2"] + $0 } }) { r in
                                reply(r.hasPrefix("error: ") ? r : "filled \(el.title)")
                            }
                        }
                    }
                }
            }
        case "type":
            guard !a.isEmpty else { return reply("error: sim type <text>") }
            target { u in st.simInput(u, { _ in Sim.typing(a) }, done: reply) }
        case "key":
            let names = Sim.namedKeys.keys.sorted().joined(separator: ", ")
            guard let k = Sim.namedKeys[a.lowercased()] else { return reply("error: sim key <name>: \(names)") }
            target { u in st.simInput(u, { _ in .success(["key \(k) 0"]) }, done: reply) }
        case "button":
            guard ["home", "lock", "side", "siri"].contains(a) else { return reply("error: sim button home|lock|side|siri") }
            target { u in st.simInput(u, { _ in .success(["button \(a)"]) }, done: reply) }
        case "size":
            target { u in
                st.simHID(u).size { r in
                    switch r {
                    case .success(let p): reply("\(Int(p.width.rounded()))x\(Int(p.height.rounded())) points")
                    case .failure(let e): reply("error: " + e.message)
                    }
                }
            }
        case "match": // sim match <file.png> ["--tolerance N% --update --all"]
            guard !a.isEmpty else { return reply("error: sim match <file.png> [--tolerance 1%] [--update] [--all]") }
            let tmp = Match.scratch(st)
            target { u in
                st.simShot(u, to: tmp) { path in
                    guard !path.hasPrefix("error") else { return reply(path) }
                    Match.checkAsync(now: path, baseline: a, Match.Options(extra), skipTop: 0.07, done: reply)
                }
            }
        case "close":
            let w = ws ?? st.selected
            guard let p = st.simPanes.first(where: { $0.pane.workspace === w })?.pane, let w else { return reply("error: no simulator pane") }
            w.focused = p
            st.closePane(p)
            reply("ok")
        default:
            reply("error: sim list | open [device] | run [--scheme S] [dir] | shot [file] | match <file.png> | tap X Y | tap <label> | swipe X1 Y1 X2 Y2 | type <text> | fill <label> <text> | key <name> | button home | ui | wait <label> | size | url <url> | appearance [light|dark] | statusbar clean|reset | close")
        }
    }

    /// A workspace by pane or workspace id (what the CLI sends as $JMUX_PANE_ID).
    func workspaceFor(_ id: String) -> Workspace? {
        guard !id.isEmpty else { return nil }
        return state.workspaces.first { $0.id.uuidString == id || $0.panes.contains { $0.id.uuidString == id } }
            ?? Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
    }
}
