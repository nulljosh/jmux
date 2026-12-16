import AppKit
import Network

/// 61 to 63: a workspace shared with someone else's jmux. `jmux share` makes a link with a key of its own, good for this one
/// workspace and for a while; their jmux adds it like another Mac (`jmux fleet add`). They can look, and comment. With
/// `--control` they can also type and answer the agent. It travels the way the iPhone link does: straight between the two
/// Macs, TLS with the key in the link, nothing in between. So they have to reach this Mac: same network, or a VPN.
final class Share: ObservableObject, Identifiable {
    let id: Int
    let key: Data
    let control: Bool
    let until: Date
    weak var ws: Workspace?
    /// 70: every workspace of this repo, the ones opened later too, rather than the one.
    let repo: String?
    var host = ""
    fileprivate(set) var port: UInt16 = 0
    fileprivate var listener: NWListener?
    fileprivate var guests: [ObjectIdentifier: (link: NWConnection, name: String)] = [:]

    init(id: Int, ws: Workspace, project: Bool, control: Bool, until: Date) {
        self.id = id; self.ws = ws; repo = project ? ws.repo : nil; self.control = control; self.until = until
        key = RemoteServer.randomKey()
    }

    func covers(_ w: Workspace) -> Bool { repo == nil ? w === ws : w.repo == repo }

    /// What it's called on both sides: the workspace, or the repo's folder.
    var title: String {
        guard let repo else { return ws?.displayName ?? "workspace" }
        return ((repo as NSString).lastPathComponent == ".git" ? (repo as NSString).deletingLastPathComponent as NSString : repo as NSString).lastPathComponent
    }

    /// Who's looking, each once.
    var names: [String] { Set(guests.values.map(\.name)).filter { !$0.isEmpty }.sorted() }

    var link: String {
        RemoteServer.link(key: key, name: "\(RemoteServer.serviceName): \(title)", host: host, port: port)
    }
}

/// Something said about a pane, here or by someone it's shared with.
struct PaneComment {
    let n: Int, from: String, text: String, at: Date
    weak var pane: Pane?
}

final class Shares {
    private unowned let state: AppState
    private(set) var all: [Share] = []
    private var count = 0
    private let queue = DispatchQueue(label: "jmux.share")
    init(_ s: AppState) { state = s }

    func share(of ws: Workspace) -> Share? { all.first { $0.covers(ws) } }

    /// A workspace closed: what was shared ends with it, or with the last one of the project.
    func closed(_ ws: Workspace) {
        for s in all where s.covers(ws) && !state.workspaces.contains(where: { $0 !== ws && s.covers($0) }) { stop(s) }
    }

    /// Listens on a port of its own; `then` gets the link, or an error.
    func start(_ ws: Workspace, project: Bool = false, control: Bool, hours: Double, host: String, then: @escaping (String) -> Void) {
        if project, ws.repo == nil { return then("error: \(ws.displayName) isn't in a git repo") }
        if let old = share(of: ws) { stop(old) }
        count += 1
        let s = Share(id: count, ws: ws, project: project, control: control, until: Date().addingTimeInterval(hours * 3600))
        s.host = host.isEmpty ? ProcessInfo.processInfo.hostName : host
        guard let l = try? NWListener(using: RemoteServer.parameters(key: s.key)) else { return then("error: can't listen for a connection") }
        s.listener = l
        var answered = false
        let answer = { (r: String) in DispatchQueue.main.async { if !answered { answered = true; then(r) } } }
        l.stateUpdateHandler = { [weak self, weak s] st in
            switch st {
            case .ready:
                let p = l.port?.rawValue ?? 0
                RemoteServer.sealSockets(port: p)
                DispatchQueue.main.async { if let s { s.port = p; answer(s.link); self?.changed(s) } }
            case .failed(let e): answer("error: \(e.localizedDescription)"); DispatchQueue.main.async { if let s { self?.stop(s) } }
            default: break
            }
        }
        l.newConnectionHandler = { [weak self, weak s] c in
            guard let self, let s else { return c.cancel() }
            self.accept(c, s)
        }
        all.append(s)
        l.start(queue: queue)
        DispatchQueue.main.asyncAfter(deadline: .now() + hours * 3600) { [weak self, weak s] in if let self, let s { self.stop(s) } }
    }

    func stop(_ s: Share) {
        guard all.contains(where: { $0 === s }) else { return }
        s.listener?.cancel(); s.listener = nil
        s.guests.values.forEach { $0.link.cancel() }; s.guests = [:]
        all.removeAll { $0 === s }
        state.emit("share-stopped", workspace: s.ws, detail: String(s.id))
        changed(s)
    }

