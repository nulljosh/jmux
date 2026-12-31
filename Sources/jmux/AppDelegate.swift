import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let state = AppState()
    var window: MainWindowController!
    var server: SocketServer!
    /// What `jmux ssh` forwards to a host: a few status commands, never the whole socket.
    var hostServer: SocketServer!
    let palette = PaletteController()
    var vaultWindow: VaultWindowController?
    var tasksWindow: NSWindow?
    var runsWindow: NSWindow?
    var packsWindow: NSWindow?
    var shipsWindow: NSWindow?
    var fleetWindow: FleetPaneWindowController?
    lazy var settings = SettingsWindowController { [weak self] in self?.state.reloadConfig(); Keybinds.apply(to: NSApp.mainMenu) }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        Theme.loadConfig()
        buildMenu()
        window = MainWindowController(state: state)
        if ProcessInfo.processInfo.environment["JMUX_QA"] != nil {
            window.window?.setFrameOrigin(NSPoint(x: -4000, y: -4000)); window.window?.orderBack(nil)
        } else { window.showWindow(nil) }
        state.restore()
        state.applyQuickHotKey()
        state.planTick()
        state.simResume()
        palette.parent = window.window
        // `theme = light:A,dark:B` follows the Mac when it switches between light and dark.
        DistributedNotificationCenter.default().addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.state.reloadConfig() }
        }
        palette.onClosed = { [weak self] in self?.palette.parent = self?.window.window; if let p = self?.state.selected?.focused { self?.state.focus(p) } }
        server = SocketServer(path: state.socketPath) { [weak self] f, reply in
            guard let self else { return reply("error") }
            if f.first == "browser" { self.browserCommand(f) { r in self.state.flowNote(f, reply: r); reply(r) } }
            else if f.first == "vault" { self.vaultCommand(f, reply: reply) }
            else if f.first == "share" { self.state.shareCommand(f, ws: f.count > 2 && !f[2].isEmpty ? self.targetPane(f[2])?.workspace : self.state.selected, reply: reply) }
            else if f.first == "standup" { self.state.standup(days: f.count > 1 ? Int(f[1]) : nil, then: reply) }
            else if f.first == "overlaps" { self.state.findOverlaps { reply($0.map { "\($0.file)\t\($0.names.joined(separator: ", "))" }.joined(separator: "\n")) } }
            else if f.first == "fleet" { self.fleetCommand(f, reply: reply) }
            else if f.first == "plugins" { self.pluginsCommand(f, reply: reply) }
            else if f.first == "pack" { self.packCommand(f, reply: reply) }
            else if f.first == "sim" { self.simCommand(f) { r in self.state.flowNote(f, reply: r); reply(r) } }
            else if f.first == "mac" { self.macCommand(f) { r in self.state.flowNote(f, reply: r); reply(r) } }
            else if f.first == "flow" { self.flowCommand(f, reply: reply) }
            else if f.first == "review", f.count > 2, f[2] == "last-turn" {
                guard let ws = (f[1].isEmpty ? self.state.selected : self.targetPane(f[1])?.workspace) else { return reply("error: no workspace") }
                self.state.reviewLastTurn(ws, reply: reply)
            }
            else if f.first == "turn" || f.first == "turns" || f.first == "undo" { self.turnCommand(f, reply: reply) }
            else if f.first == "events" {
                // events [since] [wait seconds]: lines after seq `since`, waiting up to 50s for one. "events head" = latest seq.
                if f.count > 1, f[1] == "head" { return reply(String(self.state.eventLog.head)) }
                let since = f.count > 1 ? Int(f[1]) ?? 0 : 0
                let secs = min(f.count > 2 ? Double(f[2]) ?? 0 : 0, 50)
                self.state.eventLog.wait(since: since, seconds: secs, reply: reply)
            }
            else { reply(self.handle(f)) }
        }
        server.start()
        hostServer = SocketServer(path: state.sshSocketPath) { [weak self] f, reply in
            // A refused plan-limit question gets no answer: Claude's hook would read an error as something to say.
            guard let self, self.state.allowsFromHost(f) else { return reply(f.first == "usage-gate" ? "" : "error: not from another machine") }
            reply(self.handle(f))
        }
        hostServer.start()
        // The iPhone app: same commands, through the remote allowlist.
        RemoteServer.shared.supportDir = state.supportDir
        Pack.supportDir = state.supportDir.path
        RemoteServer.shared.handler = { [weak self] f, reply in
            guard let self else { return reply("error") }
            reply(self.handle(f))
        }
        state.command = { [weak self] f in self?.handle(f) ?? "error" }
        RemoteServer.shared.onReset = { [weak self] in self?.state.phoneAlerts.removeAll() }
        RemoteServer.shared.apply()
        state.fleet.onBlocked = { [weak self] m, w in self?.state.fleetBlocked(m, w) }
        state.fleet.start()
        state.fleet.pollAll()
        state.startPlugins()
        state.startPortScan()
        state.startSchedule()
        state.startCodexMeter()
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        if !AppState.qa { c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        if ProcessInfo.processInfo.environment["JMUX_QA"] == nil { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationWillTerminate(_ n: Notification) { state.save(full: true); state.costs.save(); server.stop(); hostServer.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if let id = r.notification.request.content.userInfo["pane"] as? String {
            NSApp.activate(ignoringOtherApps: true)
            state.reveal(paneID: id)
        }
        done()
    }

    // MARK: CLI

    /// A pane by id; or a workspace by number or name (its most urgent agent pane, else its focused pane).
    /// An id that matches nothing is nil, so `wait` on a closed pane ends instead of watching another one.
    func targetPane(_ id: String?) -> Pane? {
        guard let id, !id.isEmpty else { return state.selected?.focused }
        for ws in state.workspaces { if let p = ws.panes.first(where: { $0.id.uuidString == id }) { return p } }
        if let p = state.sidePanel.allPanes.first(where: { $0.id.uuidString == id }) { return p }
        let ws = Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
            ?? state.workspaces.first { $0.displayName == id || $0.id.uuidString == id }
        return ws.map { $0.agentPanes.first ?? $0.focused }
    }

    /// ANSI virtual key codes, so synthetic QA key events match menus the way a real keyboard does.
    static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
        "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "}": 30, "{": 33, "\r": 36, "\t": 48, ",": 43,
    ]

    func handle(_ f: [String]) -> String {
        let arg = { (i: Int) -> String? in f.count > i ? f[i] : nil }
        switch f.first ?? "" {
        case "ping": return "pong"
        case "remote": // QA: the listener's port and pairing link, or "off"
            if arg(1) == "new-key" { RemoteServer.shared.resetPairing() }
            let r = RemoteServer.shared
            return r.port == 0 ? "off" : "\(r.port)\t\(r.pairingLink)"
        case "side": return sideCommand(f)
        case "comment": // comment <pane> <text>
            guard let p = targetPane(arg(1)) else { return "error: no pane" }
            return state.comment(arg(2) ?? "", on: p, from: "")
        case "ship": // an issue on its way to a release (Ship.swift): ship <what> [issue] [repo] [text] [pane]
            if arg(1) == "window" { showShips(nil); return "ok" }
            return state.shipCommand(f, pane: f.count > 5 && !f[5].isEmpty && f[1] != "start" ? targetPane(f[5]) : nil)
        case "runs": // what `jmux test` did, newest first (Runs.swift)
            if arg(1) == "window" { showRuns(nil); return "ok" }
            return state.runsCommand(f)
        case "comments": return state.commentsCommand(arg(1) ?? "", arg(2) ?? "")
        case "notify": // notify <title> <body> [pane]
            guard let p = targetPane(arg(3)) else { return "error: no pane" }
            state.notify(pane: p, title: arg(1) ?? "", body: arg(2) ?? "")
            p.event = arg(2).flatMap { $0.isEmpty ? nil : $0 } ?? arg(1)
            return "ok"
        case "agent": // agent [working|blocked|idle|off] [pane]: set it, or with no state print it
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            let a = arg(1) ?? ""
            if a.isEmpty { return p.agent?.rawValue ?? "off" }
            if a == "off" || a == "none" { state.setAgent(nil, pane: p); return "ok" }
            guard let s = AgentState(rawValue: a) else { return "error: agent working|blocked|idle|off" }
            p.detected = nil; p.detectTimer?.invalidate(); p.detectTimer = nil
            state.setAgent(s, pane: p)
            return "ok"
        case "agents": // agents: state, time in it, workspace, last event and pane, most urgent first
            return state.agentsByUrgency.map { p in
                [p.agent!.label, p.agentSince.map { AppState.age(Date().timeIntervalSince($0)) } ?? "-", p.workspace?.displayName ?? "",
                 state.lastEvent(p).replacingOccurrences(of: "\t", with: " "), p.id.uuidString].joined(separator: "\t")
            }.joined(separator: "\n")
        case "age": return AppState.age(Double(arg(1) ?? "") ?? 0) // QA: how a wait is written
        case "read": // read [pane|workspace] [lines]: the last lines of a pane, scrollback included
            guard let p = targetPane(arg(1)) else { return "error: no pane" }
            guard p.url == nil else { return "error: browser pane" }
            let t = p.view.term.getTerminal()
            var lines = String(decoding: t.getBufferAsData(), as: UTF8.self).components(separatedBy: "\n")
            while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
            let n = Int(arg(2) ?? "") ?? t.rows
            return lines.suffix(max(n, 1)).joined(separator: "\n")
        case "status": // status <text> [pane]: empty clears
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            state.setStatus(arg(1) ?? "", progress: nil, pane: p)
            return "ok"
        case "progress": // progress <0..1|0..100%|off> [pane]
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            let a = (arg(1) ?? "").trimmingCharacters(in: .whitespaces)
            if a.isEmpty || a == "off" { state.setStatus(nil, progress: .some(nil), pane: p); return "ok" }
            let pct = a.hasSuffix("%")
            guard var v = Double(pct ? String(a.dropLast()) : a) else { return "error: progress <0..1|N%|off>" }
            if pct || v > 1 { v /= 100 }
            state.setStatus(nil, progress: .some(v), pane: p)
            return "ok"
        case "log": // log <text> [pane]: a quiet note
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            state.log(pane: p, text: arg(1) ?? "")
            return "ok"
        case "msg": // msg <text> <to pane|workspace> [from pane]
            guard let to = targetPane(arg(2)), !(arg(2) ?? "").isEmpty else { return "error: no pane" }
            guard let text = arg(1), !text.isEmpty else { return "error: msg <pane> <text>" }
            let from = targetPane(arg(3)).flatMap { (arg(3) ?? "").isEmpty ? nil : $0.workspace?.displayName } ?? ""
            return state.message(text, to: to, from: from).rawValue
        case "inbox": // inbox [pane]: state, from, text of messages to that pane
            guard let p = targetPane(arg(1)) else { return "error: no pane" }
            return state.inbox.filter { $0.to === p }.map { "\($0.state.rawValue)\t\($0.from)\t\($0.text)" }.joined(separator: "\n")
        case "inbox-take": // the Stop hook's reply: Claude Code keeps going with the queued messages
            guard let p = targetPane(arg(1)), !(arg(1) ?? "").isEmpty else { return "" }
            // Near the plan's limit the messages wait; they go after the reset (releaseHeld).
            if state.meter.over(PlanMeter.holdAt) != nil { return "" }
            let q = state.takeMessages(for: p)
            guard !q.isEmpty else { return "" }
            let reason = q.map(\.prompt).joined(separator: "\n\n")
            let data = (try? JSONSerialization.data(withJSONObject: ["decision": "block", "reason": reason], options: [.sortedKeys])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        case "qa-size": // QA: qa-size <w> <h>: the main window's content size, for screenshots
            guard AppState.qa, let w = Double(arg(1) ?? ""), let h = Double(arg(2) ?? "") else { return "error" }
            window.window?.setContentSize(NSSize(width: w, height: h)); return "ok"
        case "qa-menu": // QA: qa-menu <submenu> [item]: the top tab's right-click menu, read (and picked from) without opening it
            guard AppState.qa, let v = window.sidebarItem?.viewController.view, let w = v.window,
                  let e = NSEvent.mouseEvent(with: .rightMouseDown, location: v.convert(NSPoint(x: 100, y: v.isFlipped ? 85 : v.bounds.height - 85), to: nil), modifierFlags: [],
                                             timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return "error" }
            var hit = v.hitTest(v.superview?.convert(e.locationInWindow, from: nil) ?? .zero), menu: NSMenu?
            while let h = hit, menu == nil { menu = h.menu(for: e); hit = h.superview }
            menu?.delegate?.menuNeedsUpdate?(menu!)
            guard let sub = menu?.items.first(where: { $0.title == arg(1) })?.submenu else { return "error: no such menu" }
            sub.delegate?.menuNeedsUpdate?(sub)
            if let pick = arg(2) {
                guard let i = sub.items.firstIndex(where: { $0.title == pick }) else { return "error: no such item" }
                sub.performActionForItem(at: i)
                return "ok"
            }
            return sub.items.filter { !$0.isSeparatorItem }.map { $0.title + ($0.state == .on ? " ✓" : "") }.joined(separator: ", ")
        case "tasks": // tasks [status] | start <plan> [agent] [max] [supervisor] | merge N | discard N | stop | exited [pane]
            switch arg(1) ?? "" {
            case "start":
                guard let plan = arg(2), !plan.isEmpty else { return "error: tasks start <plan file>" }
                return state.startTasks(plan: plan, agent: arg(3), max: Int(arg(4) ?? "") ?? 3, supervisor: arg(5) == "1", options: arg(6) ?? "")
            case "plan": // plan [goal cwd agent max go supervisor]; no goal: the plan's status
                guard let g = arg(2), !g.isEmpty else { return state.planStatus }
                return state.planTasks(goal: g, cwd: arg(3).flatMap { $0.isEmpty ? nil : $0 } ?? state.selected?.focused.cwd ?? Home.path,
                                       agent: arg(4), max: Int(arg(5) ?? "") ?? 3, go: arg(6) == "1", supervisor: arg(7) == "1", options: arg(8) ?? "")
            case "go": return state.startPlan()
            case "planned":
                if let p = targetPane(arg(2)), !(arg(2) ?? "").isEmpty { state.planExited(p) }
                return "ok"
            case "merge": return state.mergeTask(Int(arg(2) ?? "") ?? 0)
            case "discard": return state.discardTask(Int(arg(2) ?? "") ?? 0)
            case "stop": return state.stopTasks()
            case "resume": return state.resumeTasks()
            case "report": return state.taskReport
            case "note": return state.noteTask(Int(arg(2) ?? "") ?? 0, arg(3) ?? "") // note N [text]: read them, or add one
            case "window": showTasks(nil); return "ok"
            case "scores": // scores [bench] [repo folder] [days]
                return state.taskHistory.scores(kind: arg(2).flatMap { $0.isEmpty ? nil : $0 }, repo: arg(3).flatMap { $0.isEmpty ? nil : $0 }, days: Int(arg(4) ?? ""))
            case "bench": // bench <cwd> <agents> <last> <tests> <max> <options>; lists separated by U+001F
                let list = { (i: Int) in (arg(i) ?? "").split(separator: "\u{1F}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                return state.benchTasks(cwd: arg(2) ?? "", agents: list(3), last: Int(arg(4) ?? "") ?? 5, tests: list(5), max: Int(arg(6) ?? "") ?? 2, options: arg(7) ?? "")
            case "race": // race <task> <cwd> <agents, U+001F between them> <options>
                return state.raceTasks(arg(2) ?? "", cwd: arg(3) ?? "", agents: (arg(4) ?? "").split(separator: "\u{1F}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, options: arg(5) ?? "")
            case "budget": return state.taskBudget(arg(2) ?? "", for: arg(3) ?? "") // budget [dollars|off] [N|total]
            case "retry": return state.retryTask(Int(arg(2) ?? "") ?? 0, agent: arg(3), fresh: arg(4) == "1")
            case "log": // the last check's output
                guard let it = state.taskRun?.item(Int(arg(2) ?? "") ?? 0) else { return "error: no task \(arg(2) ?? "")" }
                return FileManager.default.contents(atPath: state.checkLog(it)).map { String(decoding: $0.suffix(100_000), as: UTF8.self) } ?? "error: task \(it.n) hasn't been checked"
            case "exited":
                if let p = targetPane(arg(2)), !(arg(2) ?? "").isEmpty { state.taskExited(p) }
                return "ok"
            default: return state.tasksStatus
            }
        case "usage-report": // usage-report <pane> <base64 status line JSON>: from `jmux statusline`
            state.usageReport(arg(2) ?? "", pane: (arg(1) ?? "").isEmpty ? nil : targetPane(arg(1)))
            return "ok"
        case "usage-gate": // usage-gate <pane> <base64 hook JSON>: the UserPromptSubmit hook's reply ("" lets it through)
            guard let p = targetPane(arg(1)), !(arg(1) ?? "").isEmpty else { return "" }
            return state.usageGate(arg(2) ?? "", pane: p)
        case "welcome": return AppState.welcome.replacingOccurrences(of: "\u{1b}\\[[0-9;]*m", with: "", options: .regularExpression)
        case "doctor": // what `jmux doctor` asks the app: version, this app's own CLI, Accessibility, the phone link
            return ["version\t\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")",
                    "cli\t\(Bundle.main.resourceURL?.appendingPathComponent("bin/jmux").path ?? "")",
                    "access\t\(AXIsProcessTrusted() ? "yes" : "no")",
                    "phone\t\(RemoteServer.enabled ? "on" : "off")"].joined(separator: "\n")
        case "schedule": // schedule add <when> <folder> <agent> <1 for a worktree> <prompt> | list | run <n> | remove <n>
            switch arg(1) ?? "list" {
            case "add": return state.scheduleAdd(arg(2) ?? "", arg(6) ?? "", folder: arg(3) ?? "", agent: arg(4) ?? "", worktree: arg(5) == "1")
            case "run": return state.scheduleRun(Int(arg(2) ?? "") ?? 0)
            case "remove":
                guard let i = state.schedule.plans.firstIndex(where: { String($0.n) == arg(2) }) else { return "error: no schedule \(arg(2) ?? "")" }
                state.schedule.plans.remove(at: i); return "ok"
            case "next": // QA: when a phrase would run next, after this time
                guard let w = Schedule.parse(arg(2) ?? ""), let d = Schedule.next(w, after: Date(timeIntervalSince1970: Double(arg(3) ?? "") ?? 0)) else { return "error" }
                return Schedule.say(d)
            case "tick": state.scheduleTick(now: Date(timeIntervalSince1970: Double(arg(2) ?? "") ?? 0)); return state.scheduleList // QA: as if it were this time
            default: return state.scheduleList
            }
        case "cost": // cost [days, or all] [session|project|day]: what Claude sessions cost, the total first
            let by = arg(2) ?? "session"
            guard ["session", "project", "day"].contains(by) else { return "error: cost by session, project or day" }
            return state.costs.table(days: arg(1) == "all" ? nil : max(1, Int(arg(1) ?? "") ?? 1), by: by)
        case "usage": // usage [hold N|off] | usage release | usage workspaces | usage tick
            switch arg(1) ?? "" {
            case "hold":
                guard let v = arg(2), !v.isEmpty else { return "hold\t\(PlanMeter.holdAt.map { String(Int($0)) } ?? "off")" }
                let was = state.meter.over(PlanMeter.holdAt) != nil
                ConfigFile.set("usage-hold", v == "off" ? "off" : v == "default" ? nil : v)
                state.afterUsageChange(wasOver: was)
                return "hold\t\(PlanMeter.holdAt.map { String(Int($0)) } ?? "off")"
            case "release": return "sent\t\(state.releaseHeld(force: true))"
            case "workspaces": return state.usageByWorkspace
            case "tick": state.planTick(); state.meter.codex = CodexUsage.read(); return state.usageStatus
            default: return state.usageStatus
            }
        case "hooks": // hooks [status|setup|remove] [claude settings path] [codex config path]
            let c = arg(2).flatMap { $0.isEmpty ? nil : $0 } ?? Hooks.claudePath
            let x = arg(3).flatMap { $0.isEmpty ? nil : $0 } ?? Hooks.codexPath
            do {
                switch arg(1) ?? "" {
                case "setup":
                    let n = try Hooks.setupClaude(path: c)
                    let codexOK = try Hooks.setupCodex(path: x)
                    let gemini = try Hooks.setupGemini()
                    return "claude: \(n == 0 ? "already set up" : "added \(n) hooks")\ncodex: \(codexOK ? "set up" : "skipped, config.toml has its own notify")" + (gemini ? "\ngemini: set up" : "")
                case "remove":
                    try Hooks.removeGemini()
                    return "claude: removed \(try Hooks.removeClaude(path: c))"
                default: return Hooks.report(claude: c, codex: x)
                }
            } catch { return "error: \(error.localizedDescription)" }
        case "focus": // focus left|right|up|down (debug: same as ⌥⌘arrows)
            state.focusDirection(arg(1) ?? "right"); return state.selected?.focused.id.uuidString ?? ""
        case "top": // debug: the text of the focused pane's top visible row
            guard let t = state.selected?.focused.view.term.getTerminal() else { return "" }
            return t.getLine(row: 0)?.translateToString(trimRight: true) ?? ""
        case "flash": return state.selected?.focused.view.flashText ?? "" // debug: the pane's on-screen hint
        case "open-link": // QA: what a ⌘-click on this text would do, from the focused pane
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            return state.openLink(arg(1) ?? "", from: p)
        case "paste-test": // QA: paste paths from a private pasteboard holding a small image (never the real clipboard)
            let pb = NSPasteboard(name: NSPasteboard.Name("jmux.qa.\(getpid())"))
            pb.clearContents()
            let img = NSImage(size: NSSize(width: 8, height: 8)); img.lockFocus(); NSColor.systemOrange.setFill(); NSRect(x: 0, y: 0, width: 8, height: 8).fill(); img.unlockFocus()
            pb.writeObjects([img])
            defer { pb.releaseGlobally() }
            return TermView.pastePaths(from: pb) ?? "none"
        case "resume-cmd": // resume-cmd <command> [pane]: what to run in this pane after a relaunch ("" clears)
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            let c = (arg(1) ?? "").trimmingCharacters(in: .whitespaces)
            p.resumeCommand = c.isEmpty ? nil : c
            state.save()
            return "ok"
        case "auto-name": // auto-name <prompt> [pane]: name the pane's workspace from it, if unnamed
            guard let p = targetPane(arg(2)), let ws = p.workspace else { return "error: no pane" }
            state.autoName(ws, from: arg(1) ?? "")
            return ws.displayName
        case "alerts-on": return state.phoneAlerts.add(token: arg(1) ?? "", env: arg(2) ?? "") // from a paired phone: <push token> <env>
        case "alerts-off": state.phoneAlerts.remove(token: arg(1) ?? ""); return "ok"
        case "decide": // decide allow|deny|reply [pane] [text] [ask]: with an ask, only if that's still the question
            guard let p = targetPane(arg(2)) else { return "error: no pane" }
            if let ask = arg(4), !ask.isEmpty, p.ask != ask { return "error: already answered" }
            if (arg(4) ?? "").isEmpty, let s = state.atShipGate(p) { return "error: that's a gate, for a person to answer: jmux ship yes \(s.issue), or jmux ship back \(s.issue) \"…\"" }
            switch arg(1) ?? "" {
            case "allow": return state.decide(p, .allow)
            case "deny": return state.decide(p, .deny)
            case "reply": return state.decide(p, .reply(arg(3) ?? ""))
            default: return "error: decide allow|deny|reply"
            }
        case "sheet": // sheet <out.png> <title> <items: caption \u{1E} detail \u{1E} png \u{1E} 1 if failed, \u{1F}-separated>
            let items = (arg(3) ?? "").split(separator: "\u{1F}").compactMap { row -> Sheet.Item? in
                let c = row.split(separator: "\u{1E}", omittingEmptySubsequences: false).map(String.init)
                return c.count == 4 ? Sheet.Item(caption: c[0], detail: c[1], path: c[2], failed: c[3] == "1") : nil
            }
            return Sheet.draw(items, title: arg(2) ?? "jmux test", to: arg(1) ?? "")
        case "frame": // frame <in.png> <out.png> <caption>: an App Store screenshot, framed and captioned, same size
            return StoreFrame.draw(arg(1) ?? "", caption: arg(3) ?? "", to: arg(2) ?? "")
        case "run-file": // run-file <path> <PATH> <pane> <args, \u{1F}-separated>: run a file with its language's tool
            let args = (arg(4) ?? "").split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
            return state.runFile(arg(1) ?? "", args: args, path: arg(2) ?? "")
        case "repl": // repl <lang> <PATH> <pane> <code>
            return state.repl(arg(1) ?? "", code: Flow.unsep(arg(4) ?? ""), path: arg(2) ?? "")
        case "run": // run [name]: the project's jmux.json commands, or run one in a new pane to the right
            guard let n = arg(1), !n.isEmpty else {
                guard let pc = state.projectCommands(from: state.selected?.focused.cwd) else { return "error: no jmux.json here or above" }
                return pc.commands.map { "\($0.name)\t\($0.command)" }.joined(separator: "\n")
            }
            return state.runProjectCommand(n)
        case "waiting": // panes whose agent waits on you: id, workspace, why
            return state.waiting.map { p in
                "\(p.id.uuidString)\t\(p.workspace?.displayName ?? "")\t\(p.workspace?.lastNote?.body ?? p.status ?? "")"
            }.joined(separator: "\n")
        case "tmux": // tmux <base64 JSON {"args": [...], "pane": "%N"}> from the tmux shim
            guard let d = Data(base64Encoded: arg(1) ?? ""),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let argv = o["args"] as? [String] else { return "error: bad tmux request" }
            let r = state.tmux(argv, caller: o["pane"] as? String ?? "")
            return (r.ok ? "0" : "1") + r.out
        case "preview": // preview <file> [ws]: open it in a preview pane
            guard var path = arg(1), !path.isEmpty else { return "error: preview <file>" }
            if !path.hasPrefix("/") { path = ((state.selected?.focused.cwd ?? Home.path) as NSString).appendingPathComponent(path) }
            guard FileManager.default.fileExists(atPath: path) else { return "error: no such file: \(path)" }
            let id = arg(2) ?? ""
            let ws = id.isEmpty ? state.selected : (Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
                ?? state.workspaces.first { $0.id.uuidString == id || $0.displayName == id })
            guard let p = state.openPreview(path, in: ws) else { return "error: no workspace" }
            return p.id.uuidString
        case "review": // review [ws] [staged|branch] [base]: open (or refresh) the diff review pane
            let id = arg(1) ?? ""
            let ws = id.isEmpty ? state.selected : (Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
                ?? state.workspaces.first { $0.id.uuidString == id || $0.displayName == id })
            guard let ws else { return "error: no workspace" }
            var scope = Review.Scope.uncommitted
            switch arg(2) ?? "" {
            case "staged": scope = .staged
            case "branch":
                let dir = ws.panes.first(where: { $0.url == nil })?.cwd ?? ws.focused.cwd
                guard let b = arg(3).flatMap({ $0.isEmpty ? nil : $0 }) ?? Review.base(in: dir) else { return "error: no main or master branch here; name one: jmux review --branch <base>" }
                scope = .branch(b)
            default: break
            }
            guard let p = state.openReview(ws, scope: scope) else { return "error: can't compare with that branch" }
            return p.id.uuidString
        case "close": // close pane|workspace <id|n|name> [force]: refuses while an agent is busy
            let id = arg(2) ?? ""
            guard !id.isEmpty else { return "error: close what? a pane id or a workspace" }
            let whole = arg(1) == "workspace"
            guard let p = whole ? targetPane(id) : state.workspaces.flatMap(\.panes).first(where: { $0.id.uuidString == id }), let ws = p.workspace
            else { return "error: no such \(whole ? "workspace" : "pane")" }
            let closing = whole ? ws.panes : [p]
            if arg(3) != "force", let b = closing.first(where: { $0.agent == .working || $0.agent == .blocked }) {
                return "error: an agent there is \(b.agent!.rawValue); add --force to close it anyway"
            }
            // The last workspace closing quits jmux, which a script should ask for by name.
            if state.workspaces.count == 1, closing.count == ws.panes.count { return "error: that's the last workspace; jmux quit quits" }
            if whole { state.closeWorkspace(ws) } else { state.closePane(p) }
            return "ok"
        case "hibernate": // hibernate <pane|workspace>: quit an idle agent, keep how to bring it back
            guard let p = targetPane(arg(1)) else { return "error: no pane" }
            return state.hibernate(p)
        case "wake": // wake <pane|workspace>
            guard var p = targetPane(arg(1)) else { return "error: no pane" }
            // A workspace means whichever of its panes is asleep.
            if p.asleep == nil, let z = p.workspace?.panes.first(where: { $0.asleep != nil }), arg(1) != p.id.uuidString { p = z }
            return state.wake(p)
        case "load": // load: processor and memory per workspace, and the biggest process in each
            return state.load().map { "\($0.index)\t\($0.name)\t\(String(format: "%.1f", $0.cpu))\t\($0.kb / 1024)\t\($0.count)\t\($0.top)" }.joined(separator: "\n")
        case "review-js": // QA: run script in the focused browser pane
            guard let b = state.selected?.focused.view.browser else { return "error: not a browser pane" }
            b.evaluateJavaScript(arg(1) ?? "") { r, e in if let e { NSLog("review-js: \(e)") } }
            return "ok"
        case "worktree": // worktree <branch> [dir] [command] · worktree-remove [ws]
            let dir = arg(2).flatMap { $0.isEmpty ? nil : $0 } ?? state.selected?.focused.cwd ?? Home.path
            switch state.newWorktree(branch: arg(1) ?? "", from: dir, command: arg(3).flatMap { $0.isEmpty ? nil : $0 }) {
            case .success(let ws): return ws.id.uuidString
            case .failure(let e): return "error: " + e.message
            }
        case "issue": // issue <number> <title> <dir> [agent]: a worktree with an agent on that GitHub issue (43.0)
            guard let n = Int(arg(1) ?? ""), n > 0 else { return "error: issue <number>" }
            let agent = arg(4).flatMap { $0.isEmpty ? nil : $0 } ?? ConfigFile.value("tasks-agent") ?? "claude"
            switch state.newWorktree(branch: AppState.issueBranch(n, title: arg(2) ?? ""), from: arg(3) ?? "", command: "\(agent) '\(AppState.issuePrompt(n))'") {
            case .success(let ws): return ws.id.uuidString
            case .failure(let e): return "error: " + e.message
            }
        case "worktree-remove":
            let id = arg(1) ?? ""
            let ws = id.isEmpty ? state.selected : (Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
                ?? state.workspaces.first { $0.id.uuidString == id || $0.displayName == id })
            guard let ws else { return "error: no workspace" }
            return state.removeWorktree(ws)
        case "worktree-clean": // worktree-clean <path>: for `jmux worktree clean`, which decides what's merged
            return state.cleanWorktree(at: arg(1) ?? "")
        case "pin", "color", "group": // pin on|off|toggle [ws] · color <name|none> [ws] · group <name|""> [ws]
            let id = arg(2) ?? ""
            let ws = id.isEmpty ? state.selected : (Int(id).flatMap { state.workspaces.indices.contains($0 - 1) ? state.workspaces[$0 - 1] : nil }
                ?? state.workspaces.first { $0.id.uuidString == id || $0.displayName == id })
            guard let ws else { return "error: no workspace" }
            let v = arg(1) ?? ""
            switch f[0] {
            case "pin": state.setPinned(ws, v == "toggle" ? !ws.pinned : v != "off")
            case "color":
                guard v == "none" || v.isEmpty || Workspace.colors.contains(v) else { return "error: colours are " + Workspace.colors.joined(separator: ", ") }
                state.setColor(ws, v == "none" || v.isEmpty ? nil : v)
            default: state.setGroup(ws, v)
            }
            return "ok"
        case "list-json":
            let obj: [[String: Any]] = state.workspaces.enumerated().map { i, ws in
                var w: [String: Any] = [
                    "index": i + 1, "id": ws.id.uuidString, "name": ws.displayName, "cwd": ws.focused.cwd,
                    "selected": state.selected === ws, "unread": ws.unreadCount, "dirty": ws.dirty, "ports": ws.ports,
                ]
                if let b = ws.branch { w["branch"] = b }
                if ws.pinned { w["pinned"] = true }
                if ws.broadcast { w["broadcast"] = true }
                if state.hasWindow(ws) { w["window"] = true }
                if ws.worktree { w["worktree"] = true }
                if let c = ws.color { w["color"] = c }
                if let g = ws.group { w["group"] = g }
                if let pr = ws.pr { w["pr"] = ["number": pr.number, "state": pr.state] }
                if let n = ws.lastNote { w["note"] = n.body.isEmpty ? n.title : n.body }
                if let v = state.meter.points[ws.id] { w["plan"] = (v * 10).rounded() / 10 }
                if let t = ws.taskNote { w["task"] = t }
                if !ws.plugins.isEmpty { w["plugins"] = ws.plugins.map { ["name": $0.plugin, "text": $0.text, "color": $0.color ?? ""] } }
                w["panes"] = ws.panes.map { p -> [String: Any] in
                    var d: [String: Any] = ["id": p.id.uuidString, "cwd": p.cwd, "title": p.title, "focused": ws.focused === p, "unread": p.unread]
                    if let a = p.agent { d["agent"] = a.rawValue }
                    if let t = p.agentSince { d["agentSeconds"] = Int(Date().timeIntervalSince(t)) }
                    if p.agent != nil, case let e = state.lastEvent(p), !e.isEmpty { d["event"] = e }
                    if let n = p.name { d["name"] = n }
                    if let s = p.status { d["status"] = s }
                    if let v = p.progress { d["progress"] = v }
                    if let u = p.url { d["url"] = u.absoluteString }
                    if let r = p.resumeCommand { d["resume"] = r }
                    if p.asleep != nil { d["asleep"] = true }
                    if let h = p.held { d["held"] = h }
                    let q = state.inbox.filter { $0.to === p && $0.state == .queued }.count
                    if q > 0 { d["queued"] = q }
                    return d
                }
                return w
            }
            guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return "[]" }
            return String(decoding: data, as: UTF8.self)
        case "ssh": // ssh <host> [command]: a workspace on another machine, its agent hooks relayed here
            guard let h = arg(1), !h.isEmpty else { return "error: ssh <host>" }
            switch state.openSSH(host: h, command: arg(2).flatMap { $0.isEmpty ? nil : $0 }) {
            case .success(let ws): return ws.id.uuidString
            case .failure(let e): return "error: \(e.message)"
            }
        case "hosts": return state.sshHosts().joined(separator: "\n")
        case "record": // record [start [file] | stop | status] [pane]
            guard let p = targetPane(arg(3)) else { return "error: can't find pane" }
            switch arg(1) ?? "status" {
            case "start": return state.startRecording(p, to: arg(2).flatMap { $0.isEmpty ? nil : $0 })
            case "stop": return state.stopRecording(p)
            default: return p.recorder.map { "recording\t\($0.url.path)" } ?? "off"
            }
        case "awake": return state.awakeStatus
        case "renderer": // which renderer the focused pane draws with
            guard let t = targetPane(arg(1))?.view.term else { return "error: can't find pane" }
            return t.isUsingMetalRenderer ? "metal" : "coretext"
        case "drawing": // QA: drawing [covered|shown]: what the main window does when covered
            if arg(1) == "covered" { window.simulateOcclusion(true) } else if arg(1) == "shown" { window.simulateOcclusion(false) }
            return window.drawing ? "on" : "off"
        case "press": // QA: press <key> [mods]: one key into the focused terminal, e.g. press return shift
            guard let w = window.window, let t = state.selected?.focused.view.term, let k = arg(1) else { return "error" }
            let keys: [String: (String, UInt16)] = ["return": ("\r", 36), "escape": ("\u{1b}", 53), "tab": ("\t", 48), "a": ("a", 0), "space": (" ", 49)]
            guard let (ch, code) = keys[k] else { return "error: press return|escape|tab|space|a" }
            var m: NSEvent.ModifierFlags = []
            for part in (arg(2) ?? "").split(separator: ",") {
                switch part { case "cmd": m.insert(.command); case "shift": m.insert(.shift); case "opt": m.insert(.option); case "ctrl": m.insert(.control); default: break }
            }
            TermView.typing = true; defer { TermView.typing = false }
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                           characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code) else { return "error" }
            t.keyDown(with: e)
            return "ok"
        case "quick": // quick [status|hotkey]: show or hide the quick terminal
            switch arg(1) ?? "" {
            case "status":
                guard let ws = state.quickWorkspace else { return "none" }
                return state.windows[ObjectIdentifier(ws)]?.window?.isVisible == true ? "shown" : "hidden"
            case "hotkey": return HotKey.shared.registered.isEmpty ? "off" : HotKey.shared.registered
            default: return state.toggleQuick()
            }
        case "theme": // theme [name | auto <light> <dark> | default]: print or set the colour theme
            switch arg(1) ?? "" {
            case "": return "\(Theme.themeName.isEmpty ? "jmux" : Theme.themeName)\t\(Theme.isLight ? "light" : "dark")"
            case "default": ConfigFile.set("theme", nil)
            case "auto":
                guard let l = arg(2), let d = arg(3), Theme.preview(l) != nil, Theme.preview(d) != nil else { return "error: theme auto <light> <dark>" }
                ConfigFile.set("theme", "light:\(l),dark:\(d)")
            case let n:
                guard Theme.preview(n) != nil else { return "error: no theme called \(n)" }
                ConfigFile.set("theme", n)
            }
            state.reloadConfig()
            return "\(Theme.themeName.isEmpty ? "jmux" : Theme.themeName)\t\(Theme.isLight ? "light" : "dark")"
        case "new": // new [cwd] [name] [command]
            let cwd = arg(1).flatMap { $0.isEmpty ? nil : $0 }
            let ws = state.newWorkspace(cwd: cwd, name: arg(2).flatMap { $0.isEmpty ? nil : $0 }, command: arg(3))
            return ws.id.uuidString
        case "list":
            return state.workspaces.enumerated().map { i, ws in
                "\(i + 1)\t\(state.selected === ws ? "*" : " ")\t\(ws.displayName)\t\(ws.shortCwd)\t\(ws.unreadCount)\t\(ws.id.uuidString)\t\(ws.agentPanes.first?.agent?.rawValue ?? "")"
            }.joined(separator: "\n")
        case "layout": // layout save <name> [ws] | open <name> [dir] | remove <name> | list (45.0)
            let name = arg(2) ?? ""
            switch arg(1) ?? "" {
            case "save":
                let id = arg(3) ?? ""
                guard let ws = id.isEmpty ? state.selected : state.workspaces.first(where: { $0.id.uuidString == id }) ?? targetPane(id)?.workspace else { return "error: no workspace" }
                return Layouts.save(name, ws)
            case "open": return Layouts.open(name, over: arg(3).flatMap { $0.isEmpty ? nil : $0 }, in: state)
            case "remove": return Layouts.remove(name)
            default: return Layouts.names().joined(separator: "\n")
            }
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
            if let ws { state.rename(ws, arg(1) ?? "") }
            return "ok"
        case "clear": state.clearNotes(); return "ok"
        case "snapshot": // snapshot <png path> [settings|quick]  (headless QA)
            var target = window.window
            if arg(2) == "settings", AppState.qa, let sw = settings.window {
                // Off-screen, like the main window under QA.
                sw.setFrameOrigin(NSPoint(x: -9000, y: -4000)); sw.orderBack(nil); target = sw
            }
            if arg(2) == "quick", let q = state.quickWorkspace { target = state.windows[ObjectIdentifier(q)]?.window }
            if arg(2) == "fleet", AppState.qa, let fw = fleetWindow?.window {
                fw.setFrameOrigin(NSPoint(x: -9000, y: -7000)); fw.orderBack(nil); target = fw
            }
            if arg(2) == "vault", AppState.qa, let vw = vaultWindow?.window {
                vw.setFrameOrigin(NSPoint(x: -9000, y: -6000)); vw.orderBack(nil); target = vw
            }
            if arg(2) == "tasks", AppState.qa { showTasks(nil); target = tasksWindow }
            if arg(2) == "runs", AppState.qa { showRuns(nil); target = runsWindow }
            if arg(2) == "ships", AppState.qa { showShips(nil); target = shipsWindow }
            if arg(2) == "packs", AppState.qa { showPacks(nil); target = packsWindow }
            guard let path = arg(1), let w = target else { return "error" }
            w.contentView?.subviews.forEach { $0.needsDisplay = true }
            func dirty(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(dirty) }
            if let v = w.contentView { dirty(v) }
            w.display()   // off-screen windows are occluded and skip redraws; capture a fresh frame
            // Site pictures stay sharp on a 1x screen: redraw the window's views into a 2x bitmap.
            if AppState.qa, ProcessInfo.processInfo.environment["JMUX_QA_2X"] != nil, let v = w.contentView?.superview,
               let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width) * 2, pixelsHigh: Int(v.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                big.size = v.bounds.size
                v.cacheDisplay(in: v.bounds, to: big)
                NSGraphicsContext.saveGraphicsState()   // terminals paint their background on the layer, which this skips
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: big)
                Theme.background.setFill(); NSRect(origin: .zero, size: big.size).fill(using: .destinationOver)
                NSGraphicsContext.restoreGraphicsState()
                try? big.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                return "ok"
            }
            guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return "error" }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return "ok"
        case "state": // debug: focused pane id, pane count, unread
            guard let ws = state.selected else { return "none" }
            return "\(ws.focused.id.uuidString)\t\(ws.panes.count)\t\(ws.unreadCount)\t\(ws.focused.cwd)\t\(ws.branch ?? "")\t\(ws.ports.map(String.init).joined(separator: ","))\t\(ws.zoomed != nil)\t\(state.notes.count)\t\(ws.dirty)\t\(ws.pr.map { "#\($0.number) \($0.state)" } ?? "")\t\(ws.focused.agent?.rawValue ?? "")"
        case "quit": DispatchQueue.main.async { NSApp.terminate(nil) }; return "ok"
        case "jump": state.jumpToLatestUnread(); return "ok"
        case "palette": // QA: open the palette with a query, return the top matches
            if palette.isOpen { palette.close() }
            palette.open(items: paletteItems(), query: arg(1) ?? "")
            return palette.model?.filtered.prefix(3).map(\.title).joined(separator: "|") ?? ""
        case "search": // QA: search every pane, return the top matches as text · workspace
            openSearch(query: arg(1) ?? "")
            return palette.model?.filtered.prefix(3).map { "\($0.title) · \($0.subtitle ?? "")" }.joined(separator: "|") ?? ""
        case "palette-run": palette.model?.runSelected(); return "ok"
        case "palette-type": palette.model?.query = arg(1) ?? ""; return palette.isOpen ? "ok" : "closed" // QA
        case "palette-close": palette.close(); return "ok"
        case "palette-snapshot":
            guard let path = arg(1), let n = palette.windowNumber,
                  let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(n), [.bestResolution]) else { return "error" }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            return "ok"
        case "zoom": state.toggleZoom(); return "ok"
        case "broadcast": // broadcast [on|off|toggle] [ws]: typing in one pane types in all of them
            guard let ws = targetPane(arg(2))?.workspace ?? state.selected else { return "error: no workspace" }
            switch arg(1) ?? "toggle" {
            case "on": state.setBroadcast(true, ws)
            case "off": state.setBroadcast(false, ws)
            case "", "toggle": state.setBroadcast(nil, ws)
            case "status": break
            default: return "error: broadcast [on|off|toggle]"
            }
            return ws.broadcast ? "on" : "off"
        case "swap-pane": // swap-pane [pane] [prev]
            guard let p = targetPane(arg(1)) else { return "error: can't find pane" }
            return state.swapPane(p, backward: arg(2) == "prev")
        case "break-pane": // break-pane [pane]
            guard let p = targetPane(arg(1)) else { return "error: can't find pane" }
            return state.breakPane(p)
        case "join-pane": // join-pane <ws> [pane] [down]
            guard let t = arg(1), let target = targetPane(t)?.workspace else { return "error: join <workspace>" }
            guard let p = targetPane(arg(2)) else { return "error: can't find pane" }
            return state.joinPane(p, into: target, vertical: arg(3) == "down")
        case "window": // window [ws] [main]: give a workspace its own window, or put it back
            guard let ws = targetPane(arg(1))?.workspace ?? state.selected else { return "error: no workspace" }
            return arg(2) == "main" ? state.returnToMain(ws) : state.moveToWindow(ws)
        case "reload":
            state.reloadConfig()
            let bad = Keybinds.apply(to: NSApp.mainMenu)
            return (Theme.fontFamily ?? "default") + (bad.isEmpty ? "" : "\tbad keybinds: " + bad.joined(separator: "; "))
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
            TermView.typing = true; defer { TermView.typing = false }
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
            let arrows = ["left": NSLeftArrowFunctionKey, "right": NSRightArrowFunctionKey, "up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey]
            if let a = arrows[c] { c = String(UnicodeScalar(a)!) }
            var m: NSEvent.ModifierFlags = []
            for part in (arg(2) ?? "cmd").split(separator: ",") {
                switch part { case "cmd": m.insert(.command); case "shift": m.insert(.shift); case "opt": m.insert(.option); case "ctrl": m.insert(.control); default: break }
            }
            let shown = m.contains(.shift) ? c.uppercased() : c
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: window.window?.windowNumber ?? 0, context: nil, characters: shown, charactersIgnoringModifiers: shown, isARepeat: false, keyCode: Self.keyCodes[Character(c.lowercased().isEmpty ? " " : c.lowercased())] ?? 0) else { return "error" }
            return NSApp.mainMenu?.performKeyEquivalent(with: e) == true ? "ok" : "unhandled"
        case "browse": // browse <url|port>: open it in a browser pane
            guard let a = arg(1), !a.isEmpty else { return "error: browse <url|port>" }
            let s = Int(a).map { "http://localhost:\($0)" } ?? (a.contains("://") ? a : "http://" + a)
            guard let u = URL(string: s) else { return "error: bad url" }
            state.openBrowser(u)
            return state.selected?.focused.id.uuidString ?? "ok"
        case "web": // debug: browser panes in the selected workspace, url and page title
            return state.selected?.panes.compactMap { p in p.url.map { "\($0.absoluteString)\t\(p.webTitle)" } }.joined(separator: "\n") ?? ""
        case "qa-drag-sidebar": // QA: drag the sidebar's edge to x
            guard AppState.qa, let x = Double(arg(1) ?? "") else { return "error" }
            window.dragSidebar(to: x); return "ok"
        case "sidebar-width": return String(Int(window.sidebarWidth.rounded())) // debug
        case "sidebar": return window.sidebarItem.isCollapsed ? "collapsed" : "shown" // debug
        case "panes": return state.selected?.panes.map { $0.id.uuidString }.joined(separator: "\n") ?? ""
        case "fractions": // debug: top-level split fractions of the selected workspace; "column": the focused pane's split
            guard let ws = state.selected else { return "" }
            let n = f.count > 1 && f[1] == "column" ? ws.root.leaf(for: ws.focused)?.parent : ws.root
            return n?.fractions.map { String(format: "%.3f", Double($0)) }.joined(separator: ",") ?? ""
        case "notes":
            return state.notes.map { "\($0.pane?.unread == true ? "*" : " ")\t\($0.workspaceName)\t\($0.title)\t\($0.body)" }.joined(separator: "\n")
        default: return "error: unknown command"
        }
    }

    // MARK: menu

    @objc func newWorkspace(_ s: Any?) { state.newWorkspace() }
    @objc func splitRight(_ s: Any?) { state.split(vertical: false) }
    @objc func splitDown(_ s: Any?) { state.split(vertical: true) }
    @objc func closePane(_ s: Any?) { if let p = state.selected?.focused { state.requestClose(p) } }
    @objc func closeWorkspace(_ s: Any?) { if let p = state.selected?.focused { state.requestClose(p, workspace: true) } }
    @objc func reopenClosed(_ s: Any?) { state.reopenClosed() }
    @objc func searchAll(_ s: Any?) { openSearch() }
    @objc func reviewChanges(_ s: Any?) { state.openReview() }
    @objc func browseFiles(_ s: Any?) {
        guard let ws = state.selected else { return }
        state.openPreview((ws.focused.url == nil ? ws.focused : ws.panes.first { $0.url == nil } ?? ws.focused).cwd)
    }
    @objc func hibernateAgent(_ s: Any?) {
        guard let ws = state.selected else { return }
        if let z = ws.panes.first(where: { $0.asleep != nil }) { _ = state.wake(z); return }
        let r = state.hibernate(ws.agentPanes.first ?? ws.focused)
        if r.hasPrefix("error: ") { ws.focused.view.flash("Can't hibernate: " + r.dropFirst(7)) }
    }
    @objc func reviewBranch(_ s: Any?) {
        guard let ws = state.selected, let b = Review.base(in: ws.panes.first(where: { $0.url == nil })?.cwd ?? ws.focused.cwd),
              state.openReview(ws, scope: .branch(b)) != nil else { NSSound.beep(); return }
    }
    @objc func previousMark(_ s: Any?) { state.jumpMark(-1) }
    @objc func nextMark(_ s: Any?) { state.jumpMark(1) }
    @objc func clearScrollback(_ s: Any?) { state.clearScrollback() }
    @objc func lastWorkspace(_ s: Any?) { state.selectPrevious() }
    @objc func focusLeft(_ s: Any?) { state.focusDirection("left") }
    @objc func focusRight(_ s: Any?) { state.focusDirection("right") }
    @objc func focusUp(_ s: Any?) { state.focusDirection("up") }
    @objc func focusDown(_ s: Any?) { state.focusDirection("down") }
    @objc func growWidth(_ s: Any?) { state.resizeFocused(vertical: false, by: 0.05) }
    @objc func shrinkWidth(_ s: Any?) { state.resizeFocused(vertical: false, by: -0.05) }
    @objc func growHeight(_ s: Any?) { state.resizeFocused(vertical: true, by: 0.05) }
    @objc func shrinkHeight(_ s: Any?) { state.resizeFocused(vertical: true, by: -0.05) }
    @objc func nextWorkspace(_ s: Any?) { state.cycle(1) }
    @objc func prevWorkspace(_ s: Any?) { state.cycle(-1) }
    @objc func nextPane(_ s: Any?) { state.focusNeighbour(1) }
    @objc func prevPane(_ s: Any?) { state.focusNeighbour(-1) }
    @objc func jumpUnread(_ s: Any?) { state.jumpToLatestUnread() }
    @objc func clearNotes(_ s: Any?) { state.clearNotes() }
    @objc func widerSidebar(_ s: Any?) { window.stepSidebar(true) }
    @objc func narrowerSidebar(_ s: Any?) { window.stepSidebar(false) }
    @objc func toggleJmuxSidebar(_ s: Any?) { window.toggleSidebar() } // not toggleSidebar(_:): NSSplitViewController takes that selector and swallows ⌘B
    /// In the sidebar when it's showing; otherwise (hidden, or the workspace has its own window) in a small prompt at the top.
    @objc func rename(_ s: Any?) {
        guard let ws = state.selected else { return }
        let own = state.windows[ObjectIdentifier(ws)]?.window
        if own == nil, !window.sidebarItem.isCollapsed { return NotificationCenter.default.post(name: .renameWorkspace, object: nil) }
        if palette.isOpen { palette.close() }
        palette.parent = own ?? window.window
        palette.open(items: [], query: ws.displayName, placeholder: "Workspace name", submit: { [weak self] in self?.state.rename(ws, $0) })
    }
    @objc func renameTab(_ s: Any?) {
        guard let p = state.selected?.focused else { return }
        let a = NSAlert(); a.messageText = "Rename Tab"; a.informativeText = "Leave empty to follow the shell title."
        let f = NSTextField(string: p.name ?? ""); f.frame.size.width = 260; a.accessoryView = f
        a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let n = f.stringValue.trimmingCharacters(in: .whitespaces)
        p.name = n.isEmpty ? nil : n
        NotificationCenter.default.post(name: .tabsChanged, object: nil)
    }
    @objc func zoomPane(_ s: Any?) { state.toggleZoom() }
    @objc func quickTerminal(_ s: Any?) { _ = state.toggleQuick() }
    @objc func recordPane(_ s: Any?) {
        guard let p = state.selected?.focused else { return }
        if p.recorder != nil {
            let path = state.stopRecording(p)
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else { _ = state.startRecording(p) }
    }
    @objc func toggleBroadcast(_ s: Any?) { if let ws = state.selected { state.setBroadcast(nil, ws) } }
    @objc func moveWorkspaceToWindow(_ s: Any?) {
        guard let ws = state.selected else { return }
        _ = state.hasWindow(ws) ? state.returnToMain(ws) : state.moveToWindow(ws)
    }
    @objc func breakPaneAction(_ s: Any?) { if let p = state.selected?.focused { _ = state.breakPane(p) } }
    @objc func swapPaneAction(_ s: Any?) { if let p = state.selected?.focused { _ = state.swapPane(p) } }
    @objc func newTabAction(_ s: Any?) { state.newTab() }
    @objc func showSettings(_ s: Any?) { settings.showWindow(nil); settings.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func nextTab(_ s: Any?) { state.cycleTab(1) }
    @objc func prevTab(_ s: Any?) { state.cycleTab(-1) }
    @objc func togglePalette(_ s: Any?) { palette.isOpen ? palette.close() : palette.open(items: paletteItems()) }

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
            var k = k, mods = mods
            if mods.contains(.shift), k.count == 1, k.lowercased() != k.uppercased() { k = k.uppercased(); mods.remove(.shift) }
            let i = NSMenuItem(title: t, action: NSSelectorFromString("performFindPanelAction:"), keyEquivalent: k)
            i.keyEquivalentModifierMask = mods; i.tag = tag; return i
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            // A shifted letter is written as its capital (AppKit's own form), so ⇧⌘W never falls through to ⌘W.
            var k = k, mods = mods
            if mods.contains(.shift), k.count == 1, k.lowercased() != k.uppercased() { k = k.uppercased(); mods.remove(.shift) }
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
            item("Plan Tasks…", #selector(planTasksAction(_:))),
            item("Open Simulator", #selector(openSimAction(_:))),
            item("Start Tasks from Checklist…", #selector(startTasksAction(_:))),
            item("Split Right", #selector(splitRight(_:)), "d"),
            item("Split Down", #selector(splitDown(_:)), "d", [.command, .shift]),
            .separator(),
            item("Close Pane", #selector(closePane(_:)), "w"),
            item("Close Workspace", #selector(closeWorkspace(_:)), "w", [.command, .shift]),
            item("Reopen Closed Pane", #selector(reopenClosed(_:)), "z"),
            .separator(),
            item("Rename Workspace…", #selector(rename(_:)), "r", [.command, .shift]),
            item("Rename Tab…", #selector(renameTab(_:)), "t", [.command, .shift]),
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
            item("Search All Panes…", #selector(searchAll(_:)), "f", [.command, .option]),
            item("Browse Files", #selector(browseFiles(_:)), "o", [.command, .option]),
            item("Review Changes", #selector(reviewChanges(_:)), "d", [.command, .option]),
            item("Review Last Turn", #selector(reviewLastTurn(_:)), "d", [.command, .option, .control]),
            item("Review Branch", #selector(reviewBranch(_:)), "d", [.command, .option, .shift]),
        ])
        sub("View", [
            item("Hibernate or Wake Agent", #selector(hibernateAgent(_:)), "h", [.command, .option, .control]),
            item("Toggle Sidebar", #selector(toggleJmuxSidebar(_:)), "b"),
            item("Wider Sidebar", #selector(widerSidebar(_:)), "=", [.command, .option]),
            item("Narrower Sidebar", #selector(narrowerSidebar(_:)), "-", [.command, .option]),
            item("Toggle Side Panel", #selector(toggleSidePanel(_:)), "b", [.command, .option]),
            item("Add to Side Panel…", #selector(addSideAction(_:))),
            item("Zoom Pane", #selector(zoomPane(_:)), "\r", [.command, .shift]),
            item("Broadcast Input to All Panes", #selector(toggleBroadcast(_:)), "i", [.command, .option]),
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
            item("Last Workspace", #selector(lastWorkspace(_:)), "l", [.command, .control]),
            item("Previous Prompt", #selector(previousMark(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!)),
            item("Next Prompt", #selector(nextMark(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!)),
            .separator(),
            item("Focus Pane Left", #selector(focusLeft(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option]),
            item("Focus Pane Right", #selector(focusRight(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option]),
            item("Focus Pane Above", #selector(focusUp(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option]),
            item("Focus Pane Below", #selector(focusDown(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option]),
            item("Wider", #selector(growWidth(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .control]),
            item("Narrower", #selector(shrinkWidth(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .control]),
            item("Taller", #selector(growHeight(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .control]),
            item("Shorter", #selector(shrinkHeight(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .control]),
            .separator(),
            item("Command Palette…", #selector(togglePalette(_:)), "p", [.command, .shift]),
            .separator(),
            item("Jump to Latest Unread", #selector(jumpUnread(_:)), "u", [.command, .shift]),
            item("Show Notifications", #selector(showNotes(_:)), "i", [.command, .shift]),
            item("Mark All Read", #selector(clearNotes(_:)), "k", [.command, .shift]),
            item("Clear Scrollback", #selector(clearScrollback(_:)), "k"),
            .separator(),
        ]
        for i in 1...9 {
            let m = item("Workspace \(i)", #selector(selectNumbered(_:)), "\(i)"); m.tag = i - 1; nav.append(m)
        }
        sub("Go", nav)
        let win = NSMenu(title: "Window")
        win.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        win.addItem(.separator())
        win.addItem(item("Quick Terminal", #selector(quickTerminal(_:))))
        win.addItem(item("All Tasks", #selector(showTasks(_:)), "k", [.command, .option]))
        win.addItem(item("Test Runs", #selector(showRuns(_:)), "r", [.command, .option]))
        win.addItem(item("Ship", #selector(showShips(_:)), "s", [.command, .option]))
        win.addItem(item("Packs", #selector(showPacks(_:)), "p", [.command, .option]))
        win.addItem(item("Session Vault…", #selector(showVault(_:)), "j", [.command, .shift]))
        win.addItem(item("Record Pane", #selector(recordPane(_:))))
        win.addItem(item("Move Workspace to New Window", #selector(moveWorkspaceToWindow(_:))))
        win.addItem(item("Move Pane to New Workspace", #selector(breakPaneAction(_:))))
        win.addItem(item("Swap Pane with Next", #selector(swapPaneAction(_:))))
        let wi = NSMenuItem(); wi.submenu = win; main.addItem(wi)
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
        let bad = Keybinds.apply(to: main)
        if !bad.isEmpty { FileHandle.standardError.write("jmux: keybind lines that didn't apply: \(bad)\n".data(using: .utf8)!) }
    }
}
