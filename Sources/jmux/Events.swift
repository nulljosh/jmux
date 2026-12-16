import Foundation

/// What happened in jmux, in order: the feed behind `jmux events` and the config's `on-<event>` commands.
/// Main thread only, like the rest of AppState.
final class EventLog {
    struct Event {
        let seq: Int
        let type: String
        let workspace: String
        let pane: String
        let detail: String
        /// seq, type, workspace name, pane id, detail; tabs and newlines in the detail become spaces.
        var line: String { "\(seq)\t\(type)\t\(workspace)\t\(pane)\t\(detail)" }
    }

    static let types = ["working", "blocked", "idle", "off", "notify", "workspace-new", "workspace-close", "exit", "run", "schedule-run", "schedule-skipped", "schedule-missed"]
    private(set) var events: [Event] = []
    private(set) var head = 0
    private var waiters: [Int: (since: Int, reply: (String) -> Void)] = [:]
    private var nextWaiter = 0

    func append(type: String, workspace: String, pane: String, detail: String) -> Event {
        head += 1
        let clean = { (s: String) in s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let e = Event(seq: head, type: type, workspace: clean(workspace), pane: pane, detail: clean(detail))
        events.append(e)
        if events.count > 1000 { events.removeFirst(events.count - 1000) }
        let ready = waiters.values
        waiters = [:]
        for w in ready { w.reply(after(w.since)) }
        return e
    }

    func after(_ since: Int) -> String {
        events.filter { $0.seq > since }.map(\.line).joined(separator: "\n")
    }

    /// Reply now if anything is newer than `since`; otherwise when the next event lands, or with "" after `seconds`.
    /// A `since` past the head is from before jmux restarted: start over from the beginning.
    func wait(since asked: Int, seconds: Double, reply: @escaping (String) -> Void) {
        let since = asked > head ? 0 : asked
        let now = after(since)
        guard now.isEmpty, seconds > 0 else { return reply(now) }
        nextWaiter += 1
        let id = nextWaiter
        waiters[id] = (since, reply)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.waiters.removeValue(forKey: id) != nil { reply("") }
        }
    }
}

extension AppState {
    /// Record an event, wake `jmux events` listeners and run the config's `on-<type>` command, if any.
    func emit(_ type: String, pane p: Pane? = nil, workspace: Workspace? = nil, detail: String = "") {
        let ws = workspace ?? p?.workspace
        let e = eventLog.append(type: type, workspace: ws?.displayName ?? "", pane: p?.id.uuidString ?? "", detail: detail)
        runAutomation(e, workspaceID: ws?.id.uuidString ?? "")
    }

    /// `on-blocked = say "an agent needs you"` and friends: a shell command, with the event in its environment and
    /// JMUX_PANE_ID set, so `jmux` commands inside it act on that pane.
    private func runAutomation(_ e: EventLog.Event, workspaceID: String) {
        guard let cmd = ConfigFile.value("on-\(e.type)"), !cmd.isEmpty else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", cmd]
        var env = ProcessInfo.processInfo.environment
        let binDir = Bundle.main.resourceURL?.appendingPathComponent("bin").path ?? ""
        env["PATH"] = "\(binDir):\(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")"
        env["JMUX_SOCKET"] = socketPath
        env["JMUX_EVENT"] = e.type
        env["JMUX_PANE_ID"] = e.pane
        env["JMUX_WORKSPACE_ID"] = workspaceID
        env["JMUX_WORKSPACE"] = e.workspace
        env["JMUX_DETAIL"] = e.detail
        proc.environment = env
        proc.currentDirectoryURL = URL(fileURLWithPath: Home.path)
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { NSLog("jmux on-\(e.type): \(error)") }
    }
}

// MARK: project commands (jmux.json)

extension AppState {
    /// The nearest jmux.json at or above `dir`: {"commands": {"Dev server": "npm run dev"}} or
    /// {"commands": [{"name": "Dev server", "command": "npm run dev"}]} (a list keeps its order; an object sorts by name).
    func projectCommands(from dir: String?) -> (root: String, commands: [(name: String, command: String)])? {
        guard let dir, dir.hasPrefix("/") else { return nil }
        var path = (dir as NSString).standardizingPath
        // Up to 40 levels, stopping at /: URL's deletingLastPathComponent turns "/" into "/..", which never ends.
        for _ in 0..<40 {
            let url = URL(fileURLWithPath: path)
            if let d = try? Data(contentsOf: url.appendingPathComponent("jmux.json")),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                var list: [(String, String)] = []
                if let m = o["commands"] as? [String: String] {
                    list = m.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
                } else if let a = o["commands"] as? [[String: Any]] {
                    list = a.compactMap { e in (e["name"] as? String).flatMap { n in (e["command"] as? String).map { (n, $0) } } }
                }
                return (url.path, list.filter { !$0.0.isEmpty && !$0.1.isEmpty })
            }
            if path == "/" { return nil }
            path = (path as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Run one in a new pane to the right, in the project's folder, named after the command.
    @discardableResult
    func runProjectCommand(_ name: String) -> String {
        guard let ws = selected, let pc = projectCommands(from: ws.focused.cwd) else { return "error: no jmux.json here or above" }
        let key = name.lowercased()
        guard let c = pc.commands.first(where: { $0.name.lowercased() == key }) ?? pc.commands.first(where: { $0.name.lowercased().hasPrefix(key) })
        else { return "error: no command \(name) in \(pc.root)/jmux.json" }
        split(vertical: false, cwd: pc.root)
        let p = ws.focused
        p.name = c.name
        p.view.term.send(txt: c.command + "\r")
        emit("run", pane: p, detail: c.command)
        return "ok"
    }
}
