import AppKit
import SwiftUI
import UserNotifications

/// 14.0: the fleet. Other Macs running jmux join this one's sidebar: their agents, what each is doing, and
/// which need you, in one list. Click one to read its screen, allow or deny it, or type to it. Each Mac is
/// added once with the pairing link from its Settings → iPhone, and reached over the same TLS link the
/// iPhone app uses (RemoteClient.swift, shared with ios/), so it only gets what a phone gets.
final class FleetMachine: ObservableObject, Identifiable {
    enum Link: Equatable { case connecting, online, offline(String) }

    let pairing: Pairing
    var id: String { pairing.name }
    var name: String { pairing.name }
    @Published var link: Link = .connecting
    @Published var workspaces: [FleetWorkspace] = []
    @Published var version = ""
    var client: RemoteClient?
    var busy = false
    var failures = 0
    var nextTry = Date.distantPast
    var blocked: Set<String> = []   // pane ids that were waiting last time, to ring once per wait

    init(pairing: Pairing) { self.pairing = pairing }

    var waiting: Int { workspaces.filter { $0.agent == .blocked }.count }
    /// Short enough for the sidebar header: what matters most.
    var headline: String {
        switch link {
        case .connecting: return "Connecting"
        case .offline: return "Offline"
        case .online:
            let n = workspaces.count, w = waiting
            return w > 0 ? "\(w) need\(w == 1 ? "s" : "") you" : n == 0 ? "No agents" : "\(n) agent\(n == 1 ? "" : "s")"
        }
    }
    var summary: String {
        switch link {
        case .connecting: return "Connecting"
        case .offline: return "Offline"
        case .online:
            let n = workspaces.count, w = waiting
            if n == 0 { return "No agents" }
            return "\(n) agent\(n == 1 ? "" : "s")" + (w > 0 ? " · \(w) need\(w == 1 ? "s" : "") you" : "")
        }
    }
}

/// A workspace on another Mac with an agent in it.
struct FleetWorkspace: Identifiable, Equatable {
    let id: String
    let name: String
    let branch: String?
    let agent: AgentState
    let pane: String
    let status: String?
    /// Set when it's one workspace someone shared: "look" or "control".
    var share: String?

    var line: String {
        let s = status.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        return agent.label + (s.map { " · " + $0 } ?? "")
    }

    /// The agent workspaces in a `list-json` reply, the ones that need you first.
    static func parse(_ json: String) -> [FleetWorkspace] {
        guard let arr = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { return [] }
        let order: [AgentState] = [.blocked, .working, .idle]
        let list: [FleetWorkspace] = arr.compactMap { w in
            let panes = w["panes"] as? [[String: Any]] ?? []
            let states = panes.compactMap { ($0["agent"] as? String).flatMap(AgentState.init) }
            guard let a = order.first(where: states.contains) else { return nil }
            let p = panes.first { ($0["agent"] as? String) == a.rawValue } ?? [:]
            let note = w["note"] as? String
            return FleetWorkspace(id: w["id"] as? String ?? "", name: w["name"] as? String ?? "", branch: w["branch"] as? String,
                                  agent: a, pane: p["id"] as? String ?? "",
                                  status: (p["status"] as? String) ?? (a == .blocked ? note : nil), share: w["share"] as? String)
        }
        return list.enumerated().sorted { l, r in
            let a = order.firstIndex(of: l.element.agent)!, b = order.firstIndex(of: r.element.agent)!
            return a != b ? a < b : l.offset < r.offset
        }.map(\.element)
    }
}

final class Fleet: ObservableObject {
    @Published var machines: [FleetMachine] = []
    private let file: URL
    private var timer: Timer?
    /// A remote agent started waiting on you: (machine, workspace).
    var onBlocked: ((FleetMachine, FleetWorkspace) -> Void)?
    var onChange: (() -> Void)?

