import SwiftUI

@MainActor
struct Sidebar: View {
    @ObservedObject var state: AppState
    @State private var renaming: Workspace?
    @State private var draft = ""
    @State private var dragging: Workspace?

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 34) // titlebar: traffic lights + toolbar
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(state.workspaces.enumerated()), id: \.element.id) { i, ws in
                        if ws.group == nil, i > 0, state.workspaces[i - 1].group != nil {
                            // A group ended: a rule, so what follows doesn't read as part of it.
                            Divider().padding(.horizontal, 8).padding(.vertical, 6)
                        }
                        if let g = ws.group, i == 0 || state.workspaces[i - 1].group != g {
                            Text(g.uppercased() + taskProgress(g))
                                .font(.system(size: 10, weight: .semibold)).tracking(0.6)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.top, i == 0 ? 2 : 10).padding(.bottom, 2)
                        }
                        Row(ws: ws, index: i, selected: state.selected === ws, shared: state.shares.share(of: ws), renaming: renaming === ws, draft: $draft,
                            openPort: { state.openPort($0, in: ws) }) {
                            renaming = nil
                            state.rename(ws, draft)
                            if state.selected === ws { state.focus(ws.focused) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { state.select(ws) }
                        .onDrag {
                            dragging = ws
                            return NSItemProvider(object: ws.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: ReorderDrop(target: ws, state: state, dragging: $dragging))
                        .contextMenu {
                            Button("Rename…") { draft = ws.displayName; renaming = ws }
                            PluginMenus(ws: ws, state: state)
                            if state.isPlanner(ws), let plan = state.taskPlan {
                                Button("Start Tasks") { _ = state.startPlan() }.disabled(plan.state != .ready)
                                Button("Open Plan") { _ = state.openPreview(plan.file, in: ws) }
                                Divider()
                            }
                            if let it = state.taskRun?.item(ws) {
                                Button("Merge Task") { _ = state.mergeTask(it.n) }.disabled(it.state != .done)
                                Button("Try Again") { _ = state.retryTask(it.n, agent: nil, fresh: false) }.disabled([.merged, .queued].contains(it.state))
                                Button("Start Over") { if Self.confirmDiscard(it.text) { _ = state.retryTask(it.n, agent: nil, fresh: true) } }.disabled([.merged, .queued].contains(it.state))
                                Button("Discard Task…") { if Self.confirmDiscard(it.text) { _ = state.discardTask(it.n) } }
                                Divider()
                            }
                            Button(ws.pinned ? "Unpin" : "Pin to Top") { state.setPinned(ws, !ws.pinned) }
                            ColorAndGroupMenus(ws: ws, state: state, groups: state.groups)
                            Button("Split Right") { state.select(ws); state.split(vertical: false) }
                            Button("Split Down") { state.select(ws); state.split(vertical: true) }
                            if let s = state.shares.share(of: ws) {
                                Button("Stop Sharing") { state.shares.stop(s) }
                            } else {
                                Menu("Share") {
                                    Button("Let Someone Look…") { state.shareFromMenu(ws, control: false) }
                                    Button("Let Someone Type…") { state.shareFromMenu(ws, control: true) }
                                    if state.workspaces.contains(where: { $0 !== ws && $0.repo != nil && $0.repo == ws.repo }) {
                                        Divider()
                                        Button("Let Someone Look at the Whole Project…") { state.shareFromMenu(ws, project: true, control: false) }
                                    }
                                }
                            }
                            Divider()
                            Button("Close Workspace") { state.closeWorkspace(ws) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                FleetSidebar(fleet: state.fleet) { m, w in (NSApp.delegate as? AppDelegate)?.showFleetPane(m, w) }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
            PlanMeterView(state: state, meter: state.meter)

        }
        .background(Color(nsColor: Theme.sidebar))
        .onReceive(NotificationCenter.default.publisher(for: .renameWorkspace)) { _ in
            if let s = state.selected { draft = s.displayName; renaming = s }
        }
    }
}

/// The Colour and Group submenus. The current choice is read here, in `body`, and passed down as a value:
/// read inside the ForEach, SwiftUI never sees it change, and the tick stays where it first was.
struct ColorAndGroupMenus: View {
    @ObservedObject var ws: Workspace
    let state: AppState
    let groups: [String]

    var body: some View {
        let color = ws.color, group = ws.group
        Menu("Colour") {
            ForEach(Workspace.colors, id: \.self) { c in
                Toggle(c.capitalized, isOn: Binding(get: { color == c }, set: { _ in state.setColor(ws, c) }))
            }
            Divider()
            Toggle("None", isOn: Binding(get: { color == nil }, set: { _ in state.setColor(ws, nil) }))
        }
        Menu("Group") {
            ForEach(groups, id: \.self) { g in
                Toggle(g, isOn: Binding(get: { group == g }, set: { _ in state.setGroup(ws, g) }))
            }
            Button("New Group…") { if let g = Sidebar.askGroupName() { state.setGroup(ws, g) } }
            if group != nil { Divider(); Button("Remove from Group") { state.setGroup(ws, nil) } }
        }
    }
}

extension Sidebar {
    /// " · 2 OF 5 DONE" after a task run's group name.
    func taskProgress(_ g: String) -> String {
        guard let r = state.taskRun, r.group == g else { return "" }
        if r.bench { return "  ·  \(r.items.filter { $0.state == .discarded }.count) OF \(r.items.count) RUN" + (r.cost >= 0.005 ? "  ·  \(TaskLimits.money(r.cost))" : "") }
        let live = r.items.filter { $0.state != .discarded }.count
        return "  ·  \(r.doneCount) OF \(live) DONE" + (r.paused ? "  ·  PAUSED" : "") + (r.cost >= 0.005 ? "  ·  \(TaskLimits.money(r.cost))" : "")
    }

    static func confirmDiscard(_ task: String) -> Bool {
        let a = NSAlert()
        a.messageText = "Discard this task's work?"
        a.informativeText = "\(task)\n\nIts workspace closes and its worktree and branch are deleted."
        a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
        a.buttons.first?.hasDestructiveAction = true
        return a.runModal() == .alertFirstButtonReturn
    }

    /// A small sheet-less prompt for a new group's name.
    static func askGroupName() -> String? {
        let a = NSAlert()
        a.messageText = "New Group"
        a.informativeText = "Workspaces in a group sit together in the sidebar."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 22))
        f.placeholderString = "Frontend"
        a.accessoryView = f
        a.addButton(withTitle: "Create"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let s = f.stringValue.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
}

extension Color {
    /// The sidebar's colour names.
    static func named(_ n: String) -> Color {
        switch n {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "teal": return .teal
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        default: return .gray
        }
    }
}

@MainActor
private struct Row: View {
    @ObservedObject var ws: Workspace
    let index: Int
    let selected: Bool
    let shared: Share?
    let renaming: Bool
    @Binding var draft: String
    let openPort: (Int) -> Void
    let commit: () -> Void
    @FocusState private var fieldFocused: Bool

    // Selected rows are a solid accent card; everything inside switches to white.
    private var primary: Color { selected ? .white : Color.primary.opacity(0.88) }
    private var secondary: Color { selected ? Color.white.opacity(0.72) : .secondary }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(badgeFill)
                    // A ring keeps the colour readable on the accent card, even blue on blue.
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.white.opacity(selected && ws.color != nil && ws.unreadCount == 0 ? 0.9 : 0), lineWidth: 1.5))
                Text(index < 9 ? "\(index + 1)" : "·")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(badgeText)
            }
            .frame(width: 18, height: 18)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                if renaming {
                    TextField("Name", text: $draft, onCommit: commit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(primary.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(primary.opacity(0.35), lineWidth: 1))
                        .focused($fieldFocused)
                        .onAppear {
                            // Pull focus off the terminal, then select the old name so typing replaces it.
                            DispatchQueue.main.async {
                                NSApp.keyWindow?.makeFirstResponder(nil)
                                fieldFocused = true
                                DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                            }
                        }
                } else {
                    HStack(spacing: 6) {
                        Text(ws.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if ws.broadcast && ws.panes.count > 1 {
                            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.orange).help("Typing goes to every pane")
                        }
                        if ws.panes.contains(where: { $0.recorder != nil }) {
                            Image(systemName: "record.circle").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.red).help("Recording")
                        }
                        if !ws.overlaps.isEmpty {
                            HStack(spacing: 2) { Image(systemName: "doc.on.doc.fill"); Text("\(ws.overlaps.count)") }
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Color.orange)
                                .help("Changed in another worktree too:\n" + ws.overlaps.prefix(12).joined(separator: "\n"))
                        }
                        if let s = shared {
                            HStack(spacing: 2) {
                                Image(systemName: "person.2.fill")
                                if !s.names.isEmpty { Text("\(s.names.count)") }
                            }
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.accentColor)
                            .help(s.names.isEmpty ? "Shared; nobody is here yet" : "Shared with \(s.names.joined(separator: ", "))")
                        }
                        if ws.inWindow && !ws.quick {
                            Image(systemName: "macwindow").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(secondary.opacity(0.8)).help("In its own window")
                        }
                        if ws.pinned {
                            Image(systemName: "pin.fill").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(secondary.opacity(0.8)).rotationEffect(.degrees(45)).help("Pinned")
                        }
                        if ws.panes.count > 1 {
                            HStack(spacing: 2) {
                                Image(systemName: ws.zoomed != nil ? "arrow.up.left.and.arrow.down.right" : "square.split.2x1")
                                Text("\(ws.panes.count)")
                            }
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(secondary.opacity(0.8))
                            .help(ws.zoomed != nil ? "Zoomed" : "Panes")
                        }
                    }
                }
                HStack(spacing: 4) {
                    if let b = ws.branch {
                        Image(systemName: ws.worktree ? "arrow.triangle.pull" : "arrow.triangle.branch").font(.system(size: 9, weight: .semibold))
                            .help(ws.worktree ? "Git worktree" : "Branch")
                        Text(b + (ws.dirty ? "*" : "")).lineLimit(1)
                        if let pr = ws.pr {
                            Text("#\(String(pr.number))")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 4).padding(.vertical, 0.5)
                                .background(Capsule().fill(selected ? Color.white.opacity(0.22) : prColor(pr).opacity(0.18)))
                                .foregroundStyle(selected ? Color.white : prColor(pr))
                                .help("Pull request #\(String(pr.number)) · \(pr.state.lowercased())")
                        }
                        if ws.branch.map({ $0.replacingOccurrences(of: "/", with: "-") != ws.folderName }) ?? true { Text("·") }
                    }
                    // With a branch, the folder name is enough; without one, show where you are.
                    // A worktree's folder is named after its branch: once is enough.
                    if ws.branch.map({ $0.replacingOccurrences(of: "/", with: "-") != ws.folderName }) ?? true {
                        Text(ws.branch == nil ? ws.shortCwd : ws.folderName).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(secondary)
                if !ws.ports.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(ws.ports.prefix(4), id: \.self) { port in
                            Button { openPort(port) } label: {
                                Text(":" + String(port))
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(selected ? Color.white.opacity(0.2) : Color.green.opacity(0.16)))
                                    .foregroundStyle(selected ? Color.white : Color.green.opacity(0.9))
                            }
                            .buttonStyle(.plain)
                            .help("Open localhost:\(String(port)) in a browser pane")
                        }
                        if ws.ports.count > 4 { Text("+\(ws.ports.count - 4)").font(.system(size: 10)).foregroundStyle(secondary) }
                    }
                }
                PluginBadges(badges: ws.plugins, selected: selected)
                status
                if let v = ws.panes.lazy.compactMap(\.progress).first {
                    ProgressView(value: v)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .tint(selected ? .white : .accentColor)
                        .help("\(Int((v * 100).rounded()))%")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor : Color.clear)
        )
    }

    private func prColor(_ pr: PullRequest) -> Color {
        switch pr.state {
        case "MERGED": return .purple
        case "CLOSED": return .red
        case "DRAFT": return .gray
        default: return .green
        }
    }

    private var blocked: Bool { ws.panes.contains { $0.agent == .blocked } }
    private var badgeFill: Color {
        if selected {
            if ws.unreadCount > 0 { return .white }
            return ws.color.map(Color.named) ?? Color.white.opacity(0.22)
        }
        if blocked { return Color.orange }
        if ws.unreadCount > 0 { return Color.accentColor }
        return ws.color.map { Color.named($0).opacity(0.85) } ?? Color.primary.opacity(0.07)
    }
    private var badgeText: Color {
        if selected { return ws.unreadCount > 0 ? Color.accentColor : .white }
        return ws.unreadCount > 0 || blocked || ws.color != nil ? .white : .secondary
    }

    /// One line under the path: unread note › agent state › running command › last (read) note.
    @ViewBuilder private var status: some View {
        let agents = ws.agentPanes
        if agents.first?.agent == .blocked {
            // A blocked agent outranks everything: it is waiting on you. Say why when a note says so.
            let why = agents.count == 1 && ws.unreadCount > 0 ? ws.lastNote.map { $0.body.isEmpty ? $0.title : $0.body } : nil
            statusText(why.map { "Needs you · \($0)" } ?? Self.agentSummary(agents, name: ws.displayName),
                       dot: selected ? .white : AgentState.blocked.color,
                       color: selected ? .white : AgentState.blocked.color, weight: .medium, since: agents.first?.agentSince)
        } else if let h = ws.panes.first(where: { $0.held != nil })?.held {
            // Held near the plan's limit: it goes by itself after the reset.
            statusText("Held until the reset · \(h)", dot: selected ? .white : .purple,
                       color: selected ? .white : .purple, weight: .medium)
        } else if let t = ws.taskNote {
            let tint: Color = t.hasPrefix("Merge conflict") || t.hasPrefix("Check failed") ? .red
                : t.hasPrefix("Stopped") || t.hasPrefix("Interrupted") || t.hasPrefix("Not merged") ? .orange : t.hasPrefix("Checking") ? .accentColor : .green
            statusText(t, dot: selected ? .white : tint, color: selected ? .white : tint, weight: .medium)
        } else if let n = ws.lastNote, ws.unreadCount > 0 {
            statusText(n.body.isEmpty ? n.title : n.body, dot: selected ? .white : .accentColor,
                       color: selected ? .white : .accentColor, weight: .medium)
        } else if agents.isEmpty, let s = ws.panes.lazy.compactMap(\.status).first {
            statusText(s, dot: selected ? .white : .green, color: secondary, weight: .regular)
        } else if let top = agents.first?.agent {
            statusText(Self.agentSummary(agents, name: ws.displayName), dot: selected ? .white : top.color,
                       color: top == .blocked && !selected ? top.color : secondary, weight: top == .blocked ? .medium : .regular, since: agents.first?.agentSince)
        } else if ws.focused.running {
            let cmd = ws.focused.title.trimmingCharacters(in: .whitespaces)
            statusText(cmd.isEmpty || cmd == ws.displayName ? "Running" : "Running · \(cmd)",
                       dot: selected ? .white : .green, color: secondary, weight: .regular)
        } else if let n = ws.lastNote {
            statusText(n.body.isEmpty ? n.title : n.body, dot: nil, color: secondary.opacity(0.85), weight: .regular)
        }
    }

    /// "Working · fix the tests" for one agent; "1 needs you · 2 working" for several.
    static func agentSummary(_ agents: [Pane], name: String) -> String {
        guard agents.count > 1 else {
            guard let p = agents.first, let a = p.agent else { return "" }
            let t = p.status ?? p.title.trimmingCharacters(in: .whitespaces)
            return t.isEmpty || t == name ? a.label : "\(a.label) · \(t)"
        }
        return AgentState.allCases.compactMap { s in
            let n = agents.filter { $0.agent == s }.count
            return n == 0 ? nil : "\(n) \(s.label.lowercased())"
        }.joined(separator: " · ")
    }

    private func statusText(_ text: String, dot: Color?, color: Color, weight: Font.Weight, since: Date? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 } }
            Text(text)
                .font(.system(size: 11, weight: weight))
                .foregroundStyle(color)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let since {
                // Its own clock, so a wait keeps counting while nothing else changes.
                TimelineView(.periodic(from: since, by: 60)) { t in
                    Text(AppState.age(t.date.timeIntervalSince(since)))
                        .font(.system(size: 10, weight: weight).monospacedDigit()).foregroundStyle(color)
                        .help("In this state since \(since.formatted(date: .omitted, time: .shortened))")
                }
            }
        }
    }
}

