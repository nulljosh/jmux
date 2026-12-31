import AppKit
import SwiftUI

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let state: AppState
    private let split = NSSplitViewController()
    private let content = NSView()
    var sidebarItem: NSSplitViewItem!
    /// The side panel on the right (SidePanel.swift).
    private let sideBox = NSView()
    var sideItem: NSSplitViewItem!
    /// The panel's preferred width: below a divider drag, so dragging wins, and kept in step with it.
    var sideWidth: NSLayoutConstraint?
    /// The workspace this window shows: the selected one, unless that one has a window of its own.
    private weak var shown: Workspace?

    init(state: AppState) {
        self.state = state
        let w = FocusWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = Theme.appearance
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
        sidebarItem.minimumThickness = Self.sidebarWidths.first!.1
        sidebarItem.maximumThickness = Self.sidebarWidths.last!.1
        sidebarItem.canCollapse = true
        // Above the side panel's width (400), so opening the panel never shrinks the sidebar, but under 490
        // (dragThatCannotResizeWindow): any higher and the divider won't drag.
        sidebarItem.holdingPriority = .init(450)

        let vc = NSViewController()
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.background.cgColor
        vc.view = content
        let contentItem = NSSplitViewItem(viewController: vc)
        contentItem.minimumThickness = Self.contentMin

        let toolbar = NSTitlebarAccessoryViewController()
        let buttons = NSHostingView(rootView: TitleButtons(state: state, toggleSidebar: { [weak self] in self?.toggleSidebar() },
                                                         setWidth: { [weak self] in self?.setSidebarWidth($0) }))
        buttons.frame = NSRect(x: 0, y: 0, width: 112, height: 28)
        toolbar.view = buttons
        toolbar.layoutAttribute = .left
        w.addTitlebarAccessoryViewController(toolbar)

        let sideVC = NSViewController()
        sideVC.view = sideBox
        sideItem = NSSplitViewItem(viewController: sideVC)
        sideItem.minimumThickness = 240
        sideItem.canCollapse = true
        sideItem.isCollapsed = true
        // Resizing the window resizes the workspace, not the panel.
        sideItem.holdingPriority = .defaultLow + 20

        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        split.addSplitViewItem(sideItem)
        split.splitView.dividerStyle = .thin
        if !AppState.qa { split.splitView.autosaveName = "jmux.split" }
        w.contentViewController = split
        if AppState.qa || !w.setFrameUsingName("jmux.main") {
            w.setContentSize(NSSize(width: 1200, height: 760)); w.center()
        }
        if !AppState.qa { w.setFrameAutosaveName("jmux.main") }
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames jmux.split") == nil || AppState.qa {
            split.splitView.setPosition(Self.sidebarWidths[1].1, ofDividerAt: 0)
        }

        state.onLayoutChange = { [weak self] in self?.rebuild() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func toggleSidebar() { sidebarItem.animator().isCollapsed.toggle() }

    /// The sidebar's set widths. Dragging its edge gives anything in between; the split view remembers it.
    static let sidebarWidths: [(String, CGFloat)] = [("Narrow", 190), ("Normal", 252), ("Wide", 340), ("Extra Wide", 460)]
    /// The terminals always keep this much.
    private static let contentMin: CGFloat = 200
    var sidebarWidth: CGFloat { sidebarItem.viewController.view.frame.width }

    func setSidebarWidth(_ w: CGFloat) {
        if sidebarItem.isCollapsed { sidebarItem.isCollapsed = false; split.view.layoutSubtreeIfNeeded() }
        split.splitView.setPosition(min(w, widestSidebar), ofDividerAt: 0)
    }

    private var widestSidebar: CGFloat {
        let sv = split.splitView, d = sv.dividerThickness
        return sv.bounds.width - Self.contentMin - d - (sideItem.isCollapsed ? 0 : sideBox.frame.width + d)
    }

    /// The next set width up or down from where it is now.
    func stepSidebar(_ up: Bool) {
        let all = Self.sidebarWidths.map(\.1), now = sidebarWidth
        // Not animated: a second press reads the width, and mid-animation that would be too small.
        guard !sidebarItem.isCollapsed else { if up { sidebarItem.isCollapsed = false } else { NSSound.beep() }; return }
        guard let w = up ? all.first(where: { $0 > now + 1 }) : all.last(where: { $0 < now - 1 }), !up || widestSidebar > now + 1 else { return NSSound.beep() }
        setSidebarWidth(w)
    }

    /// QA: drag the sidebar's edge with real mouse events.
    func dragSidebar(to x: CGFloat) {
        guard let w = window else { return }
        let sv = split.splitView, y = sv.bounds.midY
        func ev(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: sv.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let from = sidebarWidth + 0.5
        for e in [ev(.leftMouseDragged, (from + x) / 2), ev(.leftMouseDragged, x), ev(.leftMouseUp, x)] { NSApp.postEvent(e, atStart: false) }
        sv.mouseDown(with: ev(.leftMouseDown, from))
    }

    /// Rebuild the split tree for the selected workspace, reusing terminal views.
    /// Divider positions live in the model (`Node.fractions`), so they survive rebuilds and relaunches.
    func rebuild() {
        state.windows.values.forEach { $0.rebuild() }
        if let s = state.selected, let w = state.windows[ObjectIdentifier(s)] {
            if w.window?.isKeyWindow == false { AppState.qa ? w.window?.orderBack(nil) : w.window?.makeKeyAndOrderFront(nil) }
        } else { shown = state.selected }
        let inMain = { (w: Workspace) in self.state.windows[ObjectIdentifier(w)] == nil && self.state.workspaces.contains { $0 === w } }
        if shown.map(inMain) != true { shown = state.previous.flatMap { inMain($0) ? $0 : nil } ?? state.workspaces.first(where: inMain) }
        // Colours follow the theme (light themes get a light window).
        window?.appearance = Theme.appearance
        window?.backgroundColor = Theme.background
        content.layer?.backgroundColor = Theme.background.cgColor
        sidebarItem.viewController.view.layer?.backgroundColor = Theme.sidebar.cgColor
        content.subviews.forEach { $0.removeFromSuperview() }
        rebuildSide(sideBox, item: sideItem, split: split.splitView)
        guard let ws = shown else { window?.title = "jmux"; return }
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
        // QA windows live off-screen, which counts as covered; they keep drawing so screenshots work.
        guard !AppState.qa, let w = window else { return }
        Render.setOnScreen(w.occlusionState.contains(.visible), content: content)
    }

    /// QA: what a covered window does (stop drawing), without covering it.
    func simulateOcclusion(_ covered: Bool) { Render.setOnScreen(!covered, content: content) }
    var drawing: Bool { !content.isHidden }

    func windowDidBecomeKey(_ notification: Notification) {
        // Back from a workspace window: commands and shortcuts act on what this window shows again.
        if let s = shown, state.selected !== s { state.select(s) }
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

    override var dividerColor: NSColor { Theme.ink.withAlphaComponent(0.09) }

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
    /// Keys typed here count as typing, so Broadcast Input passes them on (text jmux sends itself doesn't).
    override func sendEvent(_ e: NSEvent) {
        guard e.type == .keyDown else { return super.sendEvent(e) }
        TermView.typing = true; defer { TermView.typing = false }
        super.sendEvent(e)
    }
    override func makeFirstResponder(_ r: NSResponder?) -> Bool {
        let ok = super.makeFirstResponder(r)
        if ok, let t = r as? TermView { t.onFocus?() }
        if ok, let b = r as? BrowserView { b.onFocus?() }
        return ok
    }
}


/// Tabs inside a pane: a slim tab bar over whichever tab is selected.
final class TabStackView: NSView {
    let node: Node
    unowned let state: AppState
    private let bar = NSStackView()

    init(node: Node, state: AppState) {
        self.node = node
        self.state = state
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        let barBox = NSView()
        barBox.wantsLayer = true
        barBox.layer?.backgroundColor = Theme.sidebar.cgColor
        barBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(barBox)
        bar.orientation = .horizontal
        bar.spacing = 2
        bar.edgeInsets = NSEdgeInsets(top: 3, left: 6, bottom: 3, right: 6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        barBox.addSubview(bar)
        buildBar()
        NotificationCenter.default.addObserver(self, selector: #selector(buildBar), name: .tabsChanged, object: nil)

        let sel = node.children[min(node.selected, node.children.count - 1)]
        guard let pane = sel.pane else { return }
        pane.view.removeFromSuperview()
        pane.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pane.view)
        NSLayoutConstraint.activate([
            barBox.leadingAnchor.constraint(equalTo: leadingAnchor), barBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            barBox.topAnchor.constraint(equalTo: topAnchor), barBox.heightAnchor.constraint(equalToConstant: 30),
            bar.leadingAnchor.constraint(equalTo: barBox.leadingAnchor), bar.trailingAnchor.constraint(equalTo: barBox.trailingAnchor),
            bar.topAnchor.constraint(equalTo: barBox.topAnchor), bar.bottomAnchor.constraint(equalTo: barBox.bottomAnchor),
            pane.view.leadingAnchor.constraint(equalTo: leadingAnchor), pane.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            pane.view.topAnchor.constraint(equalTo: barBox.bottomAnchor), pane.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Tab labels follow titles, folders and unread state, so the bar redraws when any of them change.
    @objc func buildBar() {
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, child) in node.children.enumerated() {
            guard let p = child.pane else { continue }
            bar.addArrangedSubview(TabButton(pane: p, selected: i == node.selected,
                                             onSelect: { [weak self] in self?.select(i) },
                                             onClose: { [weak state] in state?.closePane(p) }))
        }
        let plus = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab")!
                                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))!,
                            target: self, action: #selector(newTab))
        plus.isBordered = false
        plus.contentTintColor = .tertiaryLabelColor
        plus.toolTip = "New Tab (⌘T)"
        bar.addArrangedSubview(plus)
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        bar.addArrangedSubview(spacer)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func select(_ i: Int) { state.selectTab(node, i) }
    @objc private func newTab() { state.newTab(after: node.children[node.selected].pane) }
}

/// One tab: title, unread dot, close on hover.
final class TabButton: NSView {
    private let onSelect: () -> Void
    private let close: NSButton
    private var tracking: NSTrackingArea?

    init(pane: Pane, selected: Bool, onSelect: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onSelect = onSelect
        close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")!
                            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))!, target: nil, action: nil)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = selected ? Theme.ink.withAlphaComponent(Theme.isLight ? 0.07 : 0.10).cgColor : NSColor.clear.cgColor
        let t = pane.title.trimmingCharacters(in: .whitespaces)
        let name = pane.name ?? (pane.url != nil ? pane.webLabel : t.isEmpty ? (pane.cwd == Home.path ? "~" : (pane.cwd as NSString).lastPathComponent) : t)
        let label = NSTextField(labelWithString: name)
        label.font = .systemFont(ofSize: 11, weight: selected ? .semibold : .regular)
        label.textColor = selected ? .labelColor : .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dot.layer?.cornerRadius = 3
        dot.isHidden = !pane.unread
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
        close.isBordered = false
        close.contentTintColor = .tertiaryLabelColor
        close.toolTip = "Close Tab (⌘W)"
        close.isHidden = !selected
        close.target = CloseTarget.shared
        close.action = #selector(CloseTarget.fire(_:))
        CloseTarget.shared.actions[ObjectIdentifier(close)] = onClose
        let row = NSStackView(views: [dot, label, close])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 6)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: 200),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onSelect() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { close.isHidden = false }
    override func mouseExited(with event: NSEvent) { if layer?.backgroundColor == NSColor.clear.cgColor { close.isHidden = true } }
}

/// NSButton targets are weak; this keeps the close closures alive per button.
final class CloseTarget: NSObject {
    static let shared = CloseTarget()
    var actions: [ObjectIdentifier: () -> Void] = [:]
    @objc func fire(_ sender: NSButton) { actions[ObjectIdentifier(sender)]?() }
}
