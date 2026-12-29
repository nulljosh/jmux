import AppKit
import SwiftUI

/// 16.0: the side panel. A column on the right of the main window for the TUIs you keep open while you work:
/// lazygit, btop, a log tail. It stays put as you switch workspaces. An item set to follow gets one copy per
/// workspace, started in that workspace's folder the first time you look at it there, so lazygit is always
/// showing the repo you're in. ⌥⌘B shows and hides it; `jmux side add lazygit --follow` adds one.
final class SideItem {
    let id = UUID()
    var name: String
    var command: String
    var follow: Bool
    var panes: [String: Pane] = [:]             // workspace id when following, "" when not
    var started: [String: Date] = [:]
    var ended: [String: String] = [:]            // why a copy stopped, until you restart it

    init(name: String, command: String, follow: Bool) { self.name = name; self.command = command; self.follow = follow }
}

final class SidePanel: ObservableObject {
    @Published var items: [SideItem] = []
    @Published var visible = false
    @Published var selected = 0
    @Published var tick = 0                      // bumped when a copy starts or stops, to redraw the bar
    var width: CGFloat = 460
    private let file: URL

    init(file: URL) {
        self.file = file
        guard let d = try? Data(contentsOf: file) else { return }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            // Keep a copy of a file we cannot read, so the next save cannot destroy it.
            try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            return
        }
        items = (o["items"] as? [[String: Any]] ?? []).compactMap { i in
            guard let c = i["command"] as? String, !c.isEmpty else { return nil }
            return SideItem(name: i["name"] as? String ?? c, command: c, follow: i["follow"] as? Bool ?? false)
        }
        visible = (o["visible"] as? Bool ?? false) && !items.isEmpty
        selected = min(max(0, o["selected"] as? Int ?? 0), max(0, items.count - 1))
        width = CGFloat(o["width"] as? Double ?? 460)
    }

    func save() {
        let o: [String: Any] = ["items": items.map { ["name": $0.name, "command": $0.command, "follow": $0.follow] },
                                "visible": visible, "selected": selected, "width": Double(width)]
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: file) }
    }

    var current: SideItem? { items.indices.contains(selected) ? items[selected] : nil }
    var allPanes: [Pane] { items.flatMap { $0.panes.values } }

    func owner(of p: Pane) -> (SideItem, String)? {
        for it in items { if let k = it.panes.first(where: { $0.value === p })?.key { return (it, k) } }
        return nil
    }

    /// "lazygit" from "lazygit --use-config-file x", "tail" from "tail -f log": a short tab name.
    static func name(for command: String) -> String {
        let first = command.split(separator: " ").first.map(String.init) ?? command
        return (first as NSString).lastPathComponent
    }
}

extension AppState {
    /// Which copy of an item the panel shows now: the selected workspace's, or the one shared copy.
    func sideKey(_ it: SideItem) -> String { it.follow ? (selected?.id.uuidString ?? "") : "" }

    /// The copy to show, started on first look. A copy that stopped stays stopped until you restart it,
    /// so a command that fails at once doesn't start over and over.
    func sidePane(_ it: SideItem) -> Pane? {
        let key = sideKey(it)
        if let p = it.panes[key] { return p }
        if it.ended[key] != nil { return nil }
        let cwd = it.follow ? (selected?.focused.cwd ?? Home.path) : Home.path
        let p = Pane(cwd: FileManager.default.fileExists(atPath: cwd) ? cwd : Home.path)
        p.name = it.name
        it.panes[key] = p
        it.started[key] = Date()
        wire(p)
        // Through the login shell, so its PATH (Homebrew, ~/.local/bin) finds the tool; exec, so quitting it ends the copy.
        p.view.term.send(txt: "exec \(it.command)\r")
        emit("side-started", pane: p, detail: "\(it.name)\t\(it.command)")
        sidePanel.tick += 1
        return p
    }

    /// A copy's process ended (the TUI quit, or the command failed).
    func sideExited(_ p: Pane, _ it: SideItem, _ key: String, code: Int32?) {
        it.panes[key] = nil
        it.ended[key] = code.map { $0 == 0 ? "\(it.name) quit" : "\(it.name) exited with code \($0)" } ?? "\(it.name) quit"
        emit("side-exited", pane: p, detail: "\(it.name)\t\(code.map(String.init) ?? "")")
        sidePanel.tick += 1
        onLayoutChange?()
    }

