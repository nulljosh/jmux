import AppKit
import SwiftTerm
import UserNotifications

/// Owns workspaces, wires terminals to the model, and answers the CLI.
final class AppState: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    @Published var workspaces: [Workspace] = []
    @Published var selected: Workspace?
    @Published var notes: [Note] = []
    var onLayoutChange: (() -> Void)?

    let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let u = ProcessInfo.processInfo.environment["VMUX_QA_DIR"].map { URL(fileURLWithPath: $0) } ?? base.appendingPathComponent("vmux")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    var socketPath: String { supportDir.appendingPathComponent("vmux.sock").path }

    // MARK: workspaces

    @discardableResult
    func newWorkspace(cwd: String? = nil, name: String? = nil, select: Bool = true) -> Workspace {
        let dir = cwd ?? selected?.focused.cwd ?? NSHomeDirectory()
        let ws = Workspace(cwd: dir)
        ws.customName = name
        let insertAt = selected.flatMap { s in workspaces.firstIndex { $0 === s } }.map { $0 + 1 } ?? workspaces.count
        workspaces.insert(ws, at: insertAt)
        wire(ws.focused)
        refreshBranch(ws)
        if select { self.select(ws) }
        save()
        return ws
    }

    func select(_ ws: Workspace?) {
        guard let ws else { return }
        selected = ws
        onLayoutChange?()
        focus(ws.focused)
    }

    func closeWorkspace(_ ws: Workspace) {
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

    func cycle(_ d: Int) {
        guard let s = selected, let i = workspaces.firstIndex(where: { $0 === s }) else { return }
        select(workspaces[(i + d + workspaces.count) % workspaces.count])
    }

    // MARK: panes

    func split(vertical: Bool) {
        guard let ws = selected else { return }
        let p = Pane(cwd: ws.focused.cwd)
        p.workspace = ws
        wire(p)
        ws.root = ws.root.splitting(ws.focused, with: p, vertical: vertical)
        ws.focused = p
        onLayoutChange?()
        focus(p)
    }

    func closePane(_ p: Pane) {
        guard let ws = p.workspace else { return }
        p.view.term.terminate()
        notes.removeAll { $0.pane === p }
        guard let r = ws.root.removing(p) else { closeWorkspace(ws); return }
        ws.root = r
        if ws.focused === p { ws.focused = ws.panes.first! }
        ws.recount()
        if selected === ws { onLayoutChange?(); focus(ws.focused) }
        updateBadge()
        objectWillChange.send()
    }

    func focus(_ p: Pane) {
        DispatchQueue.main.async { p.view.window?.makeFirstResponder(p.view.term) }
    }

    /// Move focus to the neighbouring pane in reading order.
    func focusNeighbour(_ d: Int) {
        guard let ws = selected else { return }
        let ps = ws.panes
        guard let i = ps.firstIndex(where: { $0 === ws.focused }) else { return }
        focus(ps[(i + d + ps.count) % ps.count])
    }

    private func wire(_ p: Pane) {
        let t = p.view.term
        t.processDelegate = self
        t.onFocus = { [weak self, weak p] in
            guard let self, let p, let ws = p.workspace else { return }
            ws.focused = p
            if p.unread { p.unread = false; ws.recount(); self.updateBadge() }
            self.refreshRings(ws)
            self.refreshBranch(ws)
            self.objectWillChange.send()
        }
        t.onBell = { [weak self, weak p] in
            guard let self, let p else { return }
            self.notify(pane: p, title: "", body: "Bell")
        }
        t.onNotify = { [weak self, weak p] title, body in
            guard let self, let p else { return }
            self.notify(pane: p, title: title, body: body)
        }
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.removeAll { $0.hasPrefix("ZDOTDIR=") || $0.hasPrefix("PATH=") }
        let base = ProcessInfo.processInfo.environment
        let userZdot = base["ZDOTDIR"] ?? NSHomeDirectory()
        let binDir = Bundle.main.resourceURL?.appendingPathComponent("bin").path ?? ""
        env += [
            "TERM_PROGRAM=vmux",
            "VMUX_SOCKET=\(socketPath)",
            "VMUX_PANE_ID=\(p.id.uuidString)",
            "VMUX_WORKSPACE_ID=\(p.workspace?.id.uuidString ?? "")",
            "VMUX_USER_ZDOTDIR=\(userZdot)",
            "ZDOTDIR=\(ShellIntegration.install(in: supportDir))",
            "PATH=\(binDir):\(base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")",
        ]
        for k in ["SSH_AUTH_SOCK", "TMPDIR", "SHELL"] { if let v = base[k] { env.append("\(k)=\(v)") } }
        p.view.start(env: env, cwd: p.cwd)
    }

    func pane(for view: TerminalView) -> Pane? {
        for ws in workspaces { if let p = ws.panes.first(where: { $0.view.term === view }) { return p } }
        return nil
    }

    func refreshRings(_ ws: Workspace) {
        let multi = ws.panes.count > 1
        ws.panes.forEach { $0.view.setRing(unread: $0.unread, focused: $0 === ws.focused, multi: multi) }
    }

    func refreshBranch(_ ws: Workspace) {
        let dir = ws.focused.cwd
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", dir, "symbolic-ref", "--short", "-q", "HEAD"]
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            var branch: String?
            // Avoid the CLT install prompt when git is a shim with no tools.
            if FileManager.default.fileExists(atPath: "/Applications/Xcode.app") || FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/git") {
                if (try? p.run()) != nil {
                    p.waitUntilExit()
                    let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    branch = s.isEmpty ? nil : s
                }
            }
            DispatchQueue.main.async { if ws.branch != branch { ws.branch = branch; self.objectWillChange.send() } }
        }
    }

    // MARK: notifications

    func notify(pane p: Pane, title: String, body: String) {
        guard let ws = p.workspace else { return }
        let n = Note(title: title.isEmpty ? ws.displayName : title, body: body, pane: p)
        ws.lastNote = n
        let looking = NSApp.isActive && selected === ws && ws.focused === p && p.view.window?.isKeyWindow == true
        if !looking {
            p.unread = true
            notes.insert(n, at: 0)
            if notes.count > 200 { notes.removeLast() }
            ws.recount()
            refreshRings(ws)
            updateBadge()
            if !NSApp.isActive && !Self.qa { postSystem(n, ws: ws) }
        }
        objectWillChange.send()
    }

    func jumpToLatestUnread() {
        guard let n = notes.first(where: { $0.pane?.unread == true }), let p = n.pane, let ws = p.workspace else { return }
        ws.focused = p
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

    private func postSystem(_ n: Note, ws: Workspace) {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        c.sound = .default
        c.userInfo = ["pane": n.pane?.id.uuidString ?? ""]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id.uuidString, content: c, trigger: nil))
        NSApp.requestUserAttention(.informationalRequest)
    }

    func reveal(paneID: String) {
        for ws in workspaces { if let p = ws.panes.first(where: { $0.id.uuidString == paneID }) { ws.focused = p; select(ws); return } }
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard let p = pane(for: source) else { return }
        p.title = title
        objectWillChange.send()
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let p = pane(for: source), let d = directory else { return }
        let path = URL(string: d)?.path ?? d
        guard !path.isEmpty, path != p.cwd else { return }
        p.cwd = path
        if let ws = p.workspace { refreshBranch(ws) }
        objectWillChange.send()
        save()
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { if let p = self.pane(for: source) { self.closePane(p) } }
    }

    // MARK: persistence (workspaces + cwd; one pane each on restore)

    static let qa = ProcessInfo.processInfo.environment["VMUX_QA"] != nil

    func save() {
        if Self.qa { return }
        let list = workspaces.map { ["cwd": $0.focused.cwd, "name": $0.customName ?? ""] }
        UserDefaults.standard.set(list, forKey: "workspaces")
    }

    func restore() {
        let list = Self.qa ? [] : UserDefaults.standard.array(forKey: "workspaces") as? [[String: String]] ?? []
        for item in list {
            var cwd = item["cwd"] ?? NSHomeDirectory()
            if !FileManager.default.fileExists(atPath: cwd) { cwd = NSHomeDirectory() }
            let n = item["name"] ?? ""
            newWorkspace(cwd: cwd, name: n.isEmpty ? nil : n, select: false)
        }
        if workspaces.isEmpty { newWorkspace(cwd: NSHomeDirectory(), select: false) }
        select(workspaces[0])
    }
}

enum ShellIntegration {
    /// Writes a ZDOTDIR shim that loads the user's zsh config, then reports cwd (OSC 7) and titles.
    static func install(in dir: URL) -> String {
        let z = dir.appendingPathComponent("zsh")
        try? FileManager.default.createDirectory(at: z, withIntermediateDirectories: true)
        let zshenv = """
        # vmux shell integration (auto-generated)
        if [[ -n "$VMUX_USER_ZDOTDIR" ]]; then ZDOTDIR="$VMUX_USER_ZDOTDIR"; else unset ZDOTDIR; fi
        [[ -f "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"
        if [[ -o interactive ]]; then
          autoload -Uz add-zsh-hook
          _vmux_precmd() { printf '\\e]7;file://%s%s\\a' "${HOST}" "${PWD// /%20}"; printf '\\e]2;\\a'; }
          _vmux_preexec() { printf '\\e]2;%s\\a' "${1%% *}"; }
          add-zsh-hook precmd _vmux_precmd
          add-zsh-hook preexec _vmux_preexec
        fi
        """
        try? zshenv.write(to: z.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
        return z.path
    }
}
