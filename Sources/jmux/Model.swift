import AppKit
import Combine

/// One terminal in a workspace.
/// An agent's state in a pane. Blocked sorts first: it is the one that needs you.
enum AgentState: String, CaseIterable {
    case blocked, working, idle

    var label: String {
        switch self {
        case .blocked: return "Needs you"
        case .working: return "Working"
        case .idle: return "Idle"
        }
    }
}

final class Pane: ObservableObject, Identifiable {
    let id = UUID()
    /// A small number for this run, tmux-style (%N in $TMUX_PANE).
    let num: Int = { Pane.counter += 1; return Pane.counter }()
    /// Set while the pane's output is being recorded (Record.swift).
    var recorder: Recorder?
    /// A prompt held back near the plan's limit (Usage.swift); jmux types it after the reset.
    @Published var held: String?
    /// The last prompt held, and when: sending the same one again soon after lets it through.
    var lastHeld: (text: String, at: Date)?
    static var counter = 0
    weak var workspace: Workspace?
    @Published var title: String = ""
    @Published var cwd: String
    @Published var unread = false
    /// What an agent in this pane is doing, set by `jmux agent` or a Claude Code hook. Nil: no agent.
    @Published var agent: AgentState?
    /// A line an agent or script sets with `jmux status`; shown in the sidebar.
    @Published var status: String?
    /// 0...1 from `jmux progress`; a bar under the workspace row.
    @Published var progress: Double?
    var ports: [Int] = []
    /// Scroll-invariant rows where a prompt came back or an agent turn started (⌘↑ / ⌘↓ jump between them).
    var marks: [Int] = []
    /// How to bring this pane's agent back after a relaunch, like `claude --resume <id>` (set by hooks).
    var resumeCommand: String?
    /// Set while the pane's agent is hibernating: the command that wakes it (Hibernate.swift).
    @Published var asleep: String?
    /// An agent without hooks that jmux watches by its output (Detect.swift).
    var detected: String?
    var detectTimer: Timer?
    var lastOutput: Date?
    var lastTyped: Date?
    var outputBytes = 0
    /// The last thing the agent itself reported, through a hook or `jmux notify`.
    var event: String?
    /// The question a blocked agent is asking, new for each one. Nil when it isn't asking.
    var ask: String?
    /// When the agent entered the state it's in.
    var agentSince: Date?
    /// When the agent last went idle; nil while it works.
    var idleSince: Date? { agent == .idle ? agentSince : nil }
    /// The first pane of the first launch says hello (jmux welcome prints it again).
    var welcome = false
    /// Text saved at quit, shown above the new shell so the pane doesn't come back empty.
    var savedScrollback: String?
    /// The jmuxd session this pane's shell lives in (kept across relaunches).
    var sessionID = UUID().uuidString
    /// The shell's pid when it lives in jmuxd (the pane's own process is then the attach client).
    var detachedPid: pid_t = 0
    var runStart: Date?
    var running: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Set for a browser pane: it shows this page instead of a shell.
    var url: URL?
    @Published var webTitle = ""
    /// Set by Rename Tab (⇧⌘T); wins over the shell title.
    var name: String?
    lazy var view: PaneView = PaneView(pane: self)

    init(cwd: String, url: URL? = nil) { self.cwd = cwd; self.url = url }

    /// A sim pane shows jmux's page for a simulator (Simulator.swift): <support>/sim/<udid>.html.
    var isSim: Bool { url.map { $0.isFileURL && $0.pathExtension == "html" && $0.deletingLastPathComponent().lastPathComponent == "sim" } ?? false }

    /// What a browser pane is called: the page title, else host:port.
    var webLabel: String {
        if !webTitle.isEmpty { return webTitle }
        guard let u = url else { return "" }
        return (u.host ?? u.absoluteString) + (u.port.map { ":\($0)" } ?? "")
    }

    var shellPid: pid_t { detachedPid > 0 ? detachedPid : view.term.process?.shellPid ?? 0 }

