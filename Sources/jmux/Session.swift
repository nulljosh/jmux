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
    }

    /// `detach = true` in the config: shells live in jmuxd and outlast the app.
    static var detach: Bool { ConfigFile.value("detach") == "true" }

    /// jmuxd sessions alive right now (read once at restore).
    static var liveSessions: Set<String> = []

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

    func restore() {
        if Self.detach { Self.liveSessions = Self.jmuxdList() }
        var sel = 0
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
        if workspaces.isEmpty { newWorkspace(cwd: Home.path, select: false) }
        select(workspaces[min(max(sel, 0), workspaces.count - 1)])
    }
}
