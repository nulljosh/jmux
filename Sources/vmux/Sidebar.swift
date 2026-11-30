import SwiftUI

@MainActor
struct Sidebar: View {
    @ObservedObject var state: AppState
    @State private var renaming: Workspace?
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 28) // titlebar space for traffic lights
            List {
                ForEach(Array(state.workspaces.enumerated()), id: \.element.id) { i, ws in
                    Row(ws: ws, index: i, selected: state.selected === ws, renaming: renaming === ws, draft: $draft) {
                        ws.customName = draft.isEmpty ? nil : draft
                        renaming = nil
                        state.save(); state.objectWillChange.send()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { state.select(ws) }
                    .contextMenu {
                        Button("Rename…") { draft = ws.displayName; renaming = ws }
                        Button("Split Right") { state.select(ws); state.split(vertical: false) }
                        Button("Split Down") { state.select(ws); state.split(vertical: true) }
                        Divider()
                        Button("Close Workspace") { state.closeWorkspace(ws) }
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                }
                .onMove { state.move(from: $0, to: $1) }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider().opacity(0.5)
            HStack(spacing: 8) {
                Button { state.newWorkspace() } label: {
                    Label("New Workspace", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                if state.workspaces.contains(where: { $0.unreadCount > 0 }) {
                    Button { state.jumpToLatestUnread() } label: {
                        Image(systemName: "bell.badge.fill").foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("Jump to latest unread (⇧⌘U)")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 16)
            .frame(height: 40)
        }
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
        HStack(alignment: .top, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(ws.unreadCount > 0 ? Color.accentColor : Color.primary.opacity(0.08))
                Text(index < 9 ? "\(index + 1)" : "·")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(ws.unreadCount > 0 ? Color.white : Color.secondary)
            }
            .frame(width: 18, height: 18)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    TextField("Name", text: $draft, onCommit: commit)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .semibold))
                } else {
                    Text(ws.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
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
                if let n = ws.lastNote, ws.unreadCount > 0 {
                    Text(n.body.isEmpty ? n.title : n.body)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if ws.panes.count > 1 {
                Text("\(ws.panes.count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(selected ? Color.primary.opacity(0.10) : Color.clear)
        )
    }
}

extension Notification.Name {
    static let renameWorkspace = Notification.Name("vmux.rename")
}