    /// The last lines of the pane, scrollback included, without trailing blank lines.
    func recentText(lines n: Int) -> String? {
        guard url == nil else { return nil }
        var ls = String(decoding: view.term.getTerminal().getBufferAsData(), as: UTF8.self).components(separatedBy: "\n")
        while let l = ls.last, l.trimmingCharacters(in: .whitespaces).isEmpty { ls.removeLast() }
        return ls.suffix(n).joined(separator: "\n")
    }
}

/// Split tree node. A leaf holds a pane; a branch lays its children out in a row
/// (`vertical == false`) or a column (`vertical == true`), sized by `fractions`.
/// A `tabbed` branch shows one child at a time (tabs inside a pane); its children are always leaves.
final class Node {
    var pane: Pane?
    var vertical = false
    var tabbed = false
    var selected = 0
    var children: [Node] = []
    var fractions: [CGFloat] = []
    weak var parent: Node?

    init(pane: Pane) { self.pane = pane }

    init(vertical: Bool, children: [Node], fractions: [CGFloat]) {
        self.vertical = vertical
        self.children = children
        let sum = fractions.reduce(0, +)
        self.fractions = fractions.count == children.count && sum > 0
            ? fractions.map { $0 / sum }
            : Array(repeating: 1 / CGFloat(children.count), count: children.count)
        children.forEach { $0.parent = self }
    }

    init(tabs: [Node], selected: Int) {
        tabbed = true
        children = tabs
        self.selected = min(max(selected, 0), tabs.count - 1)
        tabs.forEach { $0.parent = self }
    }

    var panes: [Pane] { pane.map { [$0] } ?? children.flatMap { $0.panes } }

    func leaf(for p: Pane) -> Node? {
        if pane === p { return self }
        for c in children { if let n = c.leaf(for: p) { return n } }
        return nil
    }

    /// The tab stack a pane sits in, if any.
    func stack(for p: Pane) -> Node? {
        guard let l = leaf(for: p), let parent = l.parent, parent.tabbed else { return nil }
        return parent
    }

    /// Move this node's content into a fresh node (used when wrapping it in a split or stack).
    private func detachedCopy() -> Node {
        let n = Node(pane: pane ?? Pane(cwd: "/"))
        n.pane = pane; n.vertical = vertical; n.tabbed = tabbed; n.selected = selected
        n.children = children; n.fractions = fractions
        n.children.forEach { $0.parent = n }
        return n
    }

    /// Put `new` next to `target`, halving its space. A tab splits as its whole stack.
    func split(_ target: Pane, with new: Pane, vertical: Bool) {
        guard var unit = leaf(for: target) else { return }
        if let s = unit.parent, s.tabbed { unit = s }
        let newLeaf = Node(pane: new)
        if let parent = unit.parent, !parent.tabbed, parent.vertical == vertical,
           let i = parent.children.firstIndex(where: { $0 === unit }) {
            let half = parent.fractions[i] / 2
            parent.fractions[i] = half
            parent.children.insert(newLeaf, at: i + 1)
            parent.fractions.insert(half, at: i + 1)
            newLeaf.parent = parent
        } else {
            let old = unit.detachedCopy()
            unit.pane = nil; unit.tabbed = false; unit.selected = 0
            unit.vertical = vertical
            unit.children = [old, newLeaf]
            unit.fractions = [0.5, 0.5]
            old.parent = unit; newLeaf.parent = unit
        }
    }

    /// Open `new` as a tab next to `target`.
    func addTab(_ target: Pane, with new: Pane) {
        guard let leaf = leaf(for: target) else { return }
        let newLeaf = Node(pane: new)
        if let s = leaf.parent, s.tabbed, let i = s.children.firstIndex(where: { $0 === leaf }) {
            s.children.insert(newLeaf, at: i + 1)
            newLeaf.parent = s
            s.selected = i + 1
        } else {
            let old = Node(pane: target)
            leaf.pane = nil; leaf.tabbed = true; leaf.fractions = []
            leaf.children = [old, newLeaf]; leaf.selected = 1
            old.parent = leaf; newLeaf.parent = leaf
        }
    }