    func restartSide() {
        guard let it = sidePanel.current else { return }
        it.ended[sideKey(it)] = nil
        onLayoutChange?()
        if let p = sidePane(it) { focusSide(p) }
    }

    /// Copies that followed a workspace that's gone are stopped.
    func pruneSide() {
        let ids = Set(workspaces.map(\.id.uuidString))
        for it in sidePanel.items where it.follow {
            for (k, p) in it.panes where !ids.contains(k) { p.view.term.terminate(); it.panes[k] = nil }
            it.ended = it.ended.filter { ids.contains($0.key) }
        }
    }

    func focusSide(_ p: Pane) {
        DispatchQueue.main.async { p.view.window?.makeFirstResponder(p.view.focusTarget) }
    }

    @discardableResult
    func toggleSide(_ show: Bool? = nil) -> String {
        let s = sidePanel
        let v = show ?? !s.visible
        if v && s.items.isEmpty { return "error: nothing in the side panel yet (jmux side add lazygit --follow)" }
        s.visible = v
        s.save()
        onLayoutChange?()
        if v, let it = s.current, let p = sidePane(it) { focusSide(p) }
        else if let ws = selected { focus(ws.focused) }
        return v ? "shown" : "hidden"
    }

    func addSide(_ command: String, name: String?, follow: Bool) -> Int {
        let it = SideItem(name: name.flatMap { $0.isEmpty ? nil : $0 } ?? SidePanel.name(for: command), command: command, follow: follow)
        sidePanel.items.append(it)
        sidePanel.selected = sidePanel.items.count - 1
        sidePanel.visible = true
        sidePanel.save()
        onLayoutChange?()
        if let p = sidePane(it) { focusSide(p) }
        return sidePanel.items.count
    }

    func removeSide(_ n: Int) -> String {
        let s = sidePanel
        guard s.items.indices.contains(n - 1) else { return "error: no item \(n)" }
        let it = s.items.remove(at: n - 1)
        it.panes.values.forEach { $0.view.term.terminate() }
        it.panes = [:]
        s.selected = min(s.selected, max(0, s.items.count - 1))
        if s.items.isEmpty { s.visible = false }
        s.save()
        onLayoutChange?()
        return "removed\t\(it.name)"
    }

    func selectSide(_ n: Int) -> String {
        let s = sidePanel
        guard s.items.indices.contains(n - 1) else { return "error: no item \(n)" }
        s.selected = n - 1
        s.visible = true
        s.save()
        onLayoutChange?()
        if let p = sidePane(s.items[n - 1]) { focusSide(p) }
        return "ok"
    }
}

// MARK: - The column

/// Tabs for the panel's items, and its own hide button.
struct SideBar: View {
    @ObservedObject var panel: SidePanel
    let state: AppState

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(panel.items.enumerated()), id: \.element.id) { i, it in
                let on = i == panel.selected
                Button { _ = state.selectSide(i + 1) } label: {
                    HStack(spacing: 4) {
                        if it.follow { Image(systemName: "arrow.triangle.branch").font(.system(size: 8, weight: .semibold)) }
                        Text(it.name).lineLimit(1)
                    }
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.primary.opacity(0.12) : Color.clear))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(it.follow ? "\(it.command), in each workspace's folder" : it.command)
                .contextMenu { Button("Remove \(it.name)") { _ = state.removeSide(i + 1) } }
            }
            Spacer(minLength: 0)
            Button { state.toggleSide(false) } label: {
                Image(systemName: "sidebar.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help("Hide the Side Panel (⌥⌘B)")
        }
        .padding(.horizontal, 6)
        .frame(height: 30)
        .background(Color(nsColor: Theme.sidebar))
        .environment(\.colorScheme, Theme.isLight ? .light : .dark)
    }
}

/// What shows when a copy has stopped: why, and a way to start it again.
struct SideStopped: View {
    let why: String
    let restart: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(why).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Button("Start Again", action: restart)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: Theme.background))
        .environment(\.colorScheme, Theme.isLight ? .light : .dark)
    }
}

