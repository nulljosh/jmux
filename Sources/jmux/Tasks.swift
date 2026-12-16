import AppKit
import UniformTypeIdentifiers

/// 13.0: tasks. A checklist becomes a crew: each open `- [ ]` line gets its own git worktree, workspace and agent,
/// a few at a time. jmux follows them (working, needs you, done), and a finished task is merged back in one step,
/// which also ticks its line, or discarded. An optional supervisor agent gets a prompt that tells it how to run
/// the rest with jmux's own commands.
final class TaskRun {
    enum State: String { case queued, running, blocked, checking, done, merged, discarded }

    final class Item {
        let n: Int
        let text: String
        let line: Int        // index in the plan file, to tick it off
        var branch: String
        let firstBranch: String
        var state: State = .queued
        var worked = false   // has the agent started on it?
        var note = ""
        weak var ws: Workspace?
        var path = ""        // the worktree
        var cost = 0.0       // dollars, as Claude Code reports them
        var budget: Double?  // this task's own limit, over the run's
        var stopped = false  // by a limit
        var exited = false   // its agent's command ended
        var tries = 0        // failed checks, this attempt
        var round = 0        // which check run counts: going back to work drops the one under way
        var failure = ""     // what the last check said
        var agent: String?   // who took it over, if not the run's agent
        var attempt = 1
        var after: [Int] = []  // tasks that have to be merged first (55)
        var waits = false    // under way when jmux quit (54)
        var conflicts = 0
        var began: Date?     // this agent's turn at it (58)
        var finished: Date?
        var seconds = 0.0    // turns before this one
        var costBefore = 0.0
        var passed = false
        var changed = ""     // "+12 −3", kept for the report once the worktree is gone
        var notes: [String] = []  // what people said about it (68)
        var landed: String?  // bench: the merge this task went in with the first time
        init(n: Int, text: String, line: Int, branch: String) { self.n = n; self.text = text; self.line = line; self.branch = branch; firstBranch = branch }
    }

    let plan: String
    let repo: String
    let base: String
    let agent: String
    let max: Int
    var items: [Item] = []
    /// The sidebar group: a planned run's goal, else the checklist's file name.
    var label: String?
    var group: String { label ?? (plan as NSString).lastPathComponent }
    var supervisor: Workspace?
    var limits = TaskLimits()
    var bench = false    // tasks that already landed, done again to compare agents (57)
    var tests: [String] = []
    var race = false     // every task is the same one, for another agent (56)
    var paused = false   // after a relaunch, until `jmux tasks resume`

    static func stamp() -> String { String(Int(Date().timeIntervalSince1970) % 100000, radix: 36) }

    init(plan: String, repo: String, base: String, agent: String, max: Int) {
        self.plan = plan; self.repo = repo; self.base = base; self.agent = agent; self.max = max
    }

    /// Open `- [ ] text` (or `* [ ]`) lines.
    static func parse(_ text: String) -> [(line: Int, text: String)] {
        text.components(separatedBy: "\n").enumerated().compactMap { i, l in
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- [ ] ") || t.hasPrefix("* [ ] ") else { return nil }
            let body = t.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : (i, body)
        }
    }

