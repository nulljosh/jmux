import AppKit
import SwiftTerm
import UserNotifications

/// Agent state, messages and notifications: who needs you, and answering them.
extension AppState {
    // MARK: notifications

    func isLooking(at p: Pane) -> Bool {
        NSApp.isActive && selected === p.workspace && p.workspace?.focused === p && p.view.window?.isKeyWindow == true
    }

    /// Set (or clear, with nil) the agent state of a pane and repaint its row and header.
    func setAgent(_ s: AgentState?, pane p: Pane) {
        if s == .blocked { p.ask = UUID().uuidString; alertPhone(p) } else { p.ask = nil }
        guard p.agent != s else { return }
        p.agent = s
        p.agentSince = s == nil ? nil : Date()
        if s != nil { p.asleep = nil }
        updateKeepAwake()
        taskAgentChanged(p, s)
        planAgentChanged(p, s)
        shipAgentChanged(p, s)
        emit(s?.rawValue ?? "off", pane: p, detail: s == .blocked ? (p.workspace?.lastNote?.body ?? "") : (p.status ?? ""))
        if s == nil || s == .working { p.event = nil }  // a new turn: what it asked before is answered
        if s == nil { p.status = nil; p.progress = nil; p.resumeCommand = nil }
        if s == .working { addMark(p) }
        if let ws = p.workspace { ws.objectWillChange.send(); refreshRings(ws) }
        // A turn just ended: the branch star and the files it shares with another worktree may have changed.
        if s == .idle || s == .blocked, let ws = p.workspace { refreshBranch(ws) }
        objectWillChange.send()
    }