    init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file) {
            if let list = try? JSONDecoder().decode([Pairing].self, from: d) {
                machines = list.map(FleetMachine.init)
            } else {
                // Keep a copy of a file we cannot read, so the next save cannot destroy it.
                try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            }
        }
    }

    /// The pairing keys are secrets: the file is yours alone.
    private func save() {
        guard let d = try? JSONEncoder().encode(machines.map(\.pairing)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600])
    }

    @discardableResult
    func add(_ link: String) throws -> FleetMachine {
        guard let p = Pairing(link: link) else { throw RemoteError.refused("that isn't a jmux pairing link (jmux://pair?…)") }
        if p.key == RemoteServer.key { throw RemoteError.refused("that's this Mac's own link") }
        if let old = machine(p.name) { old.client?.close(); machines.removeAll { $0 === old } }
        let m = FleetMachine(pairing: p)
        machines.append(m)
        save()
        start()
        poll(m)
        return m
    }

    func remove(_ m: FleetMachine) {
        m.client?.close(); m.client = nil
        machines.removeAll { $0 === m }
        save()
        onChange?()
    }

    func machine(_ name: String) -> FleetMachine? {
        machines.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            ?? machines.first { $0.name.lowercased().hasPrefix(name.lowercased()) && !name.isEmpty }
    }

    func start() {
        guard timer == nil, !machines.isEmpty else { return }
        timer = Timer.scheduledTimer(withTimeInterval: AppState.qa ? 1 : 3, repeats: true) { [weak self] _ in self?.pollAll() }
    }

    func pollAll() { machines.forEach { poll($0) } }

    /// Connect if need be, then fetch its workspaces. One at a time per machine; offline machines back off.
    func poll(_ m: FleetMachine, done: (() -> Void)? = nil) {
        guard !m.busy else { done?(); return }
        if m.client == nil, Date() < m.nextTry { done?(); return }
        m.busy = true
        Task {
            var list: [FleetWorkspace]?
            var why = ""
            do {
                let c = try await self.client(m)
                list = FleetWorkspace.parse(try await c.call(["list-json"], timeout: 6))
            } catch { why = error.localizedDescription }
            DispatchQueue.main.async {
                m.busy = false
                if let list {
                    m.failures = 0
                    if m.link != .online { m.link = .online }
                    if m.workspaces != list { m.workspaces = list }
                    let now = Set(list.filter { $0.agent == .blocked }.map(\.pane))
                    for w in list where w.agent == .blocked && !m.blocked.contains(w.pane) { self.onBlocked?(m, w) }
                    m.blocked = now
                } else {
                    m.client?.close(); m.client = nil
                    m.failures += 1
                    m.nextTry = Date().addingTimeInterval(min(30, pow(2, Double(m.failures - 1))))
                    if m.link != .offline(why) { m.link = .offline(why) }
                    if !m.workspaces.isEmpty { m.workspaces = [] }
                    m.blocked = []
                }
                self.onChange?()
                done?()
            }
        }
    }

    /// The machine's connection: straight to host:port from the link, then by Bonjour name if that fails.
    private func client(_ m: FleetMachine) async throws -> RemoteClient {
        if let c = m.client { return c }
        var routes: [RemoteClient.Route] = m.pairing.host.isEmpty ? [] : [.direct]
        if !AppState.qa { routes.append(.bonjour) }
        var last: Error = RemoteError.closed
        for r in routes {
            let c = RemoteClient(pairing: m.pairing)
            do {
                try await c.connect(r)
                let hello = try await c.call(["hello", RemoteServer.serviceName], timeout: 5)
                c.onClose = { [weak m, weak c] _ in DispatchQueue.main.async { if let m, m.client === c { m.client = nil } } }
                await MainActor.run {
                    m.client = c
                    m.version = hello.split(separator: "\t").first.map { String($0).replacingOccurrences(of: "jmux ", with: "") } ?? ""
                }
                return c
            } catch { c.close(); last = error }
        }
        throw last
    }

    /// A command on one machine: read, decide, send.
    func call(_ m: FleetMachine, _ args: [String], done: @escaping (String) -> Void) {
        Task {
            var out: String
            do { out = try await self.client(m).call(args, timeout: 8) } catch { out = "error: \(m.name): \(error.localizedDescription)" }
            DispatchQueue.main.async {
                done(out)
                // What it did shows in the list straight away.
                if args.first != "read" { self.poll(m) }
            }
        }
    }
}

// MARK: - Socket and CLI

