import AppKit
import SwiftUI

/// 60: the whole run in one window: every task, where it stands, what it cost, and the buttons for it.
@MainActor
struct TasksView: View {
    @ObservedObject var state: AppState
    let show: (Workspace) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let r = state.taskRun {
                header(r)
                Divider()
                List(r.items, id: \.n) { it in row(r, it).padding(.vertical, 5) }
                    .listStyle(.inset)
            } else {
                VStack(spacing: 8) {
                    Text("No tasks running").font(.title3.weight(.semibold))
                    Text("Start some from a checklist, or describe a goal and let an agent plan them.").foregroundStyle(.secondary)
                    HStack {
                        Button("Plan Tasks…") { NSApp.sendAction(#selector(AppDelegate.planTasksAction(_:)), to: nil, from: nil) }
                        Button("Start from Checklist…") { NSApp.sendAction(#selector(AppDelegate.startTasksAction(_:)), to: nil, from: nil) }
                    }.padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 320)
    }

    private func header(_ r: TaskRun) -> some View {
        let over = r.bench ? r.items.filter { $0.state == .discarded }.count : r.doneCount
        let live = r.bench ? r.items.count : r.items.filter { $0.state != .discarded }.count
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.group).font(.title3.weight(.semibold)).lineLimit(1)
                Text(facts(r, over, live)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if r.paused { Button("Carry On") { _ = state.resumeTasks() }.keyboardShortcut(.defaultAction) }
            if r.items.contains(where: { $0.state == .queued }) { Button("Stop After These") { _ = state.stopTasks() }.help("Start no more tasks; the ones under way finish") }
            Button("Copy Report") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(state.taskReport, forType: .string)
            }.help("The run in Markdown, for a pull request")
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    private func facts(_ r: TaskRun, _ over: Int, _ live: Int) -> String {
        var f = ["\(over) of \(live) done"]
        if r.cost >= 0.005 { f.append(TaskLimits.money(r.cost) + (r.limits.total.map { " of \(TaskLimits.money($0))" } ?? "")) }
        if let b = r.limits.budget { f.append("\(TaskLimits.money(b)) a task") }
        if let c = r.limits.check { f.append("checked with \(c)") }
        if r.paused { f.append("paused") }
        return f.joined(separator: "  ·  ")
    }

    static func look(_ it: TaskRun.Item) -> (String, Color, String) {
        if it.stopped { return ("pause.circle.fill", .orange, "Stopped") }
        switch it.state {
        case .queued: return ("circle.dashed", .secondary, "Queued")
        case .running: return ("circle.dotted", .accentColor, "Working")
        case .blocked: return it.note.hasPrefix("Check failed") ? ("xmark.circle.fill", .red, "Check failed") : ("exclamationmark.circle.fill", .orange, "Needs you")
        case .checking: return ("checklist", .accentColor, "Checking")
        case .done: return ("checkmark.circle", .green, "Done")
        case .merged: return ("checkmark.circle.fill", .green, "Merged")
        case .discarded: return it.passed ? ("checkmark.circle", .green, "Passed") : it.note.hasPrefix("Failed") ? ("xmark.circle", .red, "Failed") : ("minus.circle", .secondary, "Discarded")
        }
    }

    private func row(_ r: TaskRun, _ it: TaskRun.Item) -> some View {
        let (symbol, tint, name) = Self.look(it)
        let note = it.note.isEmpty ? it.ws?.taskNote ?? "" : it.note
        let quiet = it.state == .merged || it.state == .discarded
        return HStack(spacing: 12) {
            Text("\(it.n)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 15)).accessibilityLabel(name)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.text).lineLimit(2).foregroundStyle(quiet ? .secondary : .primary).help(it.text)
                Text(note.isEmpty ? "\(name) · \(r.agentName(it))" : note).font(.caption).foregroundStyle(tint == .secondary ? Color.secondary : tint).lineLimit(1).help(note)
            }
            Spacer(minLength: 12)
            if !it.notes.isEmpty {
                Label("\(it.notes.count)", systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary).help(it.notes.joined(separator: "\n"))
            }
            if !it.changed.isEmpty { Text(it.changed).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            Text(it.cost >= 0.005 ? TaskLimits.money(it.cost) : "").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            HStack(spacing: 6) {
                if it.state == .done { Button("Merge") { _ = state.mergeTask(it.n) } }
                if it.state == .blocked, !it.waits { Button("Try Again") { _ = state.retryTask(it.n, agent: nil, fresh: false) } }
                if let ws = it.ws { Button("Show") { show(ws) } }
                if !quiet, !r.bench {
                    Button { if Sidebar.confirmDiscard(it.text) { _ = state.discardTask(it.n) } } label: { Image(systemName: "trash") }
                        .help("Discard this task").accessibilityLabel("Discard this task")
                }
            }
            .controlSize(.small).frame(minWidth: 150, alignment: .trailing)
        }
    }
}

extension AppDelegate {
    /// Window → Tasks.
    @objc func showTasks(_ sender: Any?) {
        if tasksWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 480),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Tasks"
            w.appearance = Theme.appearance
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: TasksView(state: state) { [weak self] ws in
                self?.state.select(ws); self?.window.window?.makeKeyAndOrderFront(nil)
            })
            w.setContentSize(NSSize(width: 820, height: 480))
            w.center()
            tasksWindow = w
        }
        if AppState.qa { tasksWindow?.setFrameOrigin(NSPoint(x: -9000, y: -8000)); tasksWindow?.orderBack(nil) }
        else { tasksWindow?.makeKeyAndOrderFront(nil) }
    }
}
