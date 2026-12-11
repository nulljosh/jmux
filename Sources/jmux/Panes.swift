import AppKit

/// Builds the view tree for a workspace's split layout, reusing each pane's terminal view.
enum PaneLayout {
    static func build(_ n: Node, state: AppState, in bounds: NSRect) -> NSView {
        if let p = n.pane {
            p.view.removeFromSuperview()
            p.view.translatesAutoresizingMaskIntoConstraints = true
            return p.view
        }
        if n.tabbed {
            let t = TabStackView(node: n, state: state)
            t.frame = bounds
            return t
        }
        let s = PaneSplitView(node: n)
        s.frame = bounds
        for k in n.children {
            let v = build(k, state: state, in: bounds)
            v.translatesAutoresizingMaskIntoConstraints = true
            s.addSubview(v)
        }
        return s
    }
}

/// One workspace in a window of its own (Move Workspace to New Window). It has no sidebar: the main window's
/// sidebar still lists the workspace, and picking it there brings this window forward. Closing the window
/// puts the workspace back in the main window; its shells keep running throughout.
final class WorkspaceWindowController: NSWindowController, NSWindowDelegate {
    let state: AppState
    let ws: Workspace
    private let content = NSView()

    init(state: AppState, workspace: Workspace, quick: Bool = false) {
        self.state = state
        self.ws = workspace
        let w = FocusWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                            styleMask: quick ? [.titled, .resizable, .fullSizeContentView] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        if quick {
            // Across the top of the screen, over other apps and on every Space.
            w.titleVisibility = .hidden
            [.closeButton, .miniaturizeButton, .zoomButton].forEach { w.standardWindowButton($0)?.isHidden = true }
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            w.setFrame(NSRect(x: f.minX, y: f.maxY - f.height * 0.45, width: f.width, height: f.height * 0.45), display: false)
        }
        w.appearance = Theme.appearance
        w.backgroundColor = Theme.background
        w.minSize = NSSize(width: 420, height: 300)
        w.isRestorable = false
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        super.init(window: w)
        w.delegate = self
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        w.contentView = content
    }
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() {
        window?.appearance = Theme.appearance
        window?.backgroundColor = Theme.background
        content.layer?.backgroundColor = Theme.background.cgColor
        content.subviews.forEach { $0.removeFromSuperview() }
        let v: NSView
        if let z = ws.zoomed { z.view.removeFromSuperview(); v = z.view } else { v = PaneLayout.build(ws.root, state: state, in: content.bounds) }
        v.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            v.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        state.refreshRings(ws)
        window?.title = ws.displayName
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard !AppState.qa, let w = window else { return }
        Render.setOnScreen(w.occlusionState.contains(.visible), content: content)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if state.selected !== ws { state.select(ws) }
        if ws.focused.unread {
            ws.focused.unread = false; ws.recount(); state.refreshRings(ws); state.updateBadge(); state.objectWillChange.send()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard state.windows.removeValue(forKey: ObjectIdentifier(ws)) != nil else { return }
        ws.inWindow = false
        DispatchQueue.main.async { [state, ws] in
            state.select(ws)
            state.focus(ws.focused)
            state.objectWillChange.send()
        }
    }
}

extension AppState {
    // MARK: broadcast input

    func setBroadcast(_ on: Bool?, _ ws: Workspace) {
        ws.broadcast = on ?? !ws.broadcast
        refreshRings(ws)
        objectWillChange.send()
    }

    // MARK: swap, break, join

    /// Trade places with the next pane in the workspace (or the previous one), keeping the layout.
    func swapPane(_ p: Pane, backward: Bool = false) -> String {
        guard let ws = p.workspace, ws.panes.count > 1, let i = ws.panes.firstIndex(where: { $0 === p }) else { return "error: nothing to swap with" }
        let list = ws.panes
        let other = list[(i + (backward ? list.count - 1 : 1)) % list.count]
        guard let a = ws.root.leaf(for: p), let b = ws.root.leaf(for: other) else { return "error" }
        a.pane = other; b.pane = p
        layoutChanged(ws, focus: p)
        return "ok"
    }