extension AppDelegate {
    /// fleet [list] | machines | add <link> | remove <name> | read <machine> <pane> | decide <machine> allow|deny|reply <pane> [text]
    /// | send <machine> <pane> <text> | show <machine> <pane> | tick
    func fleetCommand(_ f: [String], reply: @escaping (String) -> Void) {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        let fleet = state.fleet
        func flat(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        func link(_ m: FleetMachine) -> String {
            switch m.link { case .online: return "online"; case .connecting: return "connecting"; case .offline: return "offline" }
        }
        switch a(1) {
        case "", "list":
            return reply(fleet.machines.flatMap { m in
                m.workspaces.map { w in [m.name, w.name, w.agent.rawValue, w.pane, flat(w.status ?? "")].joined(separator: "\t") }
            }.joined(separator: "\n"))
        case "machines":
            return reply(fleet.machines.map { m in
                var why = ""
                if case .offline(let s) = m.link { why = flat(s) }
                return [m.name, link(m), m.version, String(m.workspaces.count), String(m.waiting), why].joined(separator: "\t")
            }.joined(separator: "\n"))
        case "add":
            do { return reply("added\t\(try fleet.add(a(2)).name)") } catch { return reply("error: \(error.localizedDescription)") }
        case "tick":
            let g = DispatchGroup()
            fleet.machines.forEach { m in g.enter(); fleet.poll(m) { g.leave() } }
            return g.notify(queue: .main) { reply("ok") }
        default: break
        }
        guard let m = fleet.machine(a(2)), !a(2).isEmpty else { return reply("error: no machine \(a(2))") }
        switch a(1) {
        case "remove": fleet.remove(m); reply("removed\t\(m.name)")
        case "read": fleet.call(m, ["read", a(3), a(4).isEmpty ? "60" : a(4)], done: reply)
        case "decide": fleet.call(m, ["decide", a(3), a(4), a(5)], done: reply)
        case "send": fleet.call(m, ["send", a(4), a(3)], done: reply)
        case "comment": fleet.call(m, ["comment", a(3), a(4)], done: reply)
        case "show":
            guard let w = m.workspaces.first(where: { $0.pane == a(3) || $0.name.caseInsensitiveCompare(a(3)) == .orderedSame })
            else { return reply("error: no agent \(a(3)) on \(m.name)") }
            showFleetPane(m, w); reply("ok")
        default: reply("error: fleet [list|machines|add|remove|read|decide|send|comment|show|tick]")
        }
    }

    func showFleetPane(_ m: FleetMachine, _ w: FleetWorkspace) {
        fleetWindow?.close()
        let wc = FleetPaneWindowController(fleet: state.fleet, machine: m, workspace: w)
        fleetWindow = wc
        if AppState.qa { wc.window?.setFrameOrigin(NSPoint(x: -9000, y: -7000)); wc.window?.orderBack(nil) }
        else { wc.showWindow(nil); wc.window?.makeKeyAndOrderFront(nil) }
    }
}

extension AppState {
    /// A remote agent started waiting: a notification, like a local one, and an event for automations.
    func fleetBlocked(_ m: FleetMachine, _ w: FleetWorkspace) {
        emit("fleet-blocked", detail: [m.name, w.name, w.status ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        guard !AppState.qa else { return }
        let c = UNMutableNotificationContent()
        c.title = w.name
        c.subtitle = "Needs you on \(m.name)"
        c.body = w.status ?? ""
        c.sound = .default
        c.userInfo = ["fleet": m.name, "pane": w.pane]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "fleet-\(w.pane)", content: c, trigger: nil))
    }
}

// MARK: - Sidebar

/// Below this Mac's workspaces: each other Mac, then its agents. Click to read and answer.
struct FleetSidebar: View {
    @ObservedObject var fleet: Fleet
    var open: (FleetMachine, FleetWorkspace) -> Void

    var body: some View {
        if !fleet.machines.isEmpty {
            VStack(spacing: 2) {
                ForEach(fleet.machines) { m in FleetMachineView(machine: m, fleet: fleet, open: open) }
            }
        }
    }
}

private struct FleetMachineView: View {
    @ObservedObject var machine: FleetMachine
    let fleet: Fleet
    var open: (FleetMachine, FleetWorkspace) -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer").font(.system(size: 9, weight: .semibold))
                Text(machine.name.uppercased()).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Text("·  " + machine.headline.uppercased()).lineLimit(1)
                    .foregroundStyle(machine.waiting > 0 ? Color.orange : Color.secondary)
                Spacer(minLength: 0)
                if machine.link != .online {
                    Circle().fill(machine.link == .connecting ? Color.secondary : Color.red.opacity(0.8)).frame(width: 6, height: 6)
                }
            }
            .font(.system(size: 10, weight: .semibold)).tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
            .contextMenu { Button("Remove \(machine.name) from the Fleet") { fleet.remove(machine) } }
            ForEach(machine.workspaces) { w in
                FleetRow(w: w)
                    .contentShape(Rectangle())
                    .onTapGesture { open(machine, w) }
                    .contextMenu {
                        Button("Open") { open(machine, w) }
                        if w.agent == .blocked, w.share != "look" {
                            Button("Allow") { fleet.call(machine, ["decide", "allow", w.pane]) { _ in } }
                            Button("Deny") { fleet.call(machine, ["decide", "deny", w.pane]) { _ in } }
                        }
                    }
            }
        }
    }
}

private struct FleetRow: View {
    let w: FleetWorkspace
    var color: Color { w.agent == .blocked ? .orange : w.agent == .working ? .green : .secondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(w.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(w.line).font(.system(size: 11, weight: .medium)).foregroundStyle(color == .secondary ? Color.secondary : color)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }
}

// MARK: - A remote agent's window

final class FleetPaneWindowController: NSWindowController {
    convenience init(fleet: Fleet, machine: FleetMachine, workspace: FleetWorkspace) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "\(workspace.name) on \(machine.name)"
        w.appearance = Theme.appearance
        w.isReleasedWhenClosed = false
        w.backgroundColor = Theme.background
        // The title bar takes the terminal's colour, like the main window's; the name sits in the bar at the bottom.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentViewController = NSHostingController(rootView: FleetPaneView(fleet: fleet, machine: machine, start: workspace)
            .environment(\.colorScheme, Theme.isLight ? .light : .dark))
        w.setContentSize(NSSize(width: 760, height: 520))
        w.center()
        self.init(window: w)
    }
}

