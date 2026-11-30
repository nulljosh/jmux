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
        w.minSize = NSSize(width: 520, height: 320)
        w.setFrameAutosaveName("vmux.main")
        super.init(window: w)
        w.delegate = self

        let host = NSHostingController(rootView: Sidebar(state: state))
        sidebarItem = NSSplitViewItem(sidebarWithViewController: host)
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 380
        sidebarItem.canCollapse = true

        let vc = NSViewController()
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        vc.view = content
        let contentItem = NSSplitViewItem(viewController: vc)
        contentItem.titlebarSeparatorStyle = .none

        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        split.splitView.autosaveName = "vmux.split"
        w.contentViewController = split
        if w.frame.width < 600 { w.setContentSize(NSSize(width: 1200, height: 760)); w.center() }

        state.onLayoutChange = { [weak self] in self?.rebuild() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func toggleSidebar() { sidebarItem.animator().isCollapsed.toggle() }

    /// Rebuild the split-view tree for the selected workspace, reusing terminal views.
    func rebuild() {
        content.subviews.forEach { $0.removeFromSuperview() }
        guard let ws = state.selected else { return }
        let v = build(ws.root)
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
        switch n {
        case .leaf(let p):
            p.view.removeFromSuperview()
            return p.view
        case .split(let vertical, let kids):
            let s = NSSplitView()
            s.isVertical = !vertical       // NSSplitView.isVertical = side-by-side
            s.dividerStyle = .thin
            for k in kids { s.addArrangedSubview(build(k)) }
            DispatchQueue.main.async {
                let total = vertical ? s.bounds.height : s.bounds.width
                let each = total / CGFloat(kids.count)
                for i in 0..<(kids.count - 1) { s.setPosition(each * CGFloat(i + 1), ofDividerAt: i) }
            }
            return s
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let ws = state.selected, ws.focused.unread {
            ws.focused.unread = false; ws.recount(); state.refreshRings(ws); state.updateBadge(); state.objectWillChange.send()
        }
    }
}

/// Reports terminal focus changes (SwiftTerm's becomeFirstResponder isn't overridable).
final class FocusWindow: NSWindow {
    override func makeFirstResponder(_ r: NSResponder?) -> Bool {
        let ok = super.makeFirstResponder(r)
        if ok, let t = r as? TermView { t.onFocus?() }
        return ok
    }
}