    /// Take a pane out of its split into a workspace of its own, right after the old one. The shell keeps running.
    func breakPane(_ p: Pane) -> String {
        guard let ws = p.workspace, ws.panes.count > 1 else { return "error: it's the only pane in its workspace" }
        _ = ws.root.remove(p)
        if ws.zoomed === p { ws.zoomed = nil }
        if ws.focused === p { ws.focused = ws.panes[0] }
        ws.recount()
        let nw = Workspace(root: Node(pane: p))
        nw.customName = p.name
        let i = workspaces.firstIndex { $0 === ws }.map { $0 + 1 } ?? workspaces.count
        workspaces.insert(nw, at: i)
        refreshBranch(nw)
        refreshRings(ws)
        emit("workspace-new", pane: p, workspace: nw, detail: p.cwd)
        select(nw)
        focus(p)
        save()
        objectWillChange.send()
        return "ok"
    }

    /// Move a pane into another workspace, split to the right of its focused pane. An emptied workspace goes away.
    func joinPane(_ p: Pane, into target: Workspace, vertical: Bool = false) -> String {
        guard let ws = p.workspace else { return "error" }
        guard ws !== target else { return "error: it's already there" }
        if ws.root.remove(p) {
            if ws.zoomed === p { ws.zoomed = nil }
            if ws.focused === p { ws.focused = ws.panes[0] }
            ws.recount()
            refreshRings(ws)
        } else {
            // It was the last pane: the workspace closes, but its shell carries on in the target.
            closeWindow(of: ws)
            workspaces.removeAll { $0 === ws }
            if previous === ws { previous = nil }
        }
        target.zoomed = nil
        target.root.split(target.focused, with: p, vertical: vertical)
        p.workspace = target
        target.focused = p
        target.recount()
        if selected === ws || selected === target { select(target) } else { onLayoutChange?() }
        focus(p)
        save()
        objectWillChange.send()
        return "ok"
    }

    private func layoutChanged(_ ws: Workspace, focus p: Pane) {
        ws.focused = p
        onLayoutChange?()
        refreshRings(ws)
        focus(p)
        save()
        objectWillChange.send()
    }

    // MARK: workspace windows

    func moveToWindow(_ ws: Workspace, quick: Bool = false) -> String {
        guard windows[ObjectIdentifier(ws)] == nil else { return "ok" }
        guard workspaces.contains(where: { $0 !== ws && windows[ObjectIdentifier($0)] == nil }) else {
            return "error: the main window needs a workspace of its own"
        }
        let w = WorkspaceWindowController(state: self, workspace: ws, quick: quick)
        windows[ObjectIdentifier(ws)] = w
        ws.inWindow = true
        if AppState.qa {
            w.window?.setFrameOrigin(NSPoint(x: -6000, y: -4000)); w.window?.orderBack(nil)
        } else if quick {
            // Shown by toggleQuick.
        } else {
            if let main = NSApp.windows.first(where: { $0 is FocusWindow && $0 !== w.window && $0.isVisible }) {
                w.window?.setFrameTopLeftPoint(NSPoint(x: main.frame.minX + 60, y: main.frame.maxY - 60))
            } else { w.window?.center() }
            w.showWindow(nil)
        }
        onLayoutChange?()
        focus(ws.focused)
        objectWillChange.send()
        return "ok"
    }

    /// Back into the main window (the same as closing its window).
    func returnToMain(_ ws: Workspace) -> String {
        guard let w = windows[ObjectIdentifier(ws)] else { return "ok" }
        w.close()
        return "ok"
    }

    /// Close a workspace's own window without moving it back (it's being closed or emptied).
    func closeWindow(of ws: Workspace) {
        guard let w = windows.removeValue(forKey: ObjectIdentifier(ws)) else { return }
        ws.inWindow = false
        w.window?.delegate = nil
        w.close()
    }

    func hasWindow(_ ws: Workspace) -> Bool { windows[ObjectIdentifier(ws)] != nil }
}