    /// "now", "4m", "2h", "3d": how long a pane has been in its state.
    static func age(_ seconds: Double) -> String {
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86400))d"
        }
    }

    /// The last thing a pane's agent reported, for telling a permission prompt from a long build.
    /// Not the pane's newest note: a command finishing in the shell makes those too.
    func lastEvent(_ p: Pane) -> String { (p.event ?? p.status ?? "").replacingOccurrences(of: "\n", with: " ") }

    /// Every agent, the ones that need you first and the longest wait on top.
    var agentsByUrgency: [Pane] {
        let order: [AgentState: Int] = [.blocked: 0, .idle: 1, .working: 2]
        return workspaces.flatMap(\.panes).filter { $0.agent != nil }.sorted {
            let (a, b) = (order[$0.agent!]!, order[$1.agent!]!)
            return a != b ? a < b : ($0.agentSince ?? .distantPast) < ($1.agentSince ?? .distantPast)
        }
    }

    /// Status line and progress from `jmux status` / `jmux progress`.
    func setStatus(_ text: String?, progress: Double??, pane p: Pane) {
        if let text { p.status = text.isEmpty ? nil : text }
        if let progress { p.progress = progress.map { min(max($0, 0), 1) } }
        p.workspace?.objectWillChange.send()
        objectWillChange.send()
    }

    /// Send a message to a pane's agent. An idle agent gets it typed at its prompt now; a working or
    /// blocked one gets it from its Stop hook (`takeMessages`). A pane with no agent only queues it,
    /// so text never runs as a shell command.
    func message(_ text: String, to p: Pane, from: String) -> Message.State {
        let m = Message(from: from, text: text, to: p)
        inbox.append(m)
        if inbox.count > 500 { inbox.removeFirst(inbox.count - 500) }
        if p.agent == .idle, p.url == nil {
            p.view.term.send(txt: m.prompt.replacingOccurrences(of: "\n", with: " "))
            p.view.term.send(txt: "\r")
            m.state = .delivered
            setAgent(.working, pane: p)
        }
        log(pane: p, text: "\(m.state == .delivered ? "Message" : "Queued message") from \(from.isEmpty ? "you" : from)")
        return m.state
    }

    /// Queued messages for a pane, marked delivered; the Stop hook hands them to the agent.
    func takeMessages(for p: Pane) -> [Message] {
        let q = inbox.filter { $0.to === p && $0.state == .queued }
        q.forEach { $0.state = .delivered }
        return q
    }

    /// A quiet note: shows as the workspace's last line and in the list, without ringing.
    func log(pane p: Pane, text: String) {
        guard let ws = p.workspace else { return }
        let n = Note(title: ws.displayName, body: text, pane: p, workspaceName: ws.displayName)
        ws.lastNote = n
        notes.insert(n, at: 0)
        if notes.count > 200 { notes.removeLast() }
        ws.objectWillChange.send()
        objectWillChange.send()
    }

    // MARK: decisions

    enum Decision { case allow, deny, reply(String) }

    /// Panes whose agent is waiting on you, newest note first.
    var waiting: [Pane] { workspaces.flatMap { $0.panes }.filter { $0.agent == .blocked } }

    /// Answer a blocked agent without switching to it. Allow and deny press the agent's own keys
    /// (`allow-keys` / `deny-keys` in the config; Claude Code's are 1 and Escape); a reply is typed and sent.
    /// Claude's permission menu ignores typed words, so there a reply is Escape first (its "no, and tell Claude what
    /// to do instead"), then the words, then Return, each with a moment to land: in one go they read as a paste.
    @discardableResult
    func decide(_ p: Pane, _ d: Decision) -> String {
        guard p.agent == .blocked else { return "error: not waiting" }
        if let r = shipDecide(p, d) { return r }  // one of the three gates, not a question from the agent
        func keys(_ k: String) -> String {
            k.replacingOccurrences(of: "\\e", with: "\u{1b}").replacingOccurrences(of: "\\r", with: "\r")
        }
        switch d {
        case .allow:
            p.view.term.send(txt: keys(ConfigFile.value("allow-keys") ?? "1"))
            setAgent(.working, pane: p)
        case .deny:
            p.view.term.send(txt: keys(ConfigFile.value("deny-keys") ?? "\\e"))
            setAgent(.idle, pane: p)
        case .reply(let text):
            let line = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return "error: nothing to send" }  // a bare Return would pick the menu's "Yes"
            if p.resumeCommand?.hasPrefix("claude") == true {
                p.view.term.send(txt: keys(ConfigFile.value("deny-keys") ?? "\\e"))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak p] in p?.view.term.send(txt: line) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak p] in p?.view.term.send(txt: "\r") }
            } else {
                p.view.term.send(txt: line)
                p.view.term.send(txt: "\r")
            }
            setAgent(.working, pane: p)
        }
        if p.unread { p.unread = false; p.workspace?.recount(); if let ws = p.workspace { refreshRings(ws) }; updateBadge() }
        objectWillChange.send()
        return "ok"
    }

    func notify(pane p: Pane, title: String, body: String) {
        guard let ws = p.workspace else { return }
        let n = Note(title: title.isEmpty ? ws.displayName : title, body: body, pane: p, workspaceName: ws.displayName)
        defer { emit("notify", pane: p, detail: title.isEmpty ? body : "\(title): \(body)") }
        ws.lastNote = n
        if !isLooking(at: p) {
            p.unread = true
            notes.insert(n, at: 0)
            if notes.count > 200 { notes.removeLast() }
            ws.recount()
            refreshRings(ws)
            updateBadge()
            if !NSApp.isActive && !Self.qa { postSystem(n) }
        }
        objectWillChange.send()
    }

    func jumpToLatestUnread() {
        guard let n = notes.first(where: { $0.pane?.unread == true }), let p = n.pane else { return }
        reveal(p)
    }

    func reveal(_ p: Pane) {
        guard let ws = p.workspace else { return }
        if ws.zoomed != nil && ws.zoomed !== p { ws.zoomed = nil }
        ws.focused = p
        ensureVisible(p)
        select(ws)
    }

    func clearNotes() {
        for ws in workspaces { ws.panes.forEach { $0.unread = false }; ws.recount(); refreshRings(ws) }
        notes.removeAll(); updateBadge(); objectWillChange.send()
    }

    func updateBadge() {
        let c = workspaces.reduce(0) { $0 + $1.unreadCount }
        NSApp.dockTile.badgeLabel = c > 0 ? "\(c)" : nil
    }

    private func postSystem(_ n: Note) {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.subtitle = n.workspaceName == n.title ? "" : n.workspaceName
        c.body = n.body
        c.sound = .default
        c.userInfo = ["pane": n.pane?.id.uuidString ?? ""]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id.uuidString, content: c, trigger: nil))
        NSApp.requestUserAttention(.informationalRequest)
    }

    func reveal(paneID: String) {
        for ws in workspaces { if let p = ws.panes.first(where: { $0.id.uuidString == paneID }) { reveal(p); return } }
    }
}