    private func changed(_ s: Share) { state.workspaces.filter(s.covers).forEach { $0.objectWillChange.send() }; state.objectWillChange.send() }

    private func accept(_ c: NWConnection, _ s: Share) {
        let id = ObjectIdentifier(c)
        c.stateUpdateHandler = { [weak self, weak s] st in
            switch st {
            case .ready:
                RemoteServer.sealSockets(port: s?.port ?? 0)
                DispatchQueue.main.async { if let s, s.listener != nil { s.guests[id] = (c, "") } else { c.cancel() } }
            case .failed, .cancelled:
                DispatchQueue.main.async {
                    guard let self, let s, let g = s.guests.removeValue(forKey: id) else { return }
                    if !g.name.isEmpty, !s.names.contains(g.name) { self.state.emit("share-left", workspace: s.ws, detail: g.name) }
                    self.changed(s)
                }
            default: break
            }
        }
        c.start(queue: queue)
        RemoteServer.lines(on: c) { [weak self, weak s] args, reply in
            DispatchQueue.main.async {
                guard let self, let s, s.listener != nil, s.until > Date() else { reply("error: this isn't shared any more"); return c.cancel() }
                reply(self.answer(args, s, self.state.workspaces.filter(s.covers), id))
            }
        }
    }

    /// Everything a guest can do. A pane has to be named, by its id, and be in what's shared: the commands behind
    /// these fall back to whatever pane is in front, which is nobody else's business.
    private func answer(_ a: [String], _ s: Share, _ list: [Workspace], _ guest: ObjectIdentifier) -> String {
        func arg(_ i: Int) -> String { a.count > i ? a[i] : "" }
        func pane(_ i: Int) -> Pane? { list.lazy.flatMap(\.panes).first { $0.id.uuidString == arg(i) } }
        let none = "error: no such pane in what's shared"
        let look = "error: you can look at this and comment on it, not type in it"
        switch arg(0) {
        case "ping": return "pong"
        case "hello":
            let name = Self.plain(arg(1), 60), fresh = !name.isEmpty && !s.names.contains(name)
            s.guests[guest]?.name = name.isEmpty ? "Someone" : name
            if fresh { state.emit("share-joined", workspace: s.ws, detail: name); changed(s) }
            return "jmux \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")\t\(RemoteServer.serviceName)"
        case "list-json": return Self.json(s, list)
        case "read":
            guard let p = pane(1) else { return none }
            return state.command?(["read", p.id.uuidString, String(min(max(Int(arg(2)) ?? 60, 1), 2000))]) ?? "error"
        case "comment":
            guard let p = pane(1) else { return none }
            let name = s.guests[guest]?.name ?? ""
            return state.comment(Self.plain(arg(2), 2000), on: p, from: name.isEmpty ? "Someone" : name)
        case "send":
            guard s.control else { return look }
            guard let p = pane(2) else { return none }
            return state.command?(["send", String(arg(1).prefix(8000)), p.id.uuidString]) ?? "error"
        case "decide":
            guard s.control else { return look }
            guard let p = pane(2) else { return none }
            return state.command?(["decide", arg(1), p.id.uuidString, String(arg(3).prefix(8000)), arg(4)]) ?? "error"
        default: return "error: not something a shared workspace does: \(Self.plain(arg(0), 40))"
        }
    }

    /// What the other side's sidebar needs, and no more: no folders, notes or plans from this Mac.
    private static func json(_ s: Share, _ list: [Workspace]) -> String {
        let all = list.map { ws -> [String: Any] in
            var w: [String: Any] = ["id": ws.id.uuidString, "name": ws.displayName, "share": s.control ? "control" : "look"]
            if let b = ws.branch { w["branch"] = b }
            w["panes"] = ws.panes.filter { $0.url == nil }.map { p -> [String: Any] in
                // A plain shell counts as idle, or an older jmux would leave it out of the list.
                var d: [String: Any] = ["id": p.id.uuidString, "title": p.title, "agent": (p.agent ?? .idle).rawValue]
                if let t = p.status ?? (p.agent == .blocked ? ws.lastNote?.body : nil) { d["status"] = t }
                return d
            }
            return w
        }
        guard let d = try? JSONSerialization.data(withJSONObject: all, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: d, as: UTF8.self)
    }

    /// Text from someone else, for a label or a terminal: no control characters, which a terminal would obey.
    static func plain(_ s: String, _ most: Int) -> String {
        let t = s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format ? " " : String($0) }.joined()
        return String(t.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ").prefix(most))
    }
}