/// One blocked agent in the notifications panel: why it stopped, and Allow / Deny / a reply.
@MainActor
private struct DecisionRow: View {
    @ObservedObject var state: AppState
    let pane: Pane
    let close: () -> Void
    @State private var reply = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pane.workspace?.displayName ?? "Agent").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if case let why = state.lastEvent(pane), !why.isEmpty {
                        Text(why).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Button("Show") { state.reveal(pane); close() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                TextField("Reply…", text: $reply, onCommit: {
                    guard !reply.isEmpty else { return }
                    state.decide(pane, .reply(reply)); reply = ""
                })
                .textFieldStyle(.roundedBorder).font(.system(size: 11)).controlSize(.small)
                Button("Deny") { state.decide(pane, .deny) }.controlSize(.small)
                Button("Allow") { state.decide(pane, .allow) }.controlSize(.small).keyboardShortcut(.defaultAction)
            }
            .padding(.leading, 15)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

@MainActor
struct NotesPanel: View {
    @ObservedObject var state: AppState
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Notifications").font(.system(size: 13, weight: .semibold))
                Spacer()
                if !state.notes.isEmpty {
                    Button("Mark All Read") { state.clearNotes() }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.system(size: 12))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if !state.waiting.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Waiting on you").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
                    ForEach(state.waiting) { p in DecisionRow(state: state, pane: p, close: close) }
                }
                Divider()
            }
            if state.notes.isEmpty && state.waiting.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "bell.slash").font(.system(size: 20)).foregroundStyle(.tertiary)
                    Text("Nothing needs you").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.notes) { n in
                            Button {
                                if let p = n.pane { state.reveal(p) }
                                close()
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(n.pane?.unread == true ? Color.accentColor : Color.clear)
                                        .frame(width: 7, height: 7).padding(.top, 5)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(n.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                            Spacer()
                                            Text(n.date, style: .relative).font(.system(size: 10)).foregroundStyle(.tertiary)
                                        }
                                        if !n.body.isEmpty {
                                            Text(n.body).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
                                        }
                                        Text(n.workspaceName).font(.system(size: 10)).foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 29)
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 320)
    }
}

