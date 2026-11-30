import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let state = AppState()
    var window: MainWindowController!
    var server: SocketServer!
    let palette = PaletteController()
    lazy var settings = SettingsWindowController { [weak self] in self?.state.reloadConfig() }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        Theme.loadConfig()
        buildMenu()
        window = MainWindowController(state: state)
        if ProcessInfo.processInfo.environment["JMUX_QA"] != nil {
            window.window?.setFrameOrigin(NSPoint(x: -4000, y: -4000)); window.window?.orderBack(nil)
        } else { window.showWindow(nil) }
        state.restore()
        palette.parent = window.window
        palette.onClosed = { [weak self] in if let p = self?.state.selected?.focused { self?.state.focus(p) } }
        server = SocketServer(path: state.socketPath) { [weak self] f in self?.handle(f) ?? "error" }
        server.start()
        state.startPortScan()
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        if !AppState.qa { c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        if ProcessInfo.processInfo.environment["JMUX_QA"] == nil { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationWillTerminate(_ n: Notification) { state.save(); server.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if let id = r.notification.request.content.userInfo["pane"] as? String {
            NSApp.activate(ignoringOtherApps: true)
            state.reveal(paneID: id)
        }
        done()
    }

    // MARK: CLI

    private func targetPane(_ id: String?) -> Pane? {
        if let id, !id.isEmpty {
            for ws in state.workspaces { if let p = ws.panes.first(where: { $0.id.uuidString == id }) { return p } }
        }
        return state.selected?.focused
    }

    func handle(_ f: [String]) -> String {
        let arg = { (i: Int) -> String? in f.count > i ? f[i] : nil }
        switch f.first ?? "" {
        case "ping": return "pong"
        case "notify": // notify <title> <body> [pane]
            guard let p = targetPane(arg(3)) else { return "error: no pane" }
            state.notify(pane: p, title: arg(1) ?? "", body: arg(2) ?? "")
            return "ok"
        case "new": // new [cwd] [name] [command]
            let cwd = arg(1).flatMap { $0.isEmpty ? nil : $0 }
            let ws = state.newWorkspace(cwd: cwd, name: arg(2).flatMap { $0.isEmpty ? nil : $0 }, command: arg(3))
            return ws.id.uuidString
        case "list":
            return state.workspaces.enumerated().map { i, ws in
                "\(i + 1)\t\(state.selected === ws ? "*" : " ")\t\(ws.displayName)\t\(ws.shortCwd)\t\(ws.unreadCount)\t\(ws.id.uuidString)"
            }.joined(separator: "\n")
        case "select":
            guard let a = arg(1) else { return "error: select <n|id>" }
            if let i = Int(a) { state.selectIndex(i - 1) } else if let ws = state.workspaces.first(where: { $0.id.uuidString == a }) { state.select(ws) }
            return "ok"
        case "split": // split right|down
            state.split(vertical: arg(1) == "down")
            return state.selected?.focused.id.uuidString ?? "ok"
        case "send": // send <text> [pane]
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            var text = arg(1) ?? ""
            for (k, v) in [("\\n", "\n"), ("\\r", "\r"), ("\\t", "\t"), ("\\003", "\u{3}"), ("\\e", "\u{1b}")] {
                text = text.replacingOccurrences(of: k, with: v)
            }
            p.view.term.send(txt: text)
            return "ok"
        case "rename": // rename <name> [workspace-id]
            let ws = arg(2).flatMap { id in state.workspaces.first { $0.id.uuidString == id } } ?? state.selected
            ws?.customName = (arg(1) ?? "").isEmpty ? nil : arg(1)
            state.save(); state.objectWillChange.send()
            return "ok"
        case "clear": state.clearNotes(); return "ok"
        case "snapshot": // snapshot <png path>  (headless QA)
            guard let path = arg(1), let w = window.window else { return "error" }
            w.contentView?.subviews.forEach { $0.needsDisplay = true }
            func dirty(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(dirty) }
            if let v = w.contentView { dirty(v) }
            w.display()   // off-screen windows are occluded and skip redraws; capture a fresh frame
            guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return "error" }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return "ok"
        case "state": // debug: focused pane id, pane count, unread
            guard let ws = state.selected else { return "none" }
            return "\(ws.focused.id.uuidString)\t\(ws.panes.count)\t\(ws.unreadCount)\t\(ws.focused.cwd)\t\(ws.branch ?? "")\t\(ws.ports.map(String.init).joined(separator: ","))\t\(ws.zoomed != nil)\t\(state.notes.count)\t\(ws.dirty)\t\(ws.pr.map { "#\($0.number) \($0.state)" } ?? "")"
        case "quit": DispatchQueue.main.async { NSApp.terminate(nil) }; return "ok"
        case "jump": state.jumpToLatestUnread(); return "ok"
        case "palette": // QA: open the palette with a query, return the top matches
            if palette.isOpen { palette.close() }
            palette.open(items: paletteItems(), query: arg(1) ?? "")
            return palette.model?.filtered.prefix(3).map(\.title).joined(separator: "|") ?? ""
        case "palette-run": palette.model?.runSelected(); return "ok"
        case "palette-close": palette.close(); return "ok"
        case "palette-snapshot":
            guard let path = arg(1), let n = palette.windowNumber,
                  let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(n), [.bestResolution]) else { return "error" }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return "ok"
        case "zoom": state.toggleZoom(); return "ok"
        case "reload": state.reloadConfig(); return Theme.fontFamily ?? "default"
        case "tab": state.newTab(); return state.selected?.focused.id.uuidString ?? "ok"
        case "tabs": // QA: tab count and selected index of the focused pane's stack
            guard let ws = state.selected, let st = ws.root.stack(for: ws.focused) else { return "0" }
            return "\(st.children.count)\t\(st.selected)"
        case "screen": // QA: visible text of the focused pane
            guard let t = state.selected?.focused.view.term.getTerminal() else { return "" }
            return (0..<t.rows).compactMap { t.getLine(row: $0)?.translateToString(trimRight: true) }.filter { !$0.isEmpty }.joined(separator: "\n")
        case "type": // QA: real keyDown events into the focused terminal
            guard let w = window.window, let t = state.selected?.focused.view.term else { return "error" }
            var s = arg(1) ?? ""
            s = s.replacingOccurrences(of: "\\r", with: "\r")
            for ch in s {
                let c = String(ch)
                let code: UInt16 = c == "\r" ? 36 : 0
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) {
                    t.keyDown(with: e)
                }
            }
            return "ok"
        case "key": // QA: a menu shortcut, e.g. key d cmd,shift
            var c = arg(1) ?? ""
            if c == "\\r" { c = "\r" }
            if c == "\\t" { c = "\t" }
            var m: NSEvent.ModifierFlags = []
            for part in (arg(2) ?? "cmd").split(separator: ",") {
                switch part { case "cmd": m.insert(.command); case "shift": m.insert(.shift); case "opt": m.insert(.option); case "ctrl": m.insert(.control); default: break }
            }
            let shown = m.contains(.shift) ? c.uppercased() : c
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: window.window?.windowNumber ?? 0, context: nil, characters: shown, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0) else { return "error" }
            return NSApp.mainMenu?.performKeyEquivalent(with: e) == true ? "ok" : "unhandled"
        case "browse": // browse <url|port>: open it in a browser pane
            guard let a = arg(1), !a.isEmpty else { return "error: browse <url|port>" }
            let s = Int(a).map { "http://localhost:\($0)" } ?? (a.contains("://") ? a : "http://" + a)
            guard let u = URL(string: s) else { return "error: bad url" }
            state.openBrowser(u)
            return state.selected?.focused.id.uuidString ?? "ok"
        case "web": // debug: browser panes in the selected workspace, url and page title
            return state.selected?.panes.compactMap { p in p.url.map { "\($0.absoluteString)\t\(p.webTitle)" } }.joined(separator: "\n") ?? ""
        case "panes": return state.selected?.panes.map { $0.id.uuidString }.joined(separator: "\n") ?? ""
        case "fractions": // debug: top-level split fractions of the selected workspace
            return state.selected?.root.fractions.map { String(format: "%.3f", Double($0)) }.joined(separator: ",") ?? ""
        case "notes":
            return state.notes.map { "\($0.pane?.unread == true ? "*" : " ")\t\($0.workspaceName)\t\($0.title)\t\($0.body)" }.joined(separator: "\n")
        default: return "error: unknown command"
        }
    }

    // MARK: menu

    @objc func newWorkspace(_ s: Any?) { state.newWorkspace() }
    @objc func splitRight(_ s: Any?) { state.split(vertical: false) }
    @objc func splitDown(_ s: Any?) { state.split(vertical: true) }
    @objc func closePane(_ s: Any?) { if let p = state.selected?.focused { state.closePane(p) } }
    @objc func closeWorkspace(_ s: Any?) { if let w = state.selected { state.closeWorkspace(w) } }
    @objc func nextWorkspace(_ s: Any?) { state.cycle(1) }
    @objc func prevWorkspace(_ s: Any?) { state.cycle(-1) }
    @objc func nextPane(_ s: Any?) { state.focusNeighbour(1) }
    @objc func prevPane(_ s: Any?) { state.focusNeighbour(-1) }
    @objc func jumpUnread(_ s: Any?) { state.jumpToLatestUnread() }
    @objc func clearNotes(_ s: Any?) { state.clearNotes() }
    @objc func toggleSidebar(_ s: Any?) { window.toggleSidebar() }
    @objc func rename(_ s: Any?) { NotificationCenter.default.post(name: .renameWorkspace, object: nil) }
    @objc func zoomPane(_ s: Any?) { state.toggleZoom() }
    @objc func newTabAction(_ s: Any?) { state.newTab() }
    @objc func showSettings(_ s: Any?) { settings.showWindow(nil); settings.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func nextTab(_ s: Any?) { state.cycleTab(1) }
    @objc func prevTab(_ s: Any?) { state.cycleTab(-1) }
    @objc func togglePalette(_ s: Any?) { palette.isOpen ? palette.close() : palette.open(items: paletteItems()) }

    /// Everything the palette can do: actions first, then every workspace to jump to.
    func paletteItems() -> [PaletteItem] {
        var items: [PaletteItem] = [
            PaletteItem(title: "New Workspace", symbol: "plus", shortcut: "⌘N") { [weak self] in self?.state.newWorkspace() },
            PaletteItem(title: "New Tab", symbol: "plus.rectangle.on.rectangle", shortcut: "⌘T") { [weak self] in self?.state.newTab() },
            PaletteItem(title: "Split Right", symbol: "square.split.2x1", shortcut: "⌘D") { [weak self] in self?.state.split(vertical: false) },
            PaletteItem(title: "Split Down", symbol: "square.split.1x2", shortcut: "⇧⌘D") { [weak self] in self?.state.split(vertical: true) },
            PaletteItem(title: "Zoom Pane", symbol: "arrow.up.left.and.arrow.down.right", shortcut: "⇧⌘↩") { [weak self] in self?.state.toggleZoom() },
            PaletteItem(title: "Jump to Latest Unread", symbol: "bell.badge", shortcut: "⇧⌘U") { [weak self] in self?.state.jumpToLatestUnread() },
            PaletteItem(title: "Show Notifications", symbol: "bell", shortcut: "⇧⌘I") { [weak self] in self?.showNotes(nil) },
            PaletteItem(title: "Mark All Read", symbol: "checkmark.circle", shortcut: "⇧⌘K") { [weak self] in self?.state.clearNotes() },
            PaletteItem(title: "Rename Workspace…", symbol: "pencil", shortcut: "⇧⌘R") { [weak self] in self?.rename(nil) },
            PaletteItem(title: "Settings…", symbol: "gearshape", shortcut: "⌘,") { [weak self] in self?.showSettings(nil) },
            PaletteItem(title: "Toggle Sidebar", symbol: "sidebar.left", shortcut: "⌘B") { [weak self] in self?.window.toggleSidebar() },
            PaletteItem(title: "Find…", symbol: "magnifyingglass", shortcut: "⌘F") { [weak self] in
                let i = NSMenuItem(); i.tag = 1
                self?.state.selected?.focused.view.term.performFindPanelAction(i)
            },
            PaletteItem(title: "Bigger Text", symbol: "textformat.size.larger", shortcut: "⌘=") { [weak self] in self?.biggerFont(nil) },
            PaletteItem(title: "Smaller Text", symbol: "textformat.size.smaller", shortcut: "⌘-") { [weak self] in self?.smallerFont(nil) },
            PaletteItem(title: "Close Pane", symbol: "xmark", shortcut: "⌘W") { [weak self] in self?.closePane(nil) },
            PaletteItem(title: "Close Workspace", symbol: "xmark.square", shortcut: "⇧⌘W") { [weak self] in self?.closeWorkspace(nil) },
        ]
        for (i, ws) in state.workspaces.enumerated() {
            items.append(PaletteItem(title: ws.displayName, subtitle: ws.branch.map { "\($0) · \(ws.shortCwd)" } ?? ws.shortCwd,
                                     symbol: "rectangle.stack", shortcut: i < 9 ? "⌘\(i + 1)" : nil) { [weak self] in self?.state.select(ws) })
        }
        return items
    }
    @objc func showNotes(_ s: Any?) { NotificationCenter.default.post(name: .showNotes, object: nil) }
    @objc func selectNumbered(_ s: NSMenuItem) { state.selectIndex(s.tag) }
    @objc func biggerFont(_ s: Any?) { setFont(Theme.fontSize + 1) }
    @objc func smallerFont(_ s: Any?) { setFont(Theme.fontSize - 1) }
    @objc func resetFont(_ s: Any?) { setFont(13) }

    private func setFont(_ size: CGFloat) {
        Theme.fontSize = max(8, min(32, size))
        UserDefaults.standard.set(Double(Theme.fontSize), forKey: "fontSize")
        for ws in state.workspaces { ws.panes.forEach { $0.view.term.font = Theme.font } }
    }

    private func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title); items.forEach { m.addItem($0) }
            let i = NSMenuItem(); i.submenu = m; main.addItem(i)
        }
        func find(_ t: String, _ k: String, _ mods: NSEvent.ModifierFlags, _ tag: Int) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: NSSelectorFromString("performFindPanelAction:"), keyEquivalent: k)
            i.keyEquivalentModifierMask = mods; i.tag = tag; return i
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        sub("jmux", [
            item("About jmux", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ","),
            .separator(),
            item("Hide jmux", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit jmux", #selector(NSApplication.terminate(_:)), "q"),
        ])
        sub("File", [
            item("New Workspace", #selector(newWorkspace(_:)), "n"),
            item("New Tab", #selector(newTabAction(_:)), "t"),
            item("Split Right", #selector(splitRight(_:)), "d"),
            item("Split Down", #selector(splitDown(_:)), "d", [.command, .shift]),
            .separator(),
            item("Close Pane", #selector(closePane(_:)), "w"),
            item("Close Workspace", #selector(closeWorkspace(_:)), "w", [.command, .shift]),
            .separator(),
            item("Rename Workspace…", #selector(rename(_:)), "r", [.command, .shift]),
        ])
        sub("Edit", [
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            find("Find…", "f", .command, 1),
            find("Find Next", "g", .command, 2),
            find("Find Previous", "g", [.command, .shift], 3),
            find("Use Selection for Find", "e", .command, 7),
        ])
        sub("View", [
            item("Toggle Sidebar", #selector(toggleSidebar(_:)), "b"),
            item("Zoom Pane", #selector(zoomPane(_:)), "\r", [.command, .shift]),
            .separator(),
            item("Bigger", #selector(biggerFont(_:)), "="),
            item("Smaller", #selector(smallerFont(_:)), "-"),
            item("Actual Size", #selector(resetFont(_:)), "0"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        var nav: [NSMenuItem] = [
            item("Next Workspace", #selector(nextWorkspace(_:)), "}"),
            item("Previous Workspace", #selector(prevWorkspace(_:)), "{"),
            item("Next Tab", #selector(nextTab(_:)), "\t", .control),
            item("Previous Tab", #selector(prevTab(_:)), "\t", [.control, .shift]),
            item("Next Pane", #selector(nextPane(_:)), "]"),
            item("Previous Pane", #selector(prevPane(_:)), "["),
            .separator(),
            item("Command Palette…", #selector(togglePalette(_:)), "p", [.command, .shift]),
            .separator(),
            item("Jump to Latest Unread", #selector(jumpUnread(_:)), "u", [.command, .shift]),
            item("Show Notifications", #selector(showNotes(_:)), "i", [.command, .shift]),
            item("Mark All Read", #selector(clearNotes(_:)), "k", [.command, .shift]),
            .separator(),
        ]
        for i in 1...9 {
            let m = item("Workspace \(i)", #selector(selectNumbered(_:)), "\(i)"); m.tag = i - 1; nav.append(m)
        }
        sub("Go", nav)
        let win = NSMenu(title: "Window")
        win.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        let wi = NSMenuItem(); wi.submenu = win; main.addItem(wi)
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}