/// The remote pane's screen, read once a second while open, with Allow, Deny and a line to type into it.
struct FleetPaneView: View {
    let fleet: Fleet
    @ObservedObject var machine: FleetMachine
    let start: FleetWorkspace
    @State private var screen = ""
    @State private var draft = ""
    @State private var error = ""
    @State private var timer: Timer?

    private var w: FleetWorkspace { machine.workspaces.first { $0.id == start.id } ?? start }
    private var gone: Bool { machine.link == .online && !machine.workspaces.contains { $0.id == start.id } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { sv in
                ScrollView {
                    Text(screen.isEmpty ? " " : screen)
                        .font(Font(Theme.font))
                        .foregroundColor(Color(nsColor: Theme.ink))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: screen) { _ in sv.scrollTo("end", anchor: .bottom) }
            }
            .background(Color(nsColor: Theme.background))
            Divider()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(start.name).font(.system(size: 13, weight: .semibold))
                        Text("on \(machine.name)").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Circle().fill(w.agent == .blocked ? Color.orange : w.agent == .working ? Color.green : Color.secondary).frame(width: 6, height: 6)
                        Text(gone ? "Agent finished" : machine.link == .online ? w.line : machine.summary)
                            .font(.system(size: 12, weight: .medium)).lineLimit(1)
                            .foregroundStyle(w.agent == .blocked && !gone ? Color.orange : Color.secondary)
                    }
                }
                Spacer()
                if w.agent == .blocked, !gone, w.share != "look" {
                    Button("Deny") { act(["decide", "deny", w.pane]) }
                    Button("Allow") { act(["decide", "allow", w.pane]) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 14).padding(.top, 10)
            HStack(spacing: 8) {
                TextField(w.share == "look" ? "Comment on \(w.name)" : w.agent == .blocked ? "Tell it what to do instead" : "Type to \(w.name)", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if w.share == "look" { comment() } else { send() } }
                if w.share != nil { Button("Comment", action: comment).disabled(draft.isEmpty).help("Goes to them, not into the terminal") }
                if w.share != "look" { Button("Send", action: send).disabled(draft.isEmpty) }
            }
            .padding(14)
            if !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .frame(minWidth: 520, minHeight: 360)
        .onAppear {
            read()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in read() }
        }
        .onDisappear { timer?.invalidate(); timer = nil }
    }

    private func read() {
        fleet.call(machine, ["read", start.pane, "60"]) { out in
            if out.hasPrefix("error: ") { if machine.link != .online { error = "" }; return }
            if out != screen { screen = out.trimmingCharacters(in: .newlines) }
        }
    }

    private func act(_ args: [String]) {
        fleet.call(machine, args) { out in error = out.hasPrefix("error: ") ? String(out.dropFirst(7)) : "" ; read() }
    }

    private func comment() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        act(["comment", w.pane, t])
    }

    /// A blocked agent gets it as its answer; a working or idle one gets it typed, with Return.
    private func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        if w.agent == .blocked { act(["decide", "reply", w.pane, t]) } else { act(["send", t + "\\r", w.pane]) }
    }
}

// MARK: - Settings

/// Settings → Fleet: the other Macs in this one's sidebar.
struct FleetSection: View {
    @ObservedObject var fleet: Fleet
    @State private var link = ""
    @State private var error = ""

    var body: some View {
        Section {
            ForEach(fleet.machines) { m in FleetSettingsRow(machine: m) { fleet.remove(m) } }
            HStack {
                TextField("Paste another Mac's pairing link", text: $link).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Add Mac", action: add).disabled(link.isEmpty)
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
        } header: { Text("Fleet") } footer: {
            Text("On the other Mac, turn on Settings → iPhone and click Copy Link. Its agents then show in this sidebar, where you can read, answer and type to them.").font(.caption)
        }
    }

    private func add() {
        do { try fleet.add(link); link = ""; error = "" } catch let e {
            let s = e.localizedDescription
            error = s.prefix(1).uppercased() + s.dropFirst() + "."
        }
    }
}

private struct FleetSettingsRow: View {
    @ObservedObject var machine: FleetMachine
    var remove: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "desktopcomputer")
            VStack(alignment: .leading, spacing: 2) {
                Text(machine.name)
                Text(machine.summary + (machine.version.isEmpty ? "" : " · jmux \(machine.version)")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", action: remove)
        }
    }
}