extension MainWindowController {
    /// Fill the right-hand column for what's selected now.
    func rebuildSide(_ box: NSView, item: NSSplitViewItem, split: NSSplitView) {
        let s = state.sidePanel
        state.pruneSide()
        if sideWidth == nil {
            let c = box.widthAnchor.constraint(equalToConstant: s.width)
            c.priority = .init(400)
            c.isActive = true
            sideWidth = c
            box.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: box, queue: .main) { [weak self, weak box, weak item] _ in
                guard let self, let box, let item, !item.isCollapsed, box.frame.width >= 200 else { return }
                // Only a drag is your choice of width. Layout also moves the frame, and must not replace it.
                guard NSEvent.pressedMouseButtons & 1 != 0 else { return }
                if abs(self.state.sidePanel.width - box.frame.width) >= 1 {
                    self.state.sidePanel.width = box.frame.width
                    self.sideWidth?.constant = box.frame.width
                }
            }
        }
        box.subviews.forEach { $0.removeFromSuperview() }
        let show = s.visible && s.current != nil
        if sideWidth?.constant != s.width { sideWidth?.constant = s.width }
        if item.isCollapsed == show { item.isCollapsed = !show }
        guard show, let it = s.current else { return }
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.background.cgColor
        let bar = NSHostingView(rootView: SideBar(panel: s, state: state))
        let body: NSView
        if let p = state.sidePane(it) {
            p.view.removeFromSuperview()
            body = p.view
        } else {
            body = NSHostingView(rootView: SideStopped(why: it.ended[state.sideKey(it)] ?? "Stopped") { [weak self] in self?.state.restartSide() })
        }
        for v in [bar, body] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: box.leadingAnchor), bar.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            bar.topAnchor.constraint(equalTo: box.safeAreaLayoutGuide.topAnchor), bar.heightAnchor.constraint(equalToConstant: 30),
            body.leadingAnchor.constraint(equalTo: box.leadingAnchor), body.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            body.topAnchor.constraint(equalTo: bar.bottomAnchor), body.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
    }
}

// MARK: - Socket

extension AppDelegate {
    @objc func toggleSidePanel(_ sender: Any?) {
        if state.sidePanel.items.isEmpty { addSideAction(sender) } else { state.toggleSide() }
    }

    /// Ask for a command, then add it (View → Add to Side Panel…).
    @objc func addSideAction(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "Add to the Side Panel"
        a.informativeText = "A command to keep open on the right, like lazygit or btop."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "lazygit"
        let follow = NSButton(checkboxWithTitle: "One for each workspace, in its folder", target: nil, action: nil)
        follow.state = .on
        let stack = NSStackView(views: [field, follow])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: 56)
        a.accessoryView = stack
        a.addButton(withTitle: "Add"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let c = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { return }
        _ = state.addSide(c, name: nil, follow: follow.state == .on)
    }

    /// side [toggle|show|hide] | add <command> [name] [follow] | list | select N | remove N | restart
    func sideCommand(_ f: [String]) -> String {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        let s = state.sidePanel
        switch a(1) {
        case "", "toggle": return state.toggleSide()
        case "show": return state.toggleSide(true)
        case "hide": return state.toggleSide(false)
        case "add":
            guard !a(2).isEmpty else { return "error: side add <command> [--name N] [--follow]" }
            return String(state.addSide(a(2), name: a(3), follow: a(4) == "1"))
        case "list":
            return s.items.enumerated().map { i, it in
                let p = it.panes[state.sideKey(it)]
                return [String(i + 1), it.name, it.follow ? "follow" : "-", it.command, p?.id.uuidString ?? "-",
                        String(it.panes.count), i == s.selected && s.visible ? "*" : ""].joined(separator: "\t")
            }.joined(separator: "\n")
        case "select": return state.selectSide(Int(a(2)) ?? 0)
        case "remove": return state.removeSide(Int(a(2)) ?? 0)
        case "restart": state.restartSide(); return "ok"
        case "width":
            guard let w = Double(a(2)), w >= 240 else { return "error: side width <points, 240 or more>" }
            s.width = CGFloat(w); s.save(); state.onLayoutChange?()
            return "ok"
        case "status":
            guard let it = s.current else { return "empty" }
            return it.panes[state.sideKey(it)] != nil ? "running" : (it.ended[state.sideKey(it)] ?? "stopped")
        default: return "error: side [show|hide|add|list|select|remove|restart]"
        }
    }
}
