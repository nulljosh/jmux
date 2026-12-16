import AppKit

/// Supervisor 2 (51 to 53): what a run of tasks may spend, what proves a task is done, and what to do when it isn't.
/// Costs come from Claude Code's status line at API prices, so other agents run without a limit.
struct TaskLimits: Codable {
    var budget: Double?      // dollars for each task
    var total: Double?       // dollars for the whole run
    var check: String?       // a command that has to pass in the task's worktree before it counts as done
    var retries = 2          // how often a failed check goes back to the agent
    var then: String?        // after that, one more go with this agent
    var merge = false        // merge a task by itself once its check passes (55)

    /// "budget=2", "check=npm test", …, separated by U+001F; what isn't given comes from the config (`tasks-budget`…).
    /// The check can also be saved for a repo, in git's own config, which a clone never brings along.
    static func parse(_ s: String, repo: String) -> Result<TaskLimits, SimError> {
        var given: [String: String] = [:]
        for part in s.split(separator: "\u{1F}") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2 { given[kv[0]] = kv[1] }
        }
        let team = AppState.repoTaskSettings(repo)  // 66: the numbers in the repo's jmux.json, if yours say nothing
        func value(_ k: String) -> String? {
            let v = given[k] ?? ConfigFile.value("tasks-\(k)") ?? team[k]
            return v.flatMap { $0.isEmpty || $0 == "off" ? nil : $0 }
        }
        var l = TaskLimits()
        for (k, path) in [("budget", \TaskLimits.budget), ("total", \TaskLimits.total)] {
            guard let v = value(k) else { continue }
            guard let d = dollars(v) else { return .failure(SimError("\(k) is in dollars, like 2 or 0.50, not \(v)")) }
            l[keyPath: path] = d
        }
        l.check = given["check"] != nil ? value("check") : savedCheck(repo) ?? value("check")
        l.then = value("then")
        l.merge = given["merge"] == "1"
        if l.merge, l.check == nil { return .failure(SimError("--merge needs a check to pass first: --check \"npm test\", or jmux tasks check")) }
        if let v = given["retries"] ?? ConfigFile.value("tasks-retries") ?? team["retries"], !v.isEmpty {
            guard let n = Int(v), (0...20).contains(n) else { return .failure(SimError("retries is a number from 0 to 20, not \(v)")) }
            l.retries = n
        }
        return .success(l)
    }

    static func dollars(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: "$", with: "")).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    static func savedCheck(_ repo: String) -> String? {
        let s = (AppState.run("/usr/bin/git", ["-C", repo, "config", "--get", "jmux.tasksCheck"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        return s.isEmpty ? nil : s
    }

    static func money(_ d: Double) -> String { String(format: "$%.2f", d) }
}

extension TaskRun {
    var cost: Double { items.reduce(0) { $0 + $1.cost } }
    /// Why this task may not go on, or nil when it may.
    func over(_ it: Item) -> String? {
        if let b = it.budget ?? limits.budget, it.cost >= b { return "its \(TaskLimits.money(b)) limit" }
        if let t = limits.total, cost >= t { return "the run's \(TaskLimits.money(t)) limit" }
        return nil
    }
}

extension AppState {
    // MARK: 51, what a task may spend

    /// Claude's status line said a task's session spent this much more.
    func taskSpent(_ ws: Workspace?, _ spent: Double) {
        guard spent > 0, let r = taskRun, let it = r.item(ws) else { return }
        it.cost += spent
        var stopped = false
        // Over the run's limit, everyone stops; over its own, just this one. Work that's already done is left alone.
        for t in r.items where (t.state == .running || t.state == .blocked) && !t.stopped {
            if let why = r.over(t) { stopTask(t, why); stopped = true }
        }
        if stopped { refreshTaskNotes() } else { objectWillChange.send() }
    }

    private func stopTask(_ it: TaskRun.Item, _ why: String) {
        if taskRun?.bench == true { benchDone(it, passed: false); return }
        it.stopped = true
        it.state = .blocked
        it.note = "Stopped at \(TaskLimits.money(it.cost)), \(why) · jmux tasks budget"
        guard let ws = it.ws, let p = agentPane(ws) else { return }
        if p.agent == .working || p.agent == .blocked { p.view.term.send(txt: "\u{1b}") }  // what you'd press to interrupt it
        if p.agent != nil { setAgent(.idle, pane: p) }
        emit("task-limit", workspace: ws, detail: "\(it.n) \(TaskLimits.money(it.cost)) \(it.text)")
        notify(pane: p, title: "Task stopped", body: "\(it.text) reached \(why)")
    }

    /// `jmux tasks budget [dollars|off] [task N | total]`: show the limits, or change one; a task stopped by it goes on.
    func taskBudget(_ amount: String, for who: String) -> String {
        guard let r = taskRun else { return "error: no run" }
        if !amount.isEmpty {
            var d: Double?
            if amount != "off" {
                guard let v = TaskLimits.dollars(amount) else { return "error: a limit is in dollars, like 2 or 0.50, or off" }
                d = v
            }
            switch who {
            case "": r.limits.budget = d
            case "total": r.limits.total = d
            default:
                guard let it = Int(who).flatMap(r.item) else { return "error: no task \(who)" }
                it.budget = d ?? .infinity
            }
            for it in r.items where it.stopped && r.over(it) == nil { carryOn(it) }
            fillTasks()
        }
        let m = { (d: Double?) in d.map(TaskLimits.money) ?? "off" }
        let own = r.items.compactMap { it in it.budget.map { "task \(it.n)\t\($0.isFinite ? TaskLimits.money($0) : "off")" } }
        return (["spent\t\(TaskLimits.money(r.cost))", "each\t\(m(r.limits.budget))", "total\t\(m(r.limits.total))"] + own).joined(separator: "\n")
    }

    private func carryOn(_ it: TaskRun.Item) {
        it.stopped = false
        tell(it, "You have more to spend now. Carry on from where you stopped.")
    }

    // MARK: 52, what proves it's done

    /// Run the check in the task's worktree, with the user's own shell and PATH. It passes, or its last lines go back
    /// to the agent; after `retries` of those it's another agent's turn (53), or yours.
    func checkTask(_ it: TaskRun.Item, _ command: String) {
        guard let r = taskRun else { return }
        it.state = .checking
        it.note = "Checking · \(command)"
        it.finished = Date()
        bringTests(it)
        it.round += 1
        let round = it.round, log = checkLog(it), started = Date()
        try? FileManager.default.createDirectory(atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log, contents: nil, attributes: [.posixPermissions: 0o600])
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-lc", command]
        p.currentDirectoryURL = URL(fileURLWithPath: it.path)
        p.standardInput = FileHandle.nullDevice
        // A file, not a pipe: a server the check leaves behind would hold a pipe open for good.
        let out = FileHandle(forWritingAtPath: log)
        p.standardOutput = out ?? FileHandle.nullDevice; p.standardError = out ?? FileHandle.nullDevice
        let minutes = Double(ConfigFile.value("tasks-check-minutes") ?? "").flatMap { $0 > 0 ? $0 : nil } ?? 15
        var late = false
        p.terminationHandler = { [weak self, weak r] p in
            // An agent that says it's idle may be about to quit: give it a moment, so its next message goes to the right place.
            let wait = max(0, 1.5 - Date().timeIntervalSince(started))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                try? out?.close()
                guard let self, let r, self.taskRun === r, it.state == .checking, it.round == round else { return }
                if p.terminationStatus == 0 && !late { self.completeTask(it) }
                else { self.checkFailed(it, command, late ? "took more than \(Int(minutes)) min" : "exit \(p.terminationStatus)") }
            }
        }
        do { try p.run() } catch { checkFailed(it, command, "it couldn't start") ; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + minutes * 60) { if p.isRunning { late = true; p.terminate() } }
        emit("task-checking", workspace: it.ws, detail: "\(it.n) \(command)")
        refreshTaskNotes()
    }

    func checkLog(_ it: TaskRun.Item) -> String {
        supportDir.appendingPathComponent("checks/\(it.branch.replacingOccurrences(of: "/", with: "-")).log").path
    }

    /// The end of a check's output on one line, safe to type into a terminal: no control characters, which would be keys.
    private func lastLines(_ it: TaskRun.Item) -> String {
        let text = (FileManager.default.contents(atPath: checkLog(it))).map { String(decoding: $0.suffix(4000), as: UTF8.self) } ?? ""
        let plain = text.replacingOccurrences(of: "\u{1b}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        let lines = plain.components(separatedBy: .newlines).map { l in
            String(String.UnicodeScalarView(l.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        return String(lines.suffix(12).joined(separator: " | ").suffix(900))
    }

    private func checkFailed(_ it: TaskRun.Item, _ command: String, _ how: String) {
        guard let r = taskRun else { return }
        it.tries += 1
        let said = lastLines(it)
        it.failure = "`\(command)` failed (\(how))" + (said.isEmpty ? "" : ". It ended with: \(said)")
        emit("task-check-failed", workspace: it.ws, detail: "\(it.n) \(how) \(command)")
        it.state = .blocked
        if let why = r.over(it) { stopTask(it, why); refreshTaskNotes(); return }
        if it.tries <= r.limits.retries {
            tell(it, "jmux ran the check for this task and \(it.failure) Find the cause and fix it, run the check yourself, and stop once it passes.")
        } else if r.bench {
            benchDone(it, passed: false)
        } else if let next = r.limits.then, it.agent != next {
            _ = retryTask(it.n, agent: next, fresh: false)
        } else {
            it.note = "Check failed \(it.tries == 1 ? "once" : "\(it.tries) times") · \(command)"
            if let p = it.ws.flatMap(agentPane) { notify(pane: p, title: "Check failed", body: it.text) }
        }
        refreshTaskNotes()
    }

    /// Say something to a task's agent: at its prompt while it's there, or by starting it again once it has quit.
    func tell(_ it: TaskRun.Item, _ text: String) {
        guard let r = taskRun, let ws = it.ws, let p = agentPane(ws) else { return }
        it.state = .running
        it.note = ""
        it.worked = false
        if p.agent != nil, !it.exited {
            p.view.term.send(txt: text)
            p.view.term.send(txt: "\r")
            setAgent(.working, pane: p)
        } else {
            it.exited = false
            p.view.term.send(txt: r.command(it, "\(it.text). \(text)") + "\r")
        }
        refreshTaskNotes()
    }

    // MARK: 53, another go

    /// `jmux tasks retry N ["claude --model opus"] [fresh]`: another agent, or the same one, takes the task over. It carries
    /// on from the work that's there, or starts again from the base on a branch of its own.
    func retryTask(_ n: Int, agent: String?, fresh: Bool) -> String {
        guard let r = taskRun, let it = r.item(n) else { return "error: no task \(n)" }
        guard it.state != .merged else { return "error: task \(n) is merged" }
        guard it.state != .queued else { return "error: task \(n) hasn't started" }
        it.waits = false; it.conflicts = 0
        record(it, "handed over")
        let clean = fresh || it.path.isEmpty || !FileManager.default.fileExists(atPath: it.path)
        let old = (ws: it.ws, path: it.path, branch: it.branch)
        if let a = agent, !a.isEmpty { it.agent = a }
        it.round += 1; it.tries = 0; it.stopped = false; it.exited = false; it.worked = false; it.note = ""
        var prompt = it.text
        if clean {
            it.attempt += 1
            it.branch = it.firstBranch + "-try\(it.attempt)"
        } else {
            prompt += ". Another agent worked on this in this folder before you: look at what it did with git log and git diff \(r.base), keep what's good and finish the task."
            if !it.failure.isEmpty { prompt += " Its check did not pass: \(it.failure)" }
        }
        it.failure = ""
        guard startTask(it, prompt: prompt, select: false) else { refreshTaskNotes(); return "error: \(it.note)" }
        // The new one is open by now: closing the last workspace would quit jmux.
        if let ws = old.ws { closeWorkspace(ws, record: false) }
        if clean, !old.path.isEmpty {
            _ = Self.runWithError("/usr/bin/git", ["-C", r.repo, "worktree", "remove", "--force", old.path])
            _ = Self.runWithError("/usr/bin/git", ["-C", r.repo, "branch", "-q", "-D", old.branch])
        }
        emit("task-retry", workspace: it.ws, detail: "\(it.n) \(it.agent ?? r.agent)")
        refreshTaskNotes()
        save()
        return "retrying\t\(it.agent ?? r.agent)"
    }
}
