import AppKit

/// 17.0: plans. Give jmux a goal instead of a checklist: a planner agent reads the repo and writes the checklist,
/// one independent task per line. You look it over (or edit it), then start it, and the tasks run as in 13.0.
/// With --go the run starts as soon as the plan is written.
final class TaskPlan {
    enum State: String { case planning, ready, empty, started }
    let goal: String
    let repo: String
    let file: String
    let agent: String
    let max: Int
    let go: Bool
    let supervisor: Bool
    var state: State = .planning
    var options = ""     // the run's limits, as given (51)
    var count = 0
    var worked = false
    weak var ws: Workspace?
    /// The goal names the sidebar group that holds the planner and then its tasks.
    var group: String { goal.count > 40 ? String(goal.prefix(39)) + "…" : goal }

    init(goal: String, repo: String, file: String, agent: String, max: Int, go: Bool, supervisor: Bool) {
        self.goal = goal; self.repo = repo; self.file = file; self.agent = agent; self.max = max; self.go = go; self.supervisor = supervisor
    }
}

extension AppState {
    /// Start a planner on `goal` in the repo around `cwd`.
    func planTasks(goal: String, cwd: String, agent: String?, max: Int, go: Bool, supervisor: Bool, options: String = "") -> String {
        let g = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !g.isEmpty else { return "error: tasks plan \"<goal>\"" }
        if let p = taskPlan, p.state == .planning, p.ws != nil { return "error: already planning \(p.goal)" }
        if let r = taskRun, r.going {
            return "error: a run from \(r.group) is still going (jmux tasks stop)"
        }
        let repo = (Self.run("/usr/bin/git", ["-C", cwd, "rev-parse", "--show-toplevel"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repo.isEmpty else { return "error: \(cwd) isn't in a git repo" }
        let dir = supportDir.appendingPathComponent("plans").path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var name = "\((repo as NSString).lastPathComponent)-\(TaskRun.slug(g)).md", i = 2
        while FileManager.default.fileExists(atPath: dir + "/" + name) {
            name = "\((repo as NSString).lastPathComponent)-\(TaskRun.slug(g))-\(i).md"; i += 1
        }
        let file = dir + "/" + name
        let cmd = agent.flatMap { $0.isEmpty ? nil : $0 } ?? ConfigFile.value("tasks-agent") ?? "claude"
        let plan = TaskPlan(goal: g, repo: repo, file: file, agent: cmd, max: Swift.max(1, max), go: go, supervisor: supervisor)
        if case .failure(let e) = TaskLimits.parse(options, repo: repo) { return "error: " + e.message }  // now, not once it's planned
        plan.options = options
        let ws = newWorkspace(cwd: repo, name: "Plan: " + String(g.prefix(40)),
                              command: "\(cmd) \(TaskRun.shq(plannerPrompt(plan))); \"$JMUX_CLI\" tasks planned")
        ws.group = plan.group
        ws.taskNote = "Planning"
        plan.ws = ws
        taskPlan = plan
        emit("plan-started", workspace: ws, detail: g)
        return "planning\t\(file)\t\(ws.focused.id.uuidString)"
    }

    func plannerPrompt(_ p: TaskPlan) -> String {
        """
        Plan this for a team of coding agents working in parallel, each in its own git worktree of \(p.repo): \(p.goal) \
        Read the code you need to first. Then write a Markdown checklist to \(p.file), a title line, then one \
        "- [ ] " line per task. Make each task something one agent can finish alone and that doesn't depend on \
        another task in the list where you can: say which files or parts it touches and what done looks like, in one line. \
        Prefer 3 to 8 tasks. A task that needs others merged first starts with their \
        numbers: "- [ ] after 1, 2: …". Don't change any code yourself. \
        When the file is written, say so in one line and stop.
        """
    }

    /// The planner's state from hooks: working, then idle or gone means it's done writing.
    func planAgentChanged(_ p: Pane, _ s: AgentState?) {
        guard let plan = taskPlan, plan.state == .planning, plan.ws === p.workspace else { return }
        switch s {
        case .working: plan.worked = true
        case .blocked: break
        case .idle, nil: if plan.worked { planFinished() }
        }
    }

    /// `jmux tasks planned`: the planner's command ended.
    func planExited(_ p: Pane) {
        guard let plan = taskPlan, plan.state == .planning, plan.ws === p.workspace else { return }
        planFinished()
    }

    private func planFinished() {
        guard let plan = taskPlan, plan.state == .planning else { return }
        let text = (try? String(contentsOfFile: plan.file, encoding: .utf8)) ?? ""
        plan.count = TaskRun.parse(text).count
        if plan.count == 0 {
            plan.state = .empty
            plan.ws?.taskNote = "No plan written · see what the planner said"
            emit("plan-empty", workspace: plan.ws, detail: plan.goal)
            return
        }
        plan.state = .ready
        emit("plan-ready", workspace: plan.ws, detail: "\(plan.count)\t\(plan.file)")
        if plan.go { _ = startPlan(); return }
        plan.ws?.taskNote = "Plan ready · \(plan.count) task\(plan.count == 1 ? "" : "s") · Start Tasks to run them"
        if let pane = plan.ws?.focused {
            notify(pane: pane, title: "Plan ready", body: "\(plan.count) tasks for \(plan.goal)")
        }
        objectWillChange.send()
    }

    /// Run the plan's checklist (as it is now, edits and all).
    func startPlan() -> String {
        guard let plan = taskPlan else { return "error: no plan" }
        guard plan.state == .ready else { return "error: the plan is \(plan.state.rawValue)" }
        let r = startTasks(plan: plan.file, repo: plan.repo, group: plan.group, agent: plan.agent, max: plan.max, supervisor: plan.supervisor, options: plan.options)
        if r.hasPrefix("error") { return r }
        plan.state = .started
        plan.ws?.taskNote = "Planned \(plan.count) task\(plan.count == 1 ? "" : "s")"
        objectWillChange.send()
        return r
    }

    /// state, file, open tasks, goal.
    var planStatus: String {
        guard let p = taskPlan else { return "" }
        return [p.state.rawValue, p.file, String(p.count), p.goal].joined(separator: "\t")
    }

    func isPlanner(_ ws: Workspace) -> Bool { taskPlan?.ws === ws }
}

extension AppDelegate {
    /// File → Plan Tasks…: a goal in, a planner out.
    @objc func planTasksAction(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "Plan Tasks"
        a.informativeText = "Describe the goal. An agent reads the repo and writes a checklist of tasks that can run side by side; you look it over, then start them."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "Add sign in with Apple"
        a.accessoryView = field
        a.addButton(withTitle: "Plan"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let r = state.planTasks(goal: field.stringValue, cwd: state.selected?.focused.cwd ?? Home.path, agent: nil, max: 3, go: false, supervisor: false)
        if r.hasPrefix("error: ") {
            let b = NSAlert(); b.messageText = "Couldn't start planning"; b.informativeText = String(r.dropFirst(7)); b.runModal()
        }
    }
}
