import Foundation

/// An idle agent can hold hundreds of megabytes while it waits for you. Hibernating quits it and remembers how
/// to bring it back; waking runs that command, and the agent picks its session up where it left off.
extension AppState {
    /// Why a pane's agent can't hibernate, or nil when it can.
    func cantHibernate(_ p: Pane) -> String? {
        if p.asleep != nil { return "already asleep" }
        guard let a = p.agent else { return "no agent in that pane" }
        guard a == .idle else { return "the agent is \(a.rawValue)" }
        guard let r = p.resumeCommand, !r.isEmpty else { return "nothing says how to resume it (jmux hooks setup does for Claude Code; jmux resume \"<command>\" for others)" }
        guard p.shellPid > 0 else { return "no shell in that pane" }
        return nil
    }

    func hibernate(_ p: Pane) -> String {
        if let why = cantHibernate(p) { return "error: " + why }
        let kids = Self.children(of: p.shellPid)
        guard !kids.isEmpty else { return "error: nothing is running in that pane" }
        p.asleep = p.resumeCommand
        // The agent gets to save and leave on its own terms; the shell it ran in stays.
        kids.forEach { kill($0, SIGTERM) }
        setAgent(nil, pane: p)
        setStatus("Asleep", progress: nil, pane: p)
        save()
        return "ok"
    }

    func wake(_ p: Pane) -> String {
        guard let cmd = p.asleep else { return "error: that pane isn't asleep" }
        p.asleep = nil
        p.resumeCommand = cmd
        setStatus("", progress: nil, pane: p)
        p.view.term.send(txt: cmd + "\r")
        save()
        return "ok"
    }

    static func children(of pid: pid_t) -> [pid_t] {
        (run("/bin/ps", ["-axo", "pid=,ppid="]) ?? "").split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ").compactMap { pid_t($0) }
            return f.count == 2 && f[1] == pid ? f[0] : nil
        }
    }

    /// `hibernate-after = 30`: minutes an agent may sit idle, out of sight, before it goes to sleep. Off by default.
    func hibernateIdle(now: Date = Date()) {
        guard let m = ConfigFile.value("hibernate-after").flatMap(Double.init), m > 0 else { return }
        for ws in workspaces where ws !== selected {
            for p in ws.panes {
                guard let since = p.idleSince, now.timeIntervalSince(since) >= m * 60, cantHibernate(p) == nil else { continue }
                _ = hibernate(p)
            }
        }
    }
}