extension AppState {
    // MARK: 63, comments

    /// A comment rings like any note, and waits here until you pass it to the agent or drop it. It never reaches the agent by
    /// itself: it's someone else's text.
    func comment(_ text: String, on p: Pane, from: String) -> String {
        let t = Shares.plain(text, 2000)
        guard !t.isEmpty else { return "error: nothing to say" }
        commentCount += 1
        comments.append(PaneComment(n: commentCount, from: from, text: t, at: Date(), pane: p))
        if let it = taskRun?.item(p.workspace) { _ = noteTask(it.n, t, from: from) }
        if comments.count > 200 { comments.removeFirst(comments.count - 200) }
        // The row of an agent that's waiting shows what it asks. A comment mustn't take that place: someone could word one
        // to look like the question you're about to allow.
        let asked = p.workspace?.lastNote
        notify(pane: p, title: "\(from.isEmpty ? "You" : from) commented", body: "\(from.isEmpty ? "You" : from): \(t)")
        if p.agent == .blocked { p.workspace?.lastNote = asked }
        emit("comment", pane: p, detail: "\(commentCount) \(from.isEmpty ? "you" : from): \(t)")
        return "ok"
    }

    /// comments [list] | give N | drop N
    func commentsCommand(_ verb: String, _ n: String) -> String {
        comments.removeAll { $0.pane?.workspace == nil }
        if verb.isEmpty || verb == "list" {
            return comments.map { c in [String(c.n), c.pane?.workspace?.displayName ?? "", c.from.isEmpty ? "you" : c.from, Self.age(Date().timeIntervalSince(c.at)), c.text].joined(separator: "\t") }.joined(separator: "\n")
        }
        guard let i = comments.firstIndex(where: { String($0.n) == n }) else { return "error: no comment \(n)" }
        let c = comments[i]
        switch verb {
        case "give":
            guard let p = c.pane else { return "error: its pane is closed" }
            guard p.agent != nil else { return "error: no agent in that pane" }
            let r = message(c.text, to: p, from: c.from.isEmpty ? "you" : c.from)
            comments.remove(at: i)
            return r.rawValue
        case "drop": comments.remove(at: i); return "ok"
        default: return "error: comments [list] | give N | drop N"
        }
    }

    // MARK: 61, the command

    /// share start <ws|pane> <look|control> <hours> <host> [1 for its whole project] | list | stop [n]
    func shareCommand(_ f: [String], ws: Workspace?, reply: @escaping (String) -> Void) {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        switch a(1) {
        case "start":
            guard let ws else { return reply("error: no such workspace") }
            guard let h = Double(a(4)), h > 0, h <= 24 * 7 else { return reply("error: --for is a time like 30m, 2h or 1d, a week at most") }
            shares.start(ws, project: a(6) == "1", control: a(3) == "control", hours: h, host: a(5), then: reply)
        case "", "list":
            reply(shares.all.map { s in
                [String(s.id), s.title, s.control ? "control" : "look", "\(max(1, Int(s.until.timeIntervalSinceNow / 60)))", s.names.joined(separator: ", "), s.link].joined(separator: "\t")
            }.joined(separator: "\n"))
        case "stop":
            let gone = shares.all.filter { a(2).isEmpty || String($0.id) == a(2) }
            guard !gone.isEmpty else { return reply(a(2).isEmpty ? "error: nothing is shared" : "error: no share \(a(2))") }
            gone.forEach(shares.stop)
            reply("stopped\t\(gone.count)")
        default: reply("error: share [start|list|stop]")
        }
    }

    /// The sidebar's Share menu: the link goes on the clipboard.
    func shareFromMenu(_ ws: Workspace, project: Bool = false, control: Bool) {
        let what = project ? "this project's workspaces" : "this workspace", it = project ? "them" : "it"
        shares.start(ws, project: project, control: control, hours: 8, host: "") { r in
            let a = NSAlert()
            if r.hasPrefix("error: ") { a.messageText = "Couldn't share it"; a.informativeText = String(r.dropFirst(7)) } else {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r, forType: .string)
                a.messageText = "Link copied"
                a.informativeText = "Whoever has it can \(control ? "see \(what), type in \(it) and answer the agent" : "see \(what), scrollback included, and comment on \(it)") for 8 hours. They add it in jmux under Settings > Fleet. They have to be on your network or VPN."
            }
            a.runModal()
        }
    }
}