    static func slug(_ s: String) -> String {
        var out = "", dash = false
        for c in s.lowercased() {
            if c.isASCII, c.isLetter || c.isNumber { out.append(c); dash = false }
            else if !dash, !out.isEmpty { out.append("-"); dash = true }
            if out.count >= 32 { break }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func shq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    var doneCount: Int { items.filter { $0.state == .done || $0.state == .merged }.count }
    var active: Int { items.filter { [.running, .blocked, .checking].contains($0.state) }.count }
    func item(_ ws: Workspace?) -> Item? { ws.flatMap { w in items.first { $0.ws === w } } }
    func item(_ n: Int) -> Item? { items.first { $0.n == n } }
    var going: Bool { items.contains { [.queued, .running, .blocked, .checking].contains($0.state) } }
    /// What a task's pane runs. When the agent quits, the task is done even if it never reported a state.
    /// $JMUX_CLI is this app's own CLI, not whatever `jmux` comes first on the shell's PATH (an older install, say).
    func command(_ it: Item, _ prompt: String) -> String { "\(it.agent ?? agent) \(Self.shq(prompt)); \"$JMUX_CLI\" tasks exited" }
}

extension AppState {
    private func git(_ dir: String, _ args: [String]) -> (Int32, String) { Self.runWithError("/usr/bin/git", ["-C", dir] + args) }
    private func gitOut(_ dir: String, _ args: [String]) -> String {
        (Self.run("/usr/bin/git", ["-C", dir] + args) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Start a run from a checklist file. `agent` is the command each task runs, with the task as its last argument.
    func startTasks(plan: String, repo given: String? = nil, group: String? = nil, agent: String?, max: Int, supervisor: Bool, options: String = "") -> String {
        if let r = taskRun, r.going {
            return "error: a run from \(r.group) is still going (jmux tasks stop)"
        }
        guard let text = try? String(contentsOfFile: plan, encoding: .utf8) else { return "error: can't read \(plan)" }
        let dir = (plan as NSString).deletingLastPathComponent
        let repo = given ?? gitOut(dir, ["rev-parse", "--show-toplevel"])
        guard !repo.isEmpty else { return "error: \(dir) isn't in a git repo" }
        let base = gitOut(repo, ["rev-parse", "--abbrev-ref", "HEAD"])
        let open = TaskRun.parse(text)
        guard !open.isEmpty else { return "error: no open tasks (- [ ] lines) in \(plan)" }
        let cmd = agent.flatMap { $0.isEmpty ? nil : $0 } ?? ConfigFile.value("tasks-agent") ?? "claude"
        let r = TaskRun(plan: plan, repo: repo, base: base, agent: cmd, max: Swift.max(1, max))
        r.label = group
        switch TaskLimits.parse(options, repo: repo) {
        case .failure(let e): return "error: " + e.message
        case .success(let l): r.limits = l
        }
        let stamp = TaskRun.stamp(), ordered = open.map { TaskRun.order($0.text) }
        r.items = open.enumerated().map { i, t in
            TaskRun.Item(n: i + 1, text: ordered[i].text, line: t.line, branch: "task/\(stamp)-\(i + 1)-\(TaskRun.slug(ordered[i].text))")
        }
        switch TaskRun.resolve(text, ordered.map(\.after)) {
        case .failure(let e): return "error: " + e.message
        case .success(let after): for (it, a) in zip(r.items, after) { it.after = a }
        }
        taskRun = r
        if supervisor {
            let ws = newWorkspace(cwd: repo, name: "Supervisor", command: "\(cmd) \(TaskRun.shq(supervisorPrompt(r)))")
            ws.group = r.group
            r.supervisor = ws
        }
        fillTasks()
        emit("tasks-started", detail: "\(r.items.count) from \(r.group)")
        return tasksStatus
    }

    /// Start queued tasks until `max` are running.
    func fillTasks() {
        guard let r = taskRun, !r.paused else { return }
        for it in r.items where it.state == .queued && r.active < r.max && r.waiting(it).isEmpty {
            if let t = r.limits.total, r.cost >= t { break }  // the run's money is spent: the rest wait for more
            startTask(it, prompt: it.text)
        }
        refreshTaskNotes()
        save()
    }

    /// Open a task's worktree, with its agent on `prompt`.
    @discardableResult
    func startTask(_ it: TaskRun.Item, prompt: String, select: Bool = true) -> Bool {
        guard let r = taskRun else { return false }
        it.began = Date(); it.finished = nil; it.passed = false; it.costBefore = it.cost
        switch newWorktree(branch: it.branch, from: r.repo, command: r.command(it, prompt), select: select && !r.bench, at: it.landed.map { "\($0)^1" }) {
        case .success(let ws):
            ws.group = r.group
            ws.customName = String((r.race || r.bench ? "\(it.agent ?? r.agent): \(it.text)" : it.text).prefix(48))
            it.ws = ws
            it.path = ws.focused.cwd
            it.state = .running
            it.note = ""
            emit("task-started", workspace: ws, detail: "\(it.n) \(it.text)")
            return true
        case .failure(let f):
            it.state = .discarded
            it.note = f.message
            return false
        }
    }

    /// Agent state from hooks, for a pane in a task's workspace.
    func taskAgentChanged(_ p: Pane, _ s: AgentState?) {
        guard let r = taskRun, let it = r.item(p.workspace), it.state != .merged, it.state != .discarded, !it.stopped else { return }
        switch s {
        case .working: it.worked = true; it.waits = false; it.state = .running; it.note = ""
        case .blocked: it.state = .blocked
        case .idle: if it.worked { finishTask(it) }
        case nil:
            // The prompt came back, so the agent left. Or the shell was slow to start and that's its first prompt, arriving
            // after the agent's first word: see if it's still so in a moment.
            let round = it.round
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak p] in
                guard let self, let p, it.worked, it.round == round, p.agent == nil, !p.running, self.taskRun?.item(p.workspace) === it else { return }
                self.finishTask(it); self.refreshTaskNotes()
            }
        }
        refreshTaskNotes()
    }

    /// A task's workspace closed by hand: a task still going is dropped (its worktree stays, to look at or remove),
    /// so it doesn't hold the run open; a planner still planning stops planning.
    func taskWorkspaceClosed(_ ws: Workspace) {
        if let r = taskRun, let it = r.item(ws), [.running, .blocked, .checking, .queued].contains(it.state) {
            it.state = .discarded
            it.note = "Closed"
            it.ws = nil
            emit("task-discarded", detail: "\(it.n) \(it.text)")
            DispatchQueue.main.async { self.fillTasks() }
        }
        if let p = taskPlan, p.ws === ws, p.state == .planning { p.state = .empty }
    }

    /// `jmux tasks exited`: the agent's command ended.
    func taskExited(_ p: Pane) {
        guard let it = taskRun?.item(p.workspace) else { return }
        it.exited = true
        finishTask(it)
    }

    /// The agent has stopped. With a check, that has to pass first.
    private func finishTask(_ it: TaskRun.Item) {
        guard it.state == .running || it.state == .blocked, !it.stopped else { return }
        if let c = taskRun?.limits.check { checkTask(it, c) } else { completeTask(it) }
    }

    func completeTask(_ it: TaskRun.Item) {
        it.passed = true
        if taskRun?.bench == true { benchDone(it, passed: true); return }
        it.state = .done
        it.note = ""
        it.finished = Date()
        emit("task-done", workspace: it.ws, detail: "\(it.n) \(it.text)")
        fillTasks()
        autoMerge(it)
    }

    /// "+12 −3" for what a task changed against the base, committed or not.
    func taskDiff(_ it: TaskRun.Item) -> String {
        guard let r = taskRun, !it.path.isEmpty, FileManager.default.fileExists(atPath: it.path) else { return "" }
        let s = gitOut(it.path, ["diff", "--shortstat", r.base])
        let n = { (word: String) -> Int in
            guard let range = s.range(of: " \(word)") else { return 0 }
            return Int(s[..<range.lowerBound].split(separator: " ").last ?? "") ?? 0
        }
        let new = gitOut(it.path, ["ls-files", "--others", "--exclude-standard"]).split(separator: "\n").count
        let add = n("insertion"), del = n("deletion")
        if add == 0 && del == 0 && new == 0 { return "no changes" }
        return "+\(add) −\(del)" + (new > 0 ? " · \(new) new" : "")
    }

    /// What the merge that just went in changed.
    private func taskDiffLanded(_ r: TaskRun) -> String {
        let s = gitOut(r.repo, ["diff", "--shortstat", "HEAD^1", "HEAD"])
        let n = { (word: String) in s.range(of: "[0-9]+ \(word)", options: .regularExpression).map { s[$0].prefix { $0.isNumber } }.map(String.init) ?? "0" }
        return "+\(n("insertion")) −\(n("deletion"))"
    }

    func refreshTaskNotes() {
        guard let r = taskRun else { return }
        saveTasks()
        for it in r.items {
            if it.state == .queued {
                let w = r.waiting(it), gone = w.filter { $0.state == .discarded }
                it.note = gone.isEmpty ? (w.isEmpty ? "" : "After \(w.map { String($0.n) }.joined(separator: ", "))")
                    : "Waits for \(gone.map { String($0.n) }.joined(separator: ", ")), which was discarded · retry that one, or discard this"
            }
            guard let ws = it.ws else { continue }
            let note: String?
            switch it.state {
            case .done:
                let money = it.cost >= 0.005 ? " · \(TaskLimits.money(it.cost))" : ""
                let diff = taskDiff(it)
                note = it.note.isEmpty ? "Done · \(diff)\(money)\(diff == "no changes" ? "" : " · ready to merge")" : it.note
            default: note = it.note.isEmpty ? nil : it.note
            }
            if ws.taskNote != note { ws.taskNote = note; ws.objectWillChange.send() }
        }
        objectWillChange.send()
    }

    /// Commit what the agent left, merge the branch into the base, tick the line, and remove the worktree.
    /// A conflict is backed out and the task stays done, to fix or discard.
    func mergeTask(_ n: Int) -> String {
        guard let r = taskRun, let it = r.item(n) else { return "error: no task \(n)" }
        guard it.state == .done else { return "error: task \(n) is \(it.state.rawValue), not done" }
        guard gitOut(r.repo, ["status", "--porcelain", "--untracked-files=no"]).isEmpty else {
            return "error: \(r.repo) has uncommitted changes; commit or stash them first"
        }
        if !gitOut(it.path, ["status", "--porcelain"]).isEmpty {
            _ = git(it.path, ["add", "-A"])
            let (c, e) = git(it.path, ["commit", "-q", "-m", it.text])
            guard c == 0 else { return "error: commit failed: \(e.trimmingCharacters(in: .whitespacesAndNewlines))" }
        }
        if gitOut(r.repo, ["rev-list", "--count", "\(r.base)..\(it.branch)"]) == "0" { return "error: task \(n) changed nothing" }
        let current = gitOut(r.repo, ["rev-parse", "--abbrev-ref", "HEAD"])
        guard current == r.base else { return "error: \(r.repo) is on \(current), not \(r.base)" }
        let (code, err) = git(r.repo, ["merge", "--no-ff", "-q", "-m", "Merge task: \(it.text)", it.branch])
        if code != 0 {
            let files = gitOut(r.repo, ["diff", "--name-only", "--diff-filter=U"]).split(separator: "\n").joined(separator: ", ")
            _ = git(r.repo, ["merge", "--abort"])
            // Not a conflict: another git is at work there, say, or a hook said no.
            if files.isEmpty { return "error: git: " + err.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }
            it.note = "Merge conflict in \(files) · fix here or discard"
            refreshTaskNotes()
            emit("task-conflict", workspace: it.ws, detail: "\(it.n) \(files)")
            return "conflict\t\(files)"
        }
        it.changed = taskDiffLanded(r)
        record(it, "merged")
        tick(r, it)
        // The ticked line goes into the merge commit, so the repo stays clean for the next merge.
        if gitOut(r.repo, ["ls-files", r.plan]).isEmpty == false, !gitOut(r.repo, ["status", "--porcelain", r.plan]).isEmpty {
            _ = git(r.repo, ["add", r.plan])
            _ = git(r.repo, ["commit", "-q", "--amend", "--no-edit"])
        }
        if let ws = it.ws { closeTaskWorkspace(ws, r) }
        _ = git(r.repo, ["worktree", "remove", "--force", it.path])
        _ = git(r.repo, ["branch", "-q", "-d", it.branch])
        it.state = .merged
        it.ws = nil
        emit("task-merged", detail: "\(it.n) \(it.text)")
        endRace(winner: it)
        fillTasks()  // what was waiting for this one
        return "merged\t\(it.branch)"
    }

    /// Throw a task's work away: close its workspace, remove the worktree and branch. A queued task is just dropped.
    func discardTask(_ n: Int) -> String {
        guard let r = taskRun, let it = r.item(n) else { return "error: no task \(n)" }
        guard it.state != .merged, it.state != .discarded else { return "error: task \(n) is \(it.state.rawValue)" }
        if it.state != .queued { record(it, "discarded") }
        if let ws = it.ws { closeTaskWorkspace(ws, r) }
        if !it.path.isEmpty {
            _ = git(r.repo, ["worktree", "remove", "--force", it.path])
            _ = git(r.repo, ["branch", "-q", "-D", it.branch])
        }
        it.state = .discarded
        it.ws = nil
        emit("task-discarded", detail: "\(it.n) \(it.text)")
        fillTasks()
        return "discarded"
    }

    /// Don't start any more; running tasks carry on.
    func stopTasks() -> String {
        guard let r = taskRun else { return "error: no run" }
        let q = r.items.filter { $0.state == .queued }
        q.forEach { $0.state = .discarded }
        refreshTaskNotes()
        return "stopped\t\(q.count) queued dropped"
    }

    /// Closing the last workspace quits jmux, and a run that merges by itself shouldn't: leave one open on the repo.
    func closeTaskWorkspace(_ ws: Workspace, _ r: TaskRun) {
        if workspaces.count == 1 { newWorkspace(cwd: r.repo) }
        closeWorkspace(ws, record: false)
    }

    private func tick(_ r: TaskRun, _ it: TaskRun.Item) {
        guard var lines = (try? String(contentsOfFile: r.plan, encoding: .utf8))?.components(separatedBy: "\n"),
              it.line >= 0, it.line < lines.count, lines[it.line].contains("[ ] "), lines[it.line].contains(it.text) else { return }
        lines[it.line] = lines[it.line].replacingOccurrences(of: "[ ] ", with: "[x] ", options: [], range: lines[it.line].range(of: "[ ] "))
        try? lines.joined(separator: "\n").write(toFile: r.plan, atomically: true, encoding: .utf8)
    }

    /// One line per task: number, state, pane id, branch, diff, task, cost, note.
    var tasksStatus: String {
        guard let r = taskRun else { return "" }
        return r.items.map { it in
            [String(it.n), it.state.rawValue, it.ws?.focused.id.uuidString ?? "-", it.branch,
             [.done, .running, .blocked, .checking].contains(it.state) ? taskDiff(it) : "", it.text,
             it.cost > 0 ? TaskLimits.money(it.cost) : "", it.state == .done && it.note.isEmpty ? "" : it.note].joined(separator: "\t")
        }.joined(separator: "\n")
    }

    func supervisorPrompt(_ r: TaskRun) -> String {
        """
        You are supervising coding agents in jmux. Each open task in \(r.plan) runs in its own git worktree and jmux \
        workspace, \(r.max) at a time, branched from \(r.base) in \(r.repo). Don't edit files yourself. \
        `jmux tasks` lists them: number, state (queued, running, blocked, checking, done, merged, discarded), pane id, \
        branch, diff, task, cost, note. `jmux read <pane id>` shows an agent's screen, `jmux msg <pane id> "..."` answers it or sends it \
        back with notes, and `jmux wait <pane id> --until done` waits for it. When a task is done, review it with \
        `git -C \(r.repo) diff \(r.base)...<branch>`, then `jmux tasks merge <number>`, or `jmux tasks discard <number>`. \
        `jmux tasks retry <number>` has an agent take a stuck one over. Don't raise a spending limit yourself: ask. \
        Merge one at a time. If a merge conflicts, tell the task's agent what to fix. When all are merged or discarded, \
        say what shipped.
        """
    }
}

extension AppDelegate {
    /// File → Start Tasks from Checklist…: pick a Markdown file; each open `- [ ]` line gets an agent.
    @objc func startTasksAction(_ sender: Any?) {
        let p = NSOpenPanel()
        p.message = "Pick a checklist. Each open \"- [ ]\" line runs as its own agent in its own worktree."
        p.allowedContentTypes = [.plainText, .init(filenameExtension: "md") ?? .plainText]
        p.directoryURL = URL(fileURLWithPath: state.selected?.focused.cwd ?? Home.path)
        guard p.runModal() == .OK, let url = p.url else { return }
        let r = state.startTasks(plan: url.path, agent: nil, max: 3, supervisor: false)
        if r.hasPrefix("error: ") {
            let a = NSAlert(); a.messageText = "Couldn't start the tasks"; a.informativeText = String(r.dropFirst(7)); a.runModal()
        }
    }
}
