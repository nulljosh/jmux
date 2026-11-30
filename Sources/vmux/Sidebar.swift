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
                        Row(ws: ws, index: i, selected: state.selected === ws, renaming: renaming === ws, draft: $draft) {
                            ws.customName = draft.trimmingCharacters(in: .whitespaces).isEmpty ? nil : draft
                            renaming = nil
                            state.save(); state.objectWillChange.send()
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
                            Button("Split Right") { state.select(ws); state.split(vertical: false) }
                            Button("Split Down") { state.select(ws); state.split(vertical: true) }
                            Divider()
                            Button("Close Workspace") { state.closeWorkspace(ws) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }

        }
        .background(Color(nsColor: Theme.sidebar))
        .onReceive(NotificationCenter.default.publisher(for: .renameWorkspace)) { _ in
            if let s = state.selected { draft = s.displayName; renaming = s }
        }
    }
}

@MainActor
private struct Row: View {
    @ObservedObject var ws: Workspace
    let index: Int
    let selected: Bool
    let renaming: Bool
    @Binding var draft: String
    let commit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(ws.unreadCount > 0 ? Color.accentColor : Color.white.opacity(selected ? 0.14 : 0.07))
                Text(index < 9 ? "\(index + 1)" : "·")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(ws.unreadCount > 0 ? Color.white : Color.secondary)
            }
            .frame(width: 18, height: 18)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                if renaming {
                    TextField("Name", text: $draft, onCommit: commit)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .semibold))
                } else {
                    HStack(spacing: 6) {
                        Text(ws.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if ws.panes.count > 1 {
                            HStack(spacing: 2) {
                                Image(systemName: ws.zoomed != nil ? "arrow.up.left.and.arrow.down.right" : "square.split.2x1")
                                Text("\(ws.panes.count)")
                            }
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .help(ws.zoomed != nil ? "Zoomed" : "Panes")
                        }
                    }
                }
                HStack(spacing: 4) {
                    if let b = ws.branch {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 9, weight: .semibold))
                        Text(b).lineLimit(1)
                        Text("·")
                    }
                    Text(ws.shortCwd).lineLimit(1).truncationMode(.middle)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                if !ws.ports.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(ws.ports.prefix(4), id: \.self) { port in
                            Text(":" + String(port))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.16)))
                                .foregroundStyle(Color.green.opacity(0.9))
                        }
                        if ws.ports.count > 4 { Text("+\(ws.ports.count - 4)").font(.system(size: 10)).foregroundStyle(.secondary) }
                    }
                    .help("Listening ports")
                }
                if let n = ws.lastNote, ws.unreadCount > 0 {
                    Text(n.body.isEmpty ? n.title : n.body)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.white.opacity(0.08) : Color.clear)
        )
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
            if state.notes.isEmpty {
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
    @State private var showNotes = false

    var body: some View {
        let unread = state.workspaces.reduce(0) { $0 + $1.unreadCount }
        HStack(spacing: 4) {
            ToolButton(symbol: "sidebar.left", help: "Toggle Sidebar (⌘B)", action: toggleSidebar)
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
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(hover ? 0.08 : 0)))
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

extension Notification.Name {
    static let renameWorkspace = Notification.Name("vmux.rename")
    static let showNotes = Notification.Name("vmux.notes")
}
