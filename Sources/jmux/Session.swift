import AppKit
import SwiftTerm
import UserNotifications

/// Saving and restoring the whole session.
extension AppState {
    // MARK: persistence — full layout, cwd per pane, names, selection

    func save(full: Bool = false) {
        let kept = workspaces.filter { !$0.quick }
        guard !kept.isEmpty else { return }
        let list: [[String: Any]] = kept.map { ws in
            ["name": ws.customName ?? "", "auto": ws.autoName ?? "", "pinned": ws.pinned, "color": ws.color ?? "", "group": ws.group ?? "",
             "layout": ws.root.dict(full: full),
             "focus": ws.panes.firstIndex { $0 === ws.focused } ?? 0]
        }
        let sel = selected.flatMap { s in kept.firstIndex { $0 === s } } ?? 0
        let obj: [String: Any] = ["version": 1, "selected": sel, "workspaces": list]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? data.write(to: sessionURL, options: .atomic)
        }
        saveTasks()
    }

    /// `detach = true` in the config: shells live in jmuxd and outlast the app.
    static var detach: Bool { ConfigFile.value("detach") == "true" }

    /// jmuxd sessions alive right now (read once at restore).
    static var liveSessions: Set<String> = []

    static func isJmuxdChild(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        var name = [CChar](repeating: 0, count: 64)
        proc_name(Int32(info.pbi_ppid), &name, UInt32(name.count))
        return String(cString: name) == "jmuxd"
    }

    static func jmuxdList() -> Set<String> {
        guard let d = PaneView.jmuxd else { return [] }
        let out = run(d, ["list"]) ?? ""
        return Set(out.split(separator: "\n").compactMap { $0.split(separator: "\t").first.map(String.init) })
    }

    /// End a pane's jmuxd session (closing a pane, as opposed to quitting the app).
    func killSession(_ p: Pane) {
        guard Self.detach, p.url == nil, let d = PaneView.jmuxd else { return }
        let id = p.sessionID
        DispatchQueue.global().async { _ = Self.run(d, ["kill", id]) }
    }

    static let welcome = """
    \u{1b}[1mWelcome to jmux.\u{1b}[0m

      claude            start an agent here. codex, gemini and others work too
      jmux hooks setup  lets jmux show when an agent works, waits on you or is done
      jmux doctor       checks your setup and says how to fix it

      ⌘N  new workspace     ⌘D  split     ⇧⌘P  find any command


    """

    func restore() {
        if Self.detach { Self.liveSessions = Self.jmuxdList() }
        var sel = 0
        // Keep a copy of a file we cannot read, so the next save cannot destroy it.
        if let data = try? Data(contentsOf: sessionURL), (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] == nil {
            try? FileManager.default.copyItem(at: sessionURL, to: sessionURL.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        }
        if let data = try? Data(contentsOf: sessionURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            sel = obj["selected"] as? Int ?? 0
            for item in obj["workspaces"] as? [[String: Any]] ?? [] {
                guard let layout = item["layout"] as? [String: Any], let root = Node.from(layout) else { continue }
                let n = item["name"] as? String ?? ""
                let ws = newWorkspace(name: n.isEmpty ? nil : n, root: root, select: false)
                if let a = item["auto"] as? String, !a.isEmpty { ws.autoName = a }
                ws.pinned = item["pinned"] as? Bool ?? false
                if let c = item["color"] as? String, !c.isEmpty { ws.color = c }
                if let g = item["group"] as? String, !g.isEmpty { ws.group = g }
                let f = item["focus"] as? Int ?? 0
                if ws.panes.indices.contains(f) { ws.focused = ws.panes[f] }
            }
        } else if !Self.qa, let legacy = UserDefaults.standard.array(forKey: "workspaces") as? [[String: String]] {
            for item in legacy {
                var cwd = item["cwd"] ?? Home.path
                if !FileManager.default.fileExists(atPath: cwd) { cwd = Home.path }
                let n = item["name"] ?? ""
                newWorkspace(cwd: cwd, name: n.isEmpty ? nil : n, select: false)
            }
        }
        if workspaces.isEmpty {
            // The very first launch: a few lines above the prompt, once.
            let first = !FileManager.default.fileExists(atPath: sessionURL.path) && (!Self.qa || ProcessInfo.processInfo.environment["JMUX_WELCOME"] != nil)
            let p = Pane(cwd: Home.path)
            p.welcome = first
            newWorkspace(cwd: Home.path, root: Node(pane: p), select: false)
        }
        select(workspaces[min(max(sel, 0), workspaces.count - 1)])
        restoreTasks()
        restoreShips()
    }
}