/// Buttons that sit next to the traffic lights (a titlebar accessory, so they stay when the sidebar is hidden).
@MainActor
struct TitleButtons: View {
    @ObservedObject var state: AppState
    let toggleSidebar: () -> Void
    let setWidth: (CGFloat) -> Void
    @State private var showNotes = false

    var body: some View {
        let unread = state.workspaces.reduce(0) { $0 + $1.unreadCount }
        HStack(spacing: 4) {
            ToolButton(symbol: "sidebar.left", help: "Toggle Sidebar (⌘B). Right-click for its width", action: toggleSidebar)
                .contextMenu {
                    ForEach(MainWindowController.sidebarWidths, id: \.0) { name, w in Button(name) { setWidth(w) } }
                }
            ToolButton(symbol: unread > 0 ? "bell.fill" : "bell", help: "Notifications (⇧⌘I)", tint: unread > 0 ? .accentColor : nil) {
                showNotes.toggle()
            }
            .overlay(alignment: .topTrailing) {
                if unread > 0 {
                    Text("\(unread)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Capsule().fill(Color.accentColor))
                        .offset(x: 3, y: -1)
                        .allowsHitTesting(false)
                }
            }
            .popover(isPresented: $showNotes, arrowEdge: .bottom) {
                NotesPanel(state: state) { showNotes = false }
            }
            ToolButton(symbol: "plus", help: "New Workspace (⌘N)") { state.newWorkspace() }
        }
        .padding(.leading, 10)
        .padding(.top, 1)
        .onReceive(NotificationCenter.default.publisher(for: .showNotes)) { _ in showNotes.toggle() }
    }
}

private struct ToolButton: View {
    let symbol: String
    let help: String
    var tint: Color? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint ?? (hover ? Color.primary : Color.secondary))
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// Drag-to-reorder for the workspace list.
private struct ReorderDrop: DropDelegate {
    let target: Workspace
    let state: AppState
    @Binding var dragging: Workspace?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d !== target,
              let from = state.workspaces.firstIndex(where: { $0 === d }),
              let to = state.workspaces.firstIndex(where: { $0 === target }) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            state.workspaces.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        state.save()
        return true
    }
}

extension AgentState {
    var color: Color {
        switch self {
        case .blocked: return .orange
        case .working: return .green
        case .idle: return .secondary
        }
    }
}

extension Notification.Name {
    static let renameWorkspace = Notification.Name("jmux.rename")
    static let showNotes = Notification.Name("jmux.notes")
    static let tabsChanged = Notification.Name("jmux.tabs")
}