    /// Remove a pane. Returns false when the tree is now empty.
    func remove(_ p: Pane) -> Bool {
        guard let leaf = leaf(for: p) else { return true }
        guard let parent = leaf.parent, let i = parent.children.firstIndex(where: { $0 === leaf }) else { return false }
        parent.children.remove(at: i)
        if parent.tabbed {
            if parent.selected >= i { parent.selected = max(0, parent.selected - 1) }
        } else {
            let f = parent.fractions.remove(at: i)
            parent.fractions[i > 0 ? i - 1 : 0] += f
        }
        if parent.children.count == 1 {
            let only = parent.children[0]
            parent.pane = only.pane
            parent.vertical = only.vertical
            parent.tabbed = only.tabbed
            parent.selected = only.selected
            parent.children = only.children
            parent.fractions = only.fractions
            parent.children.forEach { $0.parent = parent }
        }
        return true
    }

    // MARK: persistence

    /// `full` adds each pane's recent text (done at quit, not on every save).
    func dict(full: Bool = false) -> [String: Any] {
        if let p = pane {
            if let u = p.url { return ["cwd": p.cwd, "url": u.absoluteString] }
            var d: [String: Any] = ["cwd": p.cwd, "session": p.sessionID]
            if let a = p.agent { d["agent"] = a.rawValue }
            if p.agent != nil, let r = p.resumeCommand { d["resume"] = r }
            if let a = p.asleep { d["asleep"] = a }
            if full, let s = p.recentText(lines: 300), !s.isEmpty { d["scrollback"] = s }
            return d
        }
        if tabbed { return ["tabs": children.map { $0.dict(full: full) }, "selected": selected] }
        return ["vertical": vertical, "fractions": fractions.map(Double.init), "children": children.map { $0.dict(full: full) }]
    }

    static func from(_ d: [String: Any]) -> Node? {
        if let cwd = d["cwd"] as? String {
            let ok = FileManager.default.fileExists(atPath: cwd)
            let p = Pane(cwd: ok ? cwd : Home.path, url: (d["url"] as? String).flatMap(URL.init(string:)))
            if let a = d["asleep"] as? String, !a.isEmpty { p.asleep = a; p.status = "Asleep" }
            if ConfigFile.value("resume-agents") != "false" { p.resumeCommand = d["resume"] as? String }
            if ConfigFile.value("restore-scrollback") != "false" { p.savedScrollback = d["scrollback"] as? String }
            if let s = d["session"] as? String, !s.isEmpty { p.sessionID = s }
            // Its shell is still running in jmuxd: nothing to resume or replay, the session itself comes back.
            if AppState.detach, AppState.liveSessions.contains(p.sessionID) {
                p.resumeCommand = nil; p.savedScrollback = nil
                p.agent = (d["agent"] as? String).flatMap(AgentState.init(rawValue:))
            }
            return Node(pane: p)
        }
        if let tabs = d["tabs"] as? [[String: Any]] {
            let kids = tabs.compactMap(Node.from).filter { $0.pane != nil }
            if kids.isEmpty { return nil }
            if kids.count == 1 { return kids[0] }
            return Node(tabs: kids, selected: d["selected"] as? Int ?? 0)
        }
        let kids = (d["children"] as? [[String: Any]] ?? []).compactMap(Node.from)
        if kids.isEmpty { return nil }
        if kids.count == 1 { return kids[0] }
        let f = (d["fractions"] as? [Double] ?? []).map { CGFloat($0) }
        return Node(vertical: d["vertical"] as? Bool ?? false, children: kids, fractions: f)
    }
}

/// A message from one agent (or you) to another pane's agent.
final class Message {
    enum State: String { case queued, delivered }
    let id = UUID()
    let from: String
    let text: String
    weak var to: Pane?
    var state: State = .queued
    let date = Date()
    init(from: String, text: String, to: Pane) { self.from = from; self.text = text; self.to = to }

    /// What the receiving agent reads.
    var prompt: String { from.isEmpty ? text : "Message from \(from): \(text)" }
}

