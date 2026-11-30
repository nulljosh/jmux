import AppKit
import SwiftUI

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let state: AppState
    private let split = NSSplitViewController()
    private let content = NSView()
    private var sidebarItem: NSSplitViewItem!

    init(state: AppState) {
        self.state = state
        let w = FocusWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Theme.background
        w.minSize = NSSize(width: 560, height: 340)
        w.isRestorable = false
        super.init(window: w)
        w.delegate = self

        let host = NSHostingController(rootView: Sidebar(state: state))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = Theme.sidebar.cgColor
        // A plain item (not `sidebarWithViewController`) so the sidebar is a solid cool tone,
        // not vibrancy tinted by whatever wallpaper is behind the window.
        sidebarItem = NSSplitViewItem(viewController: host)
        sidebarItem.minimumThickness = 220
        sidebarItem.maximumThickness = 380
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .defaultHigh + 10

        let vc = NSViewController()
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        vc.view = content
        let contentItem = NSSplitViewItem(viewController: vc)

        let toolbar = NSTitlebarAccessoryViewController()
        let buttons = NSHostingView(rootView: TitleButtons(state: state, toggleSidebar: { [weak self] in self?.toggleSidebar() }))
        buttons.frame = NSRect(x: 0, y: 0, width: 112, height: 28)
        toolbar.view = buttons
        toolbar.layoutAttribute = .left
        w.addTitlebarAccessoryViewController(toolbar)

        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        split.splitView.dividerStyle = .thin
        if !AppState.qa { split.splitView.autosaveName = "jmux.split" }
        w.contentViewController = split
        if AppState.qa || !w.setFrameUsingName("jmux.main") {
            w.setContentSize(NSSize(width: 1200, height: 760)); w.center()
        }
        if !AppState.qa { w.setFrameAutosaveName("jmux.main") }
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames jmux.split") == nil || AppState.qa {
            split.splitView.setPosition(252, ofDividerAt: 0)
        }

        state.onLayoutChange = { [weak self] in self?.rebuild() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func toggleSidebar() { sidebarItem.animator().isCollapsed.toggle() }

    /// Rebuild the split tree for the selected workspace, reusing terminal views.
    /// Divider positions live in the model (`Node.fractions`), so they survive rebuilds and relaunches.
    func rebuild() {
        content.subviews.forEach { $0.removeFromSuperview() }
        guard let ws = state.selected else { return }
        let v: NSView
        if let z = ws.zoomed { z.view.removeFromSuperview(); v = z.view } else { v = build(ws.root) }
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

    private func build(_ n: Node) -> NSView {
        if let p = n.pane {
            p.view.removeFromSuperview()
            p.view.translatesAutoresizingMaskIntoConstraints = true
            return p.view
        }
        let s = PaneSplitView(node: n)
        s.frame = content.bounds
        for k in n.children {
            let v = build(k)
            v.translatesAutoresizingMaskIntoConstraints = true
            s.addSubview(v)
        }
        return s
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let ws = state.selected, ws.focused.unread {
            ws.focused.unread = false; ws.recount(); state.refreshRings(ws); state.updateBadge(); state.objectWillChange.send()
        }
    }
}

/// Frame-based split view that sizes children from `node.fractions` and writes them back when dragged.
final class PaneSplitView: NSSplitView, NSSplitViewDelegate {
    let node: Node
    private var applying = false

    init(node: Node) {
        self.node = node
        super.init(frame: .zero)
        isVertical = !node.vertical          // NSSplitView.isVertical = side-by-side
        dividerStyle = .thin
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    override var dividerColor: NSColor { NSColor(white: 1, alpha: 0.09) }

    private var length: CGFloat { isVertical ? bounds.width : bounds.height }

    func splitView(_ sv: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) { applyFractions() }

    private func applyFractions() {
        let subs = subviews
        // Never squeeze running terminals to nothing while a new split is being built: that clips their lines.
        guard length > 40 else { return }
        guard !subs.isEmpty, node.fractions.count == subs.count else { return }
        applying = true
        let d = dividerThickness
        let avail = max(0, length - d * CGFloat(subs.count - 1))
        var pos: CGFloat = 0
        for (i, v) in subs.enumerated() {
            let len = i == subs.count - 1 ? max(0, length - pos) : (avail * node.fractions[i]).rounded()
            v.frame = isVertical ? NSRect(x: pos, y: 0, width: len, height: bounds.height)
                                 : NSRect(x: 0, y: pos, width: bounds.width, height: len)
            pos += len + d
        }
        applying = false
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !applying else { return }
        let lens = subviews.map { isVertical ? $0.frame.width : $0.frame.height }
        let total = lens.reduce(0, +)
        guard total > 0, lens.count == node.fractions.count else { return }
        node.fractions = lens.map { $0 / total }
    }

    func splitView(_ sv: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { p + 90 }
    func splitView(_ sv: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { p - 90 }
}

/// Reports terminal focus changes (SwiftTerm's becomeFirstResponder isn't overridable).
final class FocusWindow: NSWindow {
    override func makeFirstResponder(_ r: NSResponder?) -> Bool {
        let ok = super.makeFirstResponder(r)
        if ok, let t = r as? TermView { t.onFocus?() }
        return ok
    }
}
