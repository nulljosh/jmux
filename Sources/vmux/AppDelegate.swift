import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let state = AppState()
    var window: MainWindowController!
    var server: SocketServer!

    func applicationDidFinishLaunching(_ n: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        buildMenu()
        window = MainWindowController(state: state)
        if ProcessInfo.processInfo.environment["VMUX_QA"] != nil {
            window.window?.setFrameOrigin(NSPoint(x: -4000, y: -4000)); window.window?.orderBack(nil)
        } else { window.showWindow(nil) }
        state.restore()
        server = SocketServer(path: state.socketPath) { [weak self] f in self?.handle(f) ?? "error" }
        server.start()
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        if !AppState.qa { c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        if ProcessInfo.processInfo.environment["VMUX_QA"] == nil { NSApp.activate(ignoringOtherApps: true) }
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
        case "new": // new [cwd] [name]
            let cwd = arg(1).flatMap { $0.isEmpty ? nil : $0 }
            let ws = state.newWorkspace(cwd: cwd, name: arg(2).flatMap { $0.isEmpty ? nil : $0 })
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
            let text = (arg(1) ?? "").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\r", with: "\r")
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
            guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return "error" }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return "ok"
        case "state": // debug: focused pane id, pane count, unread
            guard let ws = state.selected else { return "none" }
            return "\(ws.focused.id.uuidString)\t\(ws.panes.count)\t\(ws.unreadCount)\t\(ws.focused.cwd)\t\(ws.branch ?? "")"
        case "quit": DispatchQueue.main.async { NSApp.terminate(nil) }; return "ok"
        case "jump": state.jumpToLatestUnread(); return "ok"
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
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        sub("vmux", [
            item("About vmux", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide vmux", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit vmux", #selector(NSApplication.terminate(_:)), "q"),
        ])
        sub("File", [
            item("New Workspace", #selector(newWorkspace(_:)), "n"),
            item("New Workspace", #selector(newWorkspace(_:)), "t"),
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
        ])
        sub("View", [
            item("Toggle Sidebar", #selector(toggleSidebar(_:)), "b"),
            .separator(),
            item("Bigger", #selector(biggerFont(_:)), "="),
            item("Smaller", #selector(smallerFont(_:)), "-"),
            item("Actual Size", #selector(resetFont(_:)), "0"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        var nav: [NSMenuItem] = [
            item("Next Workspace", #selector(nextWorkspace(_:)), "]", [.command, .shift]),
            item("Previous Workspace", #selector(prevWorkspace(_:)), "[", [.command, .shift]),
            item("Next Pane", #selector(nextPane(_:)), "]"),
            item("Previous Pane", #selector(prevPane(_:)), "["),
            .separator(),
            item("Jump to Latest Unread", #selector(jumpUnread(_:)), "u", [.command, .shift]),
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
