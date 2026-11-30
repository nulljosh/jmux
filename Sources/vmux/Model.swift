import AppKit
import Combine

/// One terminal in a workspace.
final class Pane: ObservableObject, Identifiable {
    let id = UUID()
    weak var workspace: Workspace?
    @Published var title: String = ""
    @Published var cwd: String
    @Published var unread = false
    lazy var view: PaneView = PaneView(pane: self)

    init(cwd: String) { self.cwd = cwd }
}

/// Split tree: a leaf holds a pane, a split holds two or more children side by side.
indirect enum Node {
    case leaf(Pane)
    case split(vertical: Bool, [Node])

    var panes: [Pane] {
        switch self {
        case .leaf(let p): return [p]
        case .split(_, let kids): return kids.flatMap { $0.panes }
        }
    }

    /// Replace `target` with a split of target + new pane.
    func splitting(_ target: Pane, with new: Pane, vertical: Bool) -> Node {
        switch self {
        case .leaf(let p):
            return p === target ? .split(vertical: vertical, [.leaf(p), .leaf(new)]) : self
        case .split(let v, let kids):
            if v == vertical, let i = kids.firstIndex(where: { if case .leaf(let p) = $0 { return p === target }; return false }) {
                var k = kids; k.insert(.leaf(new), at: i + 1); return .split(vertical: v, k)
            }
            return .split(vertical: v, kids.map { $0.splitting(target, with: new, vertical: vertical) })
        }
    }

    /// Remove a pane; returns nil when the tree becomes empty.
    func removing(_ target: Pane) -> Node? {
        switch self {
        case .leaf(let p): return p === target ? nil : self
        case .split(let v, let kids):
            let k = kids.compactMap { $0.removing(target) }
            if k.isEmpty { return nil }
            if k.count == 1 { return k[0] }
            return .split(vertical: v, k)
        }
    }
}

struct Note: Identifiable {
    let id = UUID()
    let title: String
    let body: String
    let date = Date()
    weak var pane: Pane?
}

final class Workspace: ObservableObject, Identifiable {
    let id = UUID()
    @Published var customName: String?
    @Published var root: Node
    @Published var focused: Pane
    @Published var branch: String?
    @Published var lastNote: Note?
    @Published var unreadCount = 0
    var cancellables = Set<AnyCancellable>()

    init(cwd: String) {
        let p = Pane(cwd: cwd)
        root = .leaf(p)
        focused = p
        p.workspace = self
    }

    var panes: [Pane] { root.panes }

    var displayName: String {
        if let n = customName, !n.isEmpty { return n }
        let t = focused.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return (focused.cwd as NSString).lastPathComponent
    }

    var shortCwd: String {
        let home = NSHomeDirectory()
        return focused.cwd.hasPrefix(home) ? "~" + focused.cwd.dropFirst(home.count) : focused.cwd
    }

    func recount() { unreadCount = panes.filter { $0.unread }.count }
}
