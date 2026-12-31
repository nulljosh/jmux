import AppKit
import IOKit.pwr_mgt
import SwiftTerm
import UserNotifications

/// Owns workspaces, wires terminals to the model, and answers the CLI.
final class AppState: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    @Published var workspaces: [Workspace] = []
    @Published var selected: Workspace?
    @Published var notes: [Note] = []
    /// Agent-to-agent messages, newest last.
    var inbox: [Message] = []
    var onLayoutChange: (() -> Void)?
    var portTimer: Timer?
    var portScanning = false
    // Used by Git.swift and Pages.swift; an extension can't hold them.
    var gitJobs: [ObjectIdentifier: DispatchWorkItem] = [:]
    var prCache: [String: (Date, PullRequest?)] = [:]
    /// Preview pages being followed: page → (source file, its last modified date).
    var previews: [URL: (path: String, mtime: Date?)] = [:]
    var previewTimer: Timer?

    static let qa = ProcessInfo.processInfo.environment["JMUX_QA"] != nil
    /// Seconds a command must run before its completion rings the pane.
    static var longRun = Int(ProcessInfo.processInfo.environment["JMUX_LONG_RUN"] ?? "") ?? 15

    static func duration(_ s: Int) -> String {
        s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m \(s % 60)s" : "\(s / 3600)h \(s % 3600 / 60)m"
    }

    let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let u = ProcessInfo.processInfo.environment["JMUX_QA_DIR"].map { URL(fileURLWithPath: $0) } ?? base.appendingPathComponent("jmux")
        let fm = FileManager.default
        let old = base.appendingPathComponent("vmux/session.json")
        if !fm.fileExists(atPath: u.path), fm.fileExists(atPath: old.path), ProcessInfo.processInfo.environment["JMUX_QA"] == nil {
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
            try? fm.copyItem(at: old, to: u.appendingPathComponent("session.json"))   // carried over from the vmux name
        }
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    var socketPath: String { supportDir.appendingPathComponent("jmux.sock").path }
    /// Everything that happens, for `jmux events` and `on-<event>` automations (Events.swift).
    let eventLog = EventLog()
    /// Workspaces moved to a window of their own (Panes.swift).
    var windows: [ObjectIdentifier: WorkspaceWindowController] = [:]
    /// The power assertion that keeps the Mac awake while agents work (Record.swift).
    var awakeAssertion: IOPMAssertionID = 0
    /// The Claude plan meter (Usage.swift).
    let meter = PlanMeter()
    lazy var schedule = Schedule(file: supportDir.appendingPathComponent("schedule.json"))
    lazy var shares = Shares(self)
    /// Test runs. A hidden jmux that `jmux test` starts is told where yours keeps them.
    lazy var runs = Runs(dir: ProcessInfo.processInfo.environment["JMUX_RUNS"].map { URL(fileURLWithPath: $0) } ?? supportDir.appendingPathComponent("runs"))
    var overlaps: [Overlap] = []
    var overlapJobs: [String: DispatchWorkItem] = [:]
    /// Runs a socket command, for code that isn't the app delegate.
    var command: (([String]) -> String)?
    var comments: [PaneComment] = []
    var commentCount = 0
    lazy var taskHistory = TaskHistory(file: supportDir.appendingPathComponent("task-history.json"))
    lazy var costs = Costs(file: supportDir.appendingPathComponent("costs.json"))
    /// Every Claude Code session on this Mac (Vault.swift).
    lazy var vault = Vault(cache: supportDir.appendingPathComponent("vault-index.json"))
    /// Other Macs' agents in this sidebar (Fleet.swift).
    lazy var fleet = Fleet(file: supportDir.appendingPathComponent("fleet.json"))
    lazy var phoneAlerts = PhoneAlerts(file: supportDir.appendingPathComponent("phones.json"))
    /// TUIs on the right of the main window (SidePanel.swift).
    lazy var sidePanel = SidePanel(file: supportDir.appendingPathComponent("side.json"))
    var planTimer: Timer?
    var codexTimer: Timer?
    /// Scripts that add badges and actions to rows (Plugins.swift).
    let plugins = PluginHost()
    var pluginTimer: Timer?
    /// The checklist being worked through by agents (Tasks.swift).
    var taskRun: TaskRun?
    var ships: [Ship] = []   // issues on their way to a release (Ship.swift)
    /// A planner writing the next run's checklist (Planning.swift).
    var taskPlan: TaskPlan?
    /// Sim panes (Simulator.swift): the refresh timer, the last frame per device, and devices mid-screenshot or booting.
    var simTimer: Timer?
    var simFrames: [String: (n: Int, data: Data)] = [:]
    /// The frame each sim pane's page has confirmed showing (a page still loading misses one).
    var simShown: [UUID: Int] = [:]
    var simInfo: [String: SimDevice] = [:]
    var simBusy = Set<String>()
    var simBooting = Set<String>()
    /// One touch helper (jmux-simhid) per device, started on first use.
    var simHIDs: [String: SimHID] = [:]
    /// Devices whose Inspect outline is being fetched.
    var simInspecting = Set<String>()
    /// jmux-ax, for `jmux mac`, started on first use.
    var macAX: Helper?
    /// What agents did in Mac apps, newest last, for `jmux mac log`.
    var macLog: [String] = []
    /// Steps each pane ran that worked (`jmux flow save`), by pane id.
    var flowSteps: [String: [String]] = [:]
    /// Simulator panes being recorded as flows, by device.
    var flowRecs: [String: FlowRecording] = [:]
    var sessionURL: URL { supportDir.appendingPathComponent("session.json") }

    // MARK: workspaces

    @discardableResult
    func newWorkspace(cwd: String? = nil, name: String? = nil, root: Node? = nil, command: String? = nil, select: Bool = true) -> Workspace {
        let dir = cwd ?? selected?.focused.cwd ?? Home.path
        let ws = root.map { Workspace(root: $0) } ?? Workspace(cwd: dir)
        ws.customName = name
        let insertAt = selected.flatMap { s in workspaces.firstIndex { $0 === s } }.map { $0 + 1 } ?? workspaces.count
        workspaces.insert(ws, at: insertAt)
        defer { emit("workspace-new", pane: ws.focused, workspace: ws, detail: dir) }
        ws.panes.forEach(wire)
        // Typed ahead: the shell reads it once its prompt is up.
        if let c = command, !c.isEmpty { ws.focused.view.term.send(txt: c + "\r") }
        refreshBranch(ws)
        if select { self.select(ws) }
        save()
        return ws
    }

    /// The workspace you were on before this one (⌃⌘L goes back to it).
    weak var previous: Workspace?

    func select(_ ws: Workspace?) {
        guard let ws else { return }
        if selected !== ws { previous = selected }
        selected = ws
        onLayoutChange?()
        focus(ws.focused)
        save()
    }

    func closeWorkspace(_ ws: Workspace, record: Bool = true) {
        emit("workspace-close", pane: ws.focused, workspace: ws)
        shares.closed(ws)
        taskWorkspaceClosed(ws)
        shipWorkspaceClosed(ws)
        closeWindow(of: ws)
        if record { remember(ws.focused, workspace: ws) }
        ws.panes.forEach(killSession)
        ws.panes.forEach { $0.view.term.terminate() }
        guard let i = workspaces.firstIndex(where: { $0 === ws }) else { return }
        workspaces.remove(at: i)
        notes.removeAll { n in n.pane.map { p in ws.panes.contains { $0 === p } } ?? true }
        if workspaces.isEmpty { NSApp.terminate(nil); return }
        if selected === ws { select(workspaces[min(i, workspaces.count - 1)]) }
        updateBadge(); save()
    }

    func move(from: IndexSet, to: Int) {
        workspaces.move(fromOffsets: from, toOffset: to); save()
    }

    func selectIndex(_ i: Int) { if workspaces.indices.contains(i) { select(workspaces[i]) } }

    func selectPrevious() { if let p = previous, workspaces.contains(where: { $0 === p }) { select(p) } }

    func cycle(_ d: Int) {
        guard let s = selected, let i = workspaces.firstIndex(where: { $0 === s }) else { return }
        select(workspaces[(i + d + workspaces.count) % workspaces.count])
    }

    // MARK: panes

    func split(vertical: Bool, url: URL? = nil, cwd: String? = nil) {
        guard let ws = selected else { return }
        let p = Pane(cwd: cwd ?? ws.focused.cwd, url: url)
        p.workspace = ws
        wire(p)
        ws.zoomed = nil
        ws.root.split(ws.focused, with: p, vertical: vertical)
        ws.focused = p
        onLayoutChange?()
        focus(p)
        save()
        objectWillChange.send()
    }

    /// Open a page in a browser pane to the right, or focus the one already showing it.
    func openBrowser(_ url: URL) {
        guard let ws = selected else { return }
        if let p = ws.panes.first(where: { $0.url == url }) {
            p.view.browser?.reload()
            ws.focused = p
            focus(p)
            return
        }
        if ws.focused.url != nil, let t = ws.panes.first(where: { $0.url == nil }) { ws.focused = t }
        split(vertical: false, url: url)
    }

    func openPort(_ port: Int, in ws: Workspace) {
        select(ws)
        if let u = URL(string: "http://localhost:\(port)") { openBrowser(u) }
    }

    // MARK: close guard + reopen

    struct Closed { let cwd: String; let url: URL?; let workspaceID: UUID; let workspaceName: String? }
    /// Recently closed panes and workspaces, newest last (⌘Z reopens).
    var closed: [Closed] = []
    private var pendingClose: (pane: Pane, at: Date)?

    private func remember(_ p: Pane, workspace ws: Workspace) {
        closed.append(Closed(cwd: p.cwd, url: p.url, workspaceID: ws.id, workspaceName: ws.customName))
        if closed.count > 20 { closed.removeFirst() }
    }

    /// ⌘W from the menu: a pane whose agent is working or waiting on you needs a second ⌘W within 3 s.
    func requestClose(_ p: Pane, workspace: Bool = false) {
        let busy = (workspace ? p.workspace?.panes ?? [p] : [p]).first { $0.agent == .working || $0.agent == .blocked }
        if let b = busy, !(pendingClose?.pane === p && Date().timeIntervalSince(pendingClose!.at) < 3) {
            pendingClose = (p, Date())
            p.view.flash(b.agent == .blocked ? "An agent here needs you. Press again to close." : "An agent here is working. Press again to close.")
            return
        }
        pendingClose = nil
        if workspace, let ws = p.workspace { closeWorkspace(ws) } else { closePane(p) }
    }

    /// Bring back the last closed pane: beside its old workspace's panes, or as a new workspace.
    func reopenClosed() {
        guard let c = closed.popLast() else { NSSound.beep(); return }
        if let ws = workspaces.first(where: { $0.id == c.workspaceID }) {
            select(ws)
            split(vertical: false, url: c.url, cwd: c.cwd)
        } else {
            newWorkspace(cwd: c.cwd, name: c.workspaceName)
            if let u = c.url { openBrowser(u) }
        }
    }

    /// Focus the nearest visible pane in a direction: "left", "right", "up" or "down".
    func focusDirection(_ dir: String) {
        guard let ws = selected, ws.zoomed == nil else { return }
        func frame(_ p: Pane) -> NSRect? {
            guard p.view.window != nil, !p.view.isHiddenOrHasHiddenAncestor else { return nil }
            return p.view.convert(p.view.bounds, to: nil)
        }
        guard let here = frame(ws.focused) else { return }
        let best = ws.panes.filter { $0 !== ws.focused }.compactMap { p -> (Pane, CGFloat)? in
            guard let f = frame(p) else { return nil }
            let dx = f.midX - here.midX, dy = f.midY - here.midY   // AppKit: y grows upward
            let ok: Bool
            switch dir {
            case "left": ok = f.maxX <= here.minX + 1
            case "right": ok = f.minX >= here.maxX - 1
            case "up": ok = f.minY >= here.maxY - 1
            default: ok = f.maxY <= here.minY + 1
            }
            guard ok else { return nil }
            let along = dir == "left" || dir == "right" ? abs(dx) : abs(dy)
            let across = dir == "left" || dir == "right" ? abs(dy) : abs(dx)
            return (p, along + across * 2)
        }.min { $0.1 < $1.1 }
        if let p = best?.0 { focus(p) }
    }

    /// Grow (or shrink, with a negative step) the focused pane along a split axis.
    func resizeFocused(vertical: Bool, by step: CGFloat) {
        guard let ws = selected, var node = ws.root.leaf(for: ws.focused) else { return }
        while let parent = node.parent {
            if !parent.tabbed, parent.vertical == vertical, parent.children.count > 1,
               let i = parent.children.firstIndex(where: { $0 === node }) {
                let j = i + 1 < parent.children.count ? i + 1 : i - 1
                let d = max(min(step, parent.fractions[j] - 0.1), -(parent.fractions[i] - 0.1))
                parent.fractions[i] += d
                parent.fractions[j] -= d
                onLayoutChange?(); save()
                return
            }
            node = parent
        }
    }

    func closePane(_ p: Pane) {
        guard let ws = p.workspace else { return }
        remember(p, workspace: ws)
        if p.recorder != nil { _ = stopRecording(p) }
        killSession(p)
        p.view.term.terminate()
        notes.removeAll { $0.pane === p }
        defer { updateKeepAwake() }
        guard ws.root.remove(p) else { closeWorkspace(ws, record: false); return }
        if ws.zoomed === p { ws.zoomed = nil }
        if ws.focused === p { ws.focused = ws.panes.first! }
        ws.recount()
        if selected === ws { onLayoutChange?(); focus(ws.focused) }
        updateBadge()
        save()
        objectWillChange.send()
    }

    // MARK: config

    /// Re-read Ghostty + jmux config and re-theme every open pane (fonts, colours); commands apply to new panes.
    func reloadConfig() {
        RemoteServer.shared.apply()
        applyQuickHotKey()
        planTick()
        Theme.reset()
        Theme.loadConfig()
        for ws in workspaces {
            for p in ws.panes {
                Theme.apply(to: p.view.term)
                Render.apply(to: p.view.term)
                p.view.layer?.backgroundColor = Theme.background.cgColor
                p.view.term.layer?.backgroundColor = Theme.background.cgColor
            }
        }
        onLayoutChange?()
        objectWillChange.send()
    }

    // MARK: tabs

    func newTab(after p: Pane? = nil) {
        guard let ws = selected else { return }
        let target = p ?? ws.focused
        let n = Pane(cwd: target.cwd)
        n.workspace = ws
        wire(n)
        ws.zoomed = nil
        ws.root.addTab(target, with: n)
        ws.focused = n
        onLayoutChange?()
        focus(n)
        save()
        objectWillChange.send()
    }

    func selectTab(_ stack: Node, _ i: Int) {
        guard stack.children.indices.contains(i), let p = stack.children[i].pane else { return }
        stack.selected = i
        p.workspace?.focused = p
        onLayoutChange?()
        focus(p)
        save()
    }

    /// Next/previous tab in the focused pane's stack.
    func cycleTab(_ d: Int) {
        guard let ws = selected, let s = ws.root.stack(for: ws.focused) else { return }
        selectTab(s, (s.selected + d + s.children.count) % s.children.count)
    }

    /// Bring a hidden tab forward before focusing or revealing its pane.
    @discardableResult
    func ensureVisible(_ p: Pane) -> Bool {
        guard let ws = p.workspace, let s = ws.root.stack(for: p),
              let i = s.children.firstIndex(where: { $0.pane === p }), s.selected != i else { return false }
        s.selected = i
        if selected === ws { onLayoutChange?() }
        return true
    }

    func toggleZoom() {
        guard let ws = selected, ws.panes.count > 1 else { return }
        ws.zoomed = ws.zoomed == nil ? ws.focused : nil
        onLayoutChange?()
        focus(ws.focused)
    }

    func focus(_ p: Pane) {
        ensureVisible(p)
        DispatchQueue.main.async { p.view.window?.makeFirstResponder(p.view.focusTarget) }
    }

    /// Move focus to the neighbouring pane in reading order.
    func focusNeighbour(_ d: Int) {
        guard let ws = selected, ws.zoomed == nil else { return }
        let ps = ws.panes
        guard let i = ps.firstIndex(where: { $0 === ws.focused }) else { return }
        focus(ps[(i + d + ps.count) % ps.count])
    }

    func wire(_ p: Pane) {
        let t = p.view.term
        t.processDelegate = self
        p.view.onAction = { [weak self, weak p] action in
            guard let self, let p, let ws = p.workspace else { return }
            switch action {
            case .focus: self.focus(p)
            case .close: self.closePane(p)
            case .splitRight, .splitDown:
                ws.focused = p
                self.split(vertical: action == .splitDown)
            }
        }
        let onFocus = { [weak self, weak p] in
            guard let self, let p, let ws = p.workspace else { return }
            let moved = ws.focused !== p
            ws.focused = p
            if p.unread { p.unread = false; ws.recount(); self.updateBadge() }
            self.refreshRings(ws)
            if moved { self.refreshBranch(ws) }
            self.objectWillChange.send()
        }
        t.onFocus = onFocus
        p.view.browser?.onFocus = onFocus
        p.view.browser?.onScript = { [weak self, weak p] body in
            guard let self, let p else { return }
            self.handleScript(body, from: p)
        }
        p.view.browser?.onTitle = { [weak self, weak p] title in
            guard let self, let p, let ws = p.workspace else { return }
            p.webTitle = title
            self.refreshRings(ws)
            NotificationCenter.default.post(name: .tabsChanged, object: nil)
        }
        t.onBell = { [weak self, weak p] in
            guard let self, let p else { return }
            if self.isLooking(at: p) { NSSound.beep() } else { self.notify(pane: p, title: "", body: "Bell") }
        }
        t.onOpenLink = { [weak self, weak p] link in
            guard let self, let p else { return }
            _ = self.openLink(link, from: p)
        }
        // Anything printed in a terminal can claim a pid, and hibernate signals its children: only jmuxd's own count.
        t.onShellPid = { [weak p] pid in if AppState.detach, AppState.isJmuxdChild(pid) { p?.detachedPid = pid } }
        t.onProgress = { [weak self, weak p] v in
            guard let self, let p else { return }
            self.setStatus(nil, progress: .some(v), pane: p)
        }
        t.onActivity = { [weak p] n in
            guard let p, p.detected != nil else { return }
            p.lastOutput = Date(); p.outputBytes += n
        }
        t.onInput = { [weak p] data in
            p?.lastTyped = Date()
            guard let p, let ws = p.workspace, ws.broadcast else { return }
            for o in ws.panes where o !== p && o.url == nil { o.view.term.sendQuiet(data) }
        }
        t.onNotify = { [weak self, weak p] title, body in
            guard let self, let p else { return }
            self.notify(pane: p, title: title, body: body)
        }
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.removeAll { $0.hasPrefix("ZDOTDIR=") || $0.hasPrefix("PATH=") }
        let base = ProcessInfo.processInfo.environment
        let userZdot = base["ZDOTDIR"] ?? Home.path
        let binDir = Bundle.main.resourceURL?.appendingPathComponent("bin").path ?? ""
        env += [
            "TERM_PROGRAM=jmux",
            "COLORTERM=truecolor",
            "JMUX_SOCKET=\(socketPath)",
            "JMUX_PANE_ID=\(p.id.uuidString)",
            "JMUX_WORKSPACE_ID=\(p.workspace?.id.uuidString ?? "")",
            "JMUX_USER_ZDOTDIR=\(userZdot)",
            "JMUX_BASH_INIT=\(supportDir.appendingPathComponent("bash/jmux.bash").path)",
            "JMUXD_SOCKET=\(supportDir.appendingPathComponent("jmuxd.sock").path)",
            // This app's CLI, whatever `jmux` comes first on PATH (task commands call it).
            "JMUX_CLI=\(binDir)/jmux",
            "ZDOTDIR=\(ShellIntegration.install(in: supportDir))",
            "XDG_DATA_DIRS=\(supportDir.appendingPathComponent("shell").path):\(base["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share")",
            "PATH=\(binDir):\(base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")",
        ]
        for k in ["SSH_AUTH_SOCK", "TMPDIR", "SHELL"] { if let v = base[k] { env.append("\(k)=\(v)") } }
        if Self.tmuxShim, let shim = Bundle.main.resourceURL?.appendingPathComponent("tmux-shim").path {
            // A `tmux` that forwards to jmux, so tools that split tmux panes (Claude Code teams) split jmux ones.
            env.removeAll { $0.hasPrefix("PATH=") }
            env += ["PATH=\(shim):\(binDir):\(base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")",
                    "TMUX=\(supportDir.appendingPathComponent("tmux").path),\(getpid()),0", "TMUX_PANE=%\(p.num)"]
        }
        if Home.path != NSHomeDirectory() {
            env.removeAll { $0.hasPrefix("HOME=") }
            env.append("HOME=\(Home.path)")
        }
        if p.welcome { p.welcome = false; p.view.term.feed(text: Self.welcome.replacingOccurrences(of: "\n", with: "\r\n")) }
        if let s = p.savedScrollback {
            // Old text first, dimmed, under a rule, then the new shell starts below it.
            let body = s.replacingOccurrences(of: "\n", with: "\r\n")
            p.view.term.feed(text: "\u{1b}[2m" + body + "\r\n── restored " + Self.restoredStamp() + " ──\u{1b}[0m\r\n")
            p.savedScrollback = nil
        }
        p.view.start(env: env, cwd: p.cwd)
        if let r = p.resumeCommand, !r.isEmpty, p.url == nil {
            // Typed ahead like `new --cmd`: the shell runs it once its prompt is up.
            p.view.term.send(txt: r + "\r")
        }
    }

    static func restoredStamp() -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d, HH:mm"; return f.string(from: Date())
    }

    func pane(for view: TerminalView) -> Pane? {
        for ws in workspaces { if let p = ws.panes.first(where: { $0.view.term === view }) { return p } }
        return sidePanel.allPanes.first { $0.view.term === view }
    }

    func refreshRings(_ ws: Workspace) {
        defer { NotificationCenter.default.post(name: .tabsChanged, object: nil) }
        let multi = ws.panes.count > 1 && ws.zoomed == nil
        ws.panes.forEach { p in
            // Tabs get a tab bar instead of a pane header.
            let header = multi && ws.root.stack(for: p) == nil
            p.view.setRing(unread: p.unread, focused: p === ws.focused, multi: header, dim: multi && !ws.broadcast, agent: p.agent,
                           broadcast: ws.broadcast && ws.panes.count > 1)
        }
    }

    // MARK: pins, colours, groups

    /// Pinned first; each group together where its first member is; otherwise the order you left it in.
    func arrange() {
        let firstOfGroup = Dictionary(workspaces.enumerated().compactMap { i, w in w.group.map { ($0, i) } }, uniquingKeysWith: { a, _ in a })
        let order = workspaces.enumerated().sorted { a, b in
            let ka = (a.element.pinned ? 0 : 1, a.element.group.flatMap { firstOfGroup[$0] } ?? a.offset, a.offset)
            let kb = (b.element.pinned ? 0 : 1, b.element.group.flatMap { firstOfGroup[$0] } ?? b.offset, b.offset)
            return ka < kb
        }.map(\.element)
        if order.map(ObjectIdentifier.init) != workspaces.map(ObjectIdentifier.init) { workspaces = order }
        save(); objectWillChange.send()
    }

    /// An empty name goes back to the automatic one.
    func rename(_ ws: Workspace, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        ws.customName = n.isEmpty ? nil : n
        save(); objectWillChange.send()
    }
    func setPinned(_ ws: Workspace, _ on: Bool) { ws.pinned = on; ws.objectWillChange.send(); arrange() }
    func setColor(_ ws: Workspace, _ c: String?) { ws.color = c; ws.objectWillChange.send(); save(); objectWillChange.send() }
    func setGroup(_ ws: Workspace, _ g: String?) {
        let g = g?.trimmingCharacters(in: .whitespaces)
        ws.group = (g?.isEmpty ?? true) ? nil : g
        ws.objectWillChange.send(); arrange()
    }
    var groups: [String] { var seen: [String] = []; for w in workspaces { if let g = w.group, !seen.contains(g) { seen.append(g) } }; return seen }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        if ProcessInfo.processInfo.environment["JMUX_DEBUG_SIZES"] != nil { FileHandle.standardError.write("size \(pane(for: source)?.id.uuidString.prefix(4) ?? "?") \(newCols)x\(newRows)\n".data(using: .utf8)!) }
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let p = pane(for: source) else { return }
        let was = p.title.trimmingCharacters(in: .whitespaces)
        let now = title.trimmingCharacters(in: .whitespaces)
        if was.isEmpty && !now.isEmpty { p.runStart = Date() }
        if !was.isEmpty && now.isEmpty { addMark(p) }
        // Back at the shell prompt: whatever agent ran here has exited.
        if !was.isEmpty && now.isEmpty, p.agent != nil { setAgent(nil, pane: p) }
        if !was.isEmpty && now.isEmpty, let start = p.runStart {
            // A long command just returned to the prompt: worth a ring if you weren't watching.
            let secs = Int(Date().timeIntervalSince(start))
            p.runStart = nil
            if secs >= Self.longRun && !isLooking(at: p) {
                p.title = title
                detectAgent(p, command: now)
                notify(pane: p, title: was, body: "Finished in \(Self.duration(secs))")
                return
            }
        }
        p.title = title
        detectAgent(p, command: now)
        if let ws = p.workspace { refreshRings(ws) }
        NotificationCenter.default.post(name: .tabsChanged, object: nil)
        objectWillChange.send()
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let p = pane(for: source), let d = directory else { return }
        let path = URL(string: d)?.path ?? d
        guard !path.isEmpty else { return }
        // Every prompt reports its directory, so this doubles as "a command just finished": re-read git.
        let changed = path != p.cwd
        if changed { p.cwd = path; if let ws = p.workspace { refreshRings(ws) } }
        if let ws = p.workspace, ws.focused === p { refreshBranch(ws) }
        guard changed else { return }
        objectWillChange.send()
        save()
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async {
            guard let p = self.pane(for: source) else { return }
            if let (it, key) = self.sidePanel.owner(of: p) { return self.sideExited(p, it, key, code: exitCode) }
            self.emit("exit", pane: p, detail: exitCode.map(String.init) ?? "")
            self.closePane(p)
        }
    }

}