struct Note: Identifiable {
    let id = UUID()
    let title: String
    let body: String
    let date = Date()
    weak var pane: Pane?
    let workspaceName: String
}

final class Workspace: ObservableObject, Identifiable {
    let id = UUID()
    /// tmux-style window id (@N) for this run.
    let num: Int = { Workspace.counter += 1; return Workspace.counter }()
    static var counter = 0
    @Published var customName: String?
    let root: Node
    @Published var focused: Pane
    @Published var zoomed: Pane?
    @Published var branch: String?
    @Published var dirty = false
    /// The folder is a linked git worktree (not the main checkout).
    @Published var worktree = false
    /// The repo's own git folder, the same for all its worktrees, and the top of this checkout.
    var repo: String?
    var repoTop: String?
    /// Files another worktree of the repo changes too (Overlaps.swift): "a.js, also in fix-login".
    @Published var overlaps: [String] = []
    @Published var pr: PullRequest?
    @Published var lastNote: Note?
    @Published var unreadCount = 0
    var ports: [Int] = []

    init(root: Node) {
        self.root = root
        focused = root.panes[0]
        root.panes.forEach { $0.workspace = self }
    }

    convenience init(cwd: String) { self.init(root: Node(pane: Pane(cwd: cwd))) }

    var panes: [Pane] { root.panes }

    /// A title taken from the first prompt an agent got here. A name you set by hand wins over it.
    @Published var autoName: String?
    /// Pinned workspaces stay at the top of the sidebar.
    @Published var pinned = false
    /// Typing in one pane types in every pane of the workspace (Broadcast Input, ⌥⌘I).
    @Published var broadcast = false
    /// A task run's line for this workspace (Tasks.swift): "Done · +12 −3 · ready to merge", a conflict.
    @Published var taskNote: String?
    /// Badges and actions from plugins (Plugins.swift), sorted by plugin name.
    @Published var plugins: [PluginBadge] = []
    /// Shown in a window of its own rather than the main window.
    @Published var inWindow = false
    /// The quick terminal's workspace (QuickTerminal.swift): not saved, gone after a relaunch.
    var quick = false
    /// A colour name from `Workspace.colors` for the number badge, or nil.
    @Published var color: String?
    /// Workspaces in the same group sit together under a header.
    @Published var group: String?
    static let colors = ["red", "orange", "yellow", "green", "teal", "blue", "purple", "pink", "gray"]

    var displayName: String {
        if let n = customName, !n.isEmpty { return n }
        if let n = autoName, !n.isEmpty { return n }
        let t = focused.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        if focused.cwd == Home.path { return "Home" }
        return (focused.cwd as NSString).lastPathComponent
    }

    var folderName: String {
        focused.cwd == Home.path ? "~" : (focused.cwd as NSString).lastPathComponent
    }

    var shortCwd: String {
        let home = Home.path
        var s = focused.cwd.hasPrefix(home) ? "~" + focused.cwd.dropFirst(home.count) : focused.cwd
        if s.hasPrefix("/private/tmp") || s.hasPrefix("/private/var") { s.removeFirst("/private".count) }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count > 4 else { return s }
        return parts[0] + "/…/" + parts.suffix(2).joined(separator: "/")
    }

    func recount() { unreadCount = panes.filter { $0.unread }.count }

    /// Agent panes, most urgent first (blocked, working, idle).
    var agentPanes: [Pane] {
        panes.filter { $0.agent != nil }.sorted {
            AgentState.allCases.firstIndex(of: $0.agent!)! < AgentState.allCases.firstIndex(of: $1.agent!)!
        }
    }
}

struct PullRequest: Equatable {
    let number: Int
    let state: String   // OPEN, MERGED, CLOSED, DRAFT
}

/// The user's home. QA runs may point it at a throwaway folder (JMUX_HOME) for clean screenshots.
enum Home {
    static let path: String = {
        let env = ProcessInfo.processInfo.environment
        if env["JMUX_QA"] != nil, let h = env["JMUX_HOME"], !h.isEmpty { return h }
        return NSHomeDirectory()
    }()
}
