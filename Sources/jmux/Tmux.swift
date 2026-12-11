import AppKit

/// Enough of tmux for tools that drive it, Claude Code's agent teams first: with `tmux = true` each pane
/// gets $TMUX and $TMUX_PANE plus a `tmux` on its PATH that forwards here. Teammates then open as
/// native jmux splits instead of needing a real tmux. tmux windows are jmux workspaces.
extension AppState {
    struct TmuxResult { var out = ""; var ok = true }

    static var tmuxShim: Bool { ConfigFile.value("tmux") == "true" }

    func tmux(_ argv: [String], caller: String) -> TmuxResult {
        // Commands can be chained with a lone ";" (or "\;"), like tmux.
        var results: [String] = []
        var cmd: [String] = []
        for a in argv + [";"] {
            if a == ";" || a == "\\;" {
                guard !cmd.isEmpty else { continue }
                let r = tmuxOne(cmd, caller: caller)
                if !r.ok { return r }
                if !r.out.isEmpty { results.append(r.out) }
                cmd = []
            } else { cmd.append(a) }
        }
        return TmuxResult(out: results.joined(separator: "\n"))
    }

    private func fail(_ s: String) -> TmuxResult { TmuxResult(out: s, ok: false) }

    private func tmuxOne(_ argv: [String], caller: String) -> TmuxResult {
        var a = argv
        // Global flags before the command.
        while let f = a.first, f.hasPrefix("-") {
            if f == "-V" { return TmuxResult(out: "tmux 3.4") }
            a.removeFirst()
            if ["-L", "-S", "-f", "-c", "-T"].contains(f), !a.isEmpty { a.removeFirst() }
        }
        guard let name = a.first else { return TmuxResult() }
        let (flags, rest) = Self.tmuxFlags(Array(a.dropFirst()), valued: Self.tmuxValued[name] ?? "t")
        let me = pane(tmux: caller) ?? selected?.focused
        let target: Pane?
        if let t = flags["t"], !["new-session", "new", "has-session", "has", "kill-session", "new-window", "neww"].contains(name) {
            guard let p = pane(tmux: t, near: me) else { return fail("can't find pane: \(t)") }
            target = p
        } else { target = me }

        switch name {
        case "display-message", "display", "displayp":
            guard flags["p"] != nil else { return TmuxResult() }
            guard let p = target else { return fail("can't find pane") }
            return TmuxResult(out: format(rest.first ?? flags["F"] ?? "", p))

        case "list-panes", "lsp":
            let fmt = flags["F"] ?? "#{pane_index}: [#{pane_width}x#{pane_height}] #{pane_id}#{?pane_active, (active),}"
            let panes = flags["a"] != nil || flags["s"] != nil ? workspaces.flatMap(\.panes) : (target?.workspace?.panes ?? [])
            return TmuxResult(out: panes.map { format(fmt, $0) }.joined(separator: "\n"))

        case "list-windows", "lsw":
            let fmt = flags["F"] ?? "#{window_index}: #{window_name} (#{window_panes} panes)"
            return TmuxResult(out: workspaces.map { format(fmt, $0.focused) }.joined(separator: "\n"))

        case "list-sessions", "ls":
            return TmuxResult(out: flags["F"].map { format($0, me ?? selected!.focused) } ?? "jmux: \(workspaces.count) windows (attached)")

        case "has-session", "has":
            let t = flags["t"] ?? "jmux"
            return t.hasPrefix("jmux") || workspaces.contains { $0.displayName == t } ? TmuxResult() : fail("can't find session: \(t)")

        case "split-window", "splitw":
            guard let t = target, t.workspace != nil else { return fail("can't find pane") }
            // tmux -h puts the new pane beside (left/right); -v (default) below.
            let p = splitPane(t, vertical: flags["h"] == nil, cwd: flags["c"], focus: flags["d"] == nil)
            let run = Self.envPrefix(flags["e"]) + rest.joined(separator: " ")
            if !run.isEmpty { p.view.term.send(txt: run + "\r") }
            return TmuxResult(out: flags["P"] != nil ? format(flags["F"] ?? "#{session_name}:#{window_index}.#{pane_index}", p) : "")

        case "new-window", "neww", "new-session", "new":
            let run = Self.envPrefix(flags["e"]) + rest.joined(separator: " ")
            let ws = newWorkspace(cwd: flags["c"] ?? me?.cwd, name: flags["n"] ?? flags["s"], command: run.isEmpty ? nil : run,
                                  select: flags["d"] == nil)
            return TmuxResult(out: flags["P"] != nil ? format(flags["F"] ?? "#{session_name}:#{window_index}", ws.focused) : "")

        case "send-keys", "send":
            guard let p = target else { return fail("can't find pane") }
            let text = flags["l"] != nil ? rest.joined(separator: " ") : rest.map(Self.tmuxKey).joined()
            p.view.term.send(txt: text)
            return TmuxResult()

        case "capture-pane", "capturep":
            guard let p = target else { return fail("can't find pane") }
            return TmuxResult(out: flags["p"] != nil ? (p.recentText(lines: abs(Int(flags["S"] ?? "") ?? 0) + p.view.term.getTerminal().rows) ?? "") : "")

        case "respawn-pane", "respawnp":
            // There's always a shell under a jmux pane, so "run this instead" becomes: stop what's running, type it.
            guard let p = target else { return fail("can't find pane") }
            let kill = flags["k"] != nil
            if kill { p.view.term.send(txt: "\u{3}") }
            let cd = flags["c"].map { "cd " + Self.shq($0) + " && " } ?? ""
            let run = Self.envPrefix(flags["e"]) + rest.joined(separator: " ")
            if !run.isEmpty || !cd.isEmpty {
                // bash drops whatever was typed ahead when the Ctrl-C lands, so give it a moment to draw a fresh prompt.
                DispatchQueue.main.asyncAfter(deadline: .now() + (kill ? 0.3 : 0)) { [weak p] in p?.view.term.send(txt: cd + run + "\r") }
            }
            return TmuxResult()

        case "kill-pane", "killp":
            guard let p = target else { return fail("can't find pane") }
            closePane(p)
            return TmuxResult()

        case "kill-window", "killw":
            guard let ws = target?.workspace else { return fail("can't find window") }
            closeWorkspace(ws, record: false)
            return TmuxResult()

        case "select-pane", "selectp":
            guard let p = target, let ws = p.workspace else { return fail("can't find pane") }
            if let title = flags["T"] { p.name = title.isEmpty ? nil : title; refreshRings(ws) }
            if flags["T"] == nil, flags["P"] == nil, flags["e"] == nil, flags["d"] == nil {
                ws.focused = p
                if selected === ws { focus(p) }
            }
            objectWillChange.send()
            return TmuxResult()

        case "select-window", "selectw":
            if let ws = target?.workspace { select(ws) }
            return TmuxResult()

        case "rename-window", "renamew":
            if let ws = target?.workspace, let n = rest.first { ws.customName = n; ws.objectWillChange.send(); save(); objectWillChange.send() }
            return TmuxResult()

        case "show-options", "show", "show-window-options", "showw":
            // Only what callers ask for in practice; the rest reads as unset.
            if rest.first == "default-shell" { return TmuxResult(out: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh") }
            return TmuxResult()

        case "resize-pane", "resizep", "select-layout", "selectl", "set-option", "set", "set-window-option", "setw",
             "set-hook", "refresh-client", "refresh", "source-file", "source",
             "break-pane", "breakp", "join-pane", "joinp", "swap-pane", "swapp", "set-environment", "setenv",
             "kill-session", "kill-server", "attach-session", "attach", "switch-client", "switchc", "bind-key", "bind",
             "unbind-key", "unbind", "start-server", "start", "wait-for", "wait":
            // Layout and styling are jmux's to decide; accepted so scripts carry on.
            return TmuxResult()

        default:
            return fail("unknown command: \(name)")
        }
    }

    /// Which flags take a value, per command (tmux reuses letters: -p is "print" in one, "percent" in another).
    static let tmuxValued: [String: String] = {
        var m: [String: String] = [:]
        for (names, v) in [
            (["display-message", "display", "displayp"], "tFc"),
            (["list-panes", "lsp", "list-windows", "lsw", "list-sessions", "ls"], "tF"),
            (["split-window", "splitw"], "tlpcFe"),
            (["new-window", "neww"], "tncFe"),
            (["new-session", "new"], "tsncFxyeX"),
            (["send-keys", "send"], "tN"),
            (["capture-pane", "capturep"], "tSEb"),
            (["select-pane", "selectp"], "tTP"),
            (["respawn-pane", "respawnp"], "tce"),
            (["resize-pane", "resizep"], "txy"),
            (["show-options", "show", "show-window-options", "showw", "set-option", "set", "set-window-option", "setw"], "t"),
        ] { for n in names { m[n] = v } }
        return m
    }()

    /// Parse tmux-style flags: single letters, bundled (-dP), and the ones in `valued` take a value.
    static func tmuxFlags(_ a: [String], valued: String) -> ([String: String], [String]) {
        var flags: [String: String] = [:]
        var i = 0
        while i < a.count, a[i].hasPrefix("-"), a[i].count > 1, a[i] != "--" {
            var letters = Array(a[i].dropFirst())
            while !letters.isEmpty {
                let c = String(letters.removeFirst())
                if valued.contains(c) {
                    var v: String?
                    if !letters.isEmpty { v = String(letters); letters = [] }
                    else if i + 1 < a.count { i += 1; v = a[i] }
                    // -e K=V can repeat; keep them all, one per line.
                    if let v { flags[c] = c == "e" ? [flags[c], v].compactMap { $0 }.joined(separator: "\n") : v }
                } else { flags[c] = "" }
            }
            i += 1
        }
        if i < a.count, a[i] == "--" { i += 1 }
        return (flags, Array(a[i...]))
    }

    /// "export K='V'; " for each -e K=V.
    static func envPrefix(_ e: String?) -> String {
        guard let e, !e.isEmpty else { return "" }
        return e.split(separator: "\n").compactMap { kv -> String? in
            guard let eq = kv.firstIndex(of: "="), kv[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            return "export \(String(kv[..<eq]))=\(shq(String(kv[kv.index(after: eq)...]))); "
        }.joined()
    }

    static func shq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// send-keys names to bytes; anything else is literal text.
    static func tmuxKey(_ k: String) -> String {
        switch k {
        case "Enter", "C-m", "KPEnter": return "\r"
        case "Escape", "C-[": return "\u{1b}"
        case "Tab", "C-i": return "\t"
        case "BSpace": return "\u{7f}"
        case "Space": return " "
        case "Up": return "\u{1b}[A"
        case "Down": return "\u{1b}[B"
        case "Right": return "\u{1b}[C"
        case "Left": return "\u{1b}[D"
        case "Home": return "\u{1b}[H"
        case "End": return "\u{1b}[F"
        default:
            if k.count == 3, k.hasPrefix("C-"), let c = k.last?.lowercased().first, let v = c.asciiValue, v >= 97, v <= 122 {
                return String(UnicodeScalar(v - 96))
            }
            return k
        }
    }

    /// %N pane ids, @N window ids, "session:window.pane", or a window index.
    func pane(tmux t: String, near me: Pane? = nil) -> Pane? {
        let all = workspaces.flatMap(\.panes)
        if t.hasPrefix("%") { return Int(t.dropFirst()).flatMap { n in all.first { $0.num == n } } }
        var s = Substring(t)
        if let colon = s.firstIndex(of: ":") { s = s[s.index(after: colon)...] }
        if s.isEmpty { return me }
        let parts = s.split(separator: ".", maxSplits: 1)
        let win = parts.first.map(String.init) ?? ""
        let ws: Workspace?
        if win.hasPrefix("@") { ws = Int(win.dropFirst()).flatMap { n in workspaces.first { $0.num == n } } }
        else if let i = Int(win) { ws = workspaces.indices.contains(i - 1) ? workspaces[i - 1] : nil }
        else if win.isEmpty { ws = me?.workspace }
        else { ws = workspaces.first { $0.displayName == win } }
        guard let ws else { return nil }
        if parts.count > 1 {
            let ps = String(parts[1])
            if ps.hasPrefix("%") { return pane(tmux: ps) }
            return Int(ps).flatMap { ws.panes.indices.contains($0) ? ws.panes[$0] : nil }
        }
        return ws.focused
    }

    /// tmux's #{name} formats, the common ones; #{?cond,a,b} for the flags among them.
    func format(_ f: String, _ p: Pane) -> String {
        let ws = p.workspace
        let wsIndex = ws.flatMap { w in workspaces.firstIndex { $0 === w } }.map { $0 + 1 } ?? 0
        let term = p.view.term.getTerminal()
        func value(_ k: String) -> String {
            switch k {
            case "pane_id": return "%\(p.num)"
            case "pane_index": return String(ws?.panes.firstIndex { $0 === p } ?? 0)
            case "pane_active": return ws?.focused === p ? "1" : "0"
            case "pane_title": return p.name ?? p.title
            case "pane_current_path": return p.cwd
            case "pane_current_command": return p.title.split(separator: " ").first.map(String.init) ?? (ProcessInfo.processInfo.environment["SHELL"].map { ($0 as NSString).lastPathComponent } ?? "zsh")
            case "pane_pid": return String(p.shellPid)
            case "pane_width": return String(term.cols)
            case "pane_height": return String(term.rows)
            case "pane_dead": return "0"
            case "window_id": return "@\(ws?.num ?? 0)"
            case "window_index": return String(wsIndex)
            case "window_name": return ws?.displayName ?? ""
            case "window_panes": return String(ws?.panes.count ?? 0)
            case "window_active": return selected === ws ? "1" : "0"
            case "window_width": return String(term.cols)
            case "window_height": return String(term.rows)
            case "session_name": return "jmux"
            case "session_id": return "$0"
            case "session_windows": return String(workspaces.count)
            default: return ""
            }
        }
        var out = "", i = f.startIndex
        while i < f.endIndex {
            if f[i...].hasPrefix("#{"), let close = f[i...].firstIndex(of: "}") {
                let key = String(f[f.index(i, offsetBy: 2)..<close])
                if key.hasPrefix("?") {
                    // #{?flag,yes,no}: no nesting needed for the flags we have.
                    let parts = key.dropFirst().split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                    let on = !["", "0"].contains(value(parts.first ?? ""))
                    out += on ? (parts.count > 1 ? parts[1] : "") : (parts.count > 2 ? parts[2] : "")
                } else { out += value(key) }
                i = f.index(after: close)
            } else if f[i...].hasPrefix("#D") { out += "%\(p.num)"; i = f.index(i, offsetBy: 2) }
            else if f[i...].hasPrefix("#S") { out += "jmux"; i = f.index(i, offsetBy: 2) }
            else if f[i...].hasPrefix("#I") { out += String(wsIndex); i = f.index(i, offsetBy: 2) }
            else if f[i...].hasPrefix("#P") { out += value("pane_index"); i = f.index(i, offsetBy: 2) }
            else { out.append(f[i]); i = f.index(after: i) }
        }
        return out
    }

    /// Split a given pane (not just the focused one), in any workspace.
    @discardableResult
    func splitPane(_ t: Pane, vertical: Bool, cwd: String? = nil, focus: Bool = true) -> Pane {
        let ws = t.workspace!
        let p = Pane(cwd: cwd ?? t.cwd)
        p.workspace = ws
        wire(p)
        ws.zoomed = nil
        ws.root.split(t, with: p, vertical: vertical)
        if focus { ws.focused = p }
        if selected === ws { onLayoutChange?(); self.focus(ws.focused) }
        save()
        objectWillChange.send()
        return p
    }
}
