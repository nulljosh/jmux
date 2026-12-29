import Foundation

/// 54: a run of tasks outlives the app. `tasks.json` keeps what the workspaces don't: the checklist, limits, costs and
/// where each task stood. Agents don't spend money by themselves after a relaunch: what was under way waits for
/// `jmux tasks resume`. (With `detach = true` the agents never stopped, so nothing waits.)
private struct SavedRun: Codable {
    struct Item: Codable {
        var n: Int, text: String, line: Int, branch: String, firstBranch: String, state: String, note: String, path: String
        var cost: Double, budget: Double?, stopped: Bool, tries: Int, failure: String, agent: String?, attempt: Int, after: [Int]
        var began: Date?, finished: Date?, seconds: Double, costBefore: Double, passed: Bool, changed: String, landed: String?, notes: [String]?
    }
    var plan: String, repo: String, base: String, agent: String, max: Int, label: String?, race: Bool, bench: Bool, tests: [String]
    var limits: TaskLimits
    var items: [Item]
}

extension AppState {
    private var tasksFile: URL { supportDir.appendingPathComponent("tasks.json") }

    /// Kept while there's anything left to do or merge.
    func saveTasks() {
        guard let r = taskRun else { return }
        guard r.going || r.items.contains(where: { $0.state == .done }) else { try? FileManager.default.removeItem(at: tasksFile); return }
        let s = SavedRun(plan: r.plan, repo: r.repo, base: r.base, agent: r.agent, max: r.max, label: r.label, race: r.race, bench: r.bench, tests: r.tests, limits: r.limits, items: r.items.map {
            // JSON has no infinity: a task with its limit off is saved as zero, which no limit can be.
            .init(n: $0.n, text: $0.text, line: $0.line, branch: $0.branch, firstBranch: $0.firstBranch, state: $0.state.rawValue, note: $0.note,
                  path: $0.path, cost: $0.cost, budget: $0.budget.map { $0.isFinite ? $0 : 0 }, stopped: $0.stopped, tries: $0.tries,
                  failure: $0.failure, agent: $0.agent, attempt: $0.attempt, after: $0.after,
                  began: $0.began, finished: $0.finished, seconds: $0.seconds, costBefore: $0.costBefore, passed: $0.passed, changed: $0.changed, landed: $0.landed, notes: $0.notes)
        })
        guard let d = try? JSONEncoder().encode(s) else { return }
        try? d.write(to: tasksFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tasksFile.path)
    }

    /// After the workspaces are back.
    func restoreTasks() {
        guard let d = try? Data(contentsOf: tasksFile) else { return }
        guard let s = try? JSONDecoder().decode(SavedRun.self, from: d) else {
            // Keep a copy of a file we cannot read, so the next save cannot destroy it.
            try? FileManager.default.copyItem(at: tasksFile, to: tasksFile.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            return
        }
        let r = TaskRun(plan: s.plan, repo: s.repo, base: s.base, agent: s.agent, max: s.max)
        r.label = s.label; r.limits = s.limits; r.race = s.race; r.bench = s.bench; r.tests = s.tests
        let real = { (p: String) in URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        r.items = s.items.map { i in
            let it = TaskRun.Item(n: i.n, text: i.text, line: i.line, branch: i.firstBranch)
            it.branch = i.branch; it.state = TaskRun.State(rawValue: i.state) ?? .discarded; it.note = i.note; it.path = i.path
            it.cost = i.cost; it.budget = i.budget.map { $0 == 0 ? .infinity : $0 }; it.stopped = i.stopped; it.tries = i.tries
            it.failure = i.failure; it.agent = i.agent; it.attempt = i.attempt; it.after = i.after
            it.began = i.began; it.finished = i.finished; it.seconds = i.seconds; it.costBefore = i.costBefore; it.passed = i.passed; it.changed = i.changed; it.landed = i.landed; it.notes = i.notes ?? []
            if !i.path.isEmpty {
                let root = real(i.path)
                it.ws = workspaces.first { $0.panes.contains { real($0.cwd) == root || real($0.cwd).hasPrefix(root + "/") } }
            }
            return it
        }
        taskRun = r
        var recheck: [TaskRun.Item] = []
        for it in r.items {
            let there = FileManager.default.fileExists(atPath: it.path)
            let live = it.ws?.panes.contains { $0.agent != nil } ?? false  // it ran on in jmuxd
            switch it.state {
            case .running, .blocked, .checking, .done:
                if !there { it.state = .discarded; it.note = "Its worktree is gone" }
                else if it.state == .checking { it.state = .running; recheck.append(it) }
                else if it.state == .running || it.state == .blocked, !it.stopped, !live, !it.note.hasPrefix("Check failed") {
                    it.state = .blocked; it.waits = true; it.note = "Interrupted when jmux quit · jmux tasks resume"
                }
            case .queued: if !live { r.paused = true }
            case .merged, .discarded: break
            }
        }
        if r.items.contains(where: \.waits) { r.paused = true }
        if !r.items.contains(where: { $0.state == .queued || $0.waits }) { r.paused = false }
        // Checks cost nothing, so one that was cut off just runs again.
        if let c = r.limits.check { recheck.forEach { checkTask($0, c) } } else { recheck.forEach(completeTask) }
        refreshTaskNotes()
    }

    /// `jmux tasks resume`: carry on after a relaunch.
    func resumeTasks() -> String {
        guard let r = taskRun else { return "error: no run" }
        guard r.paused else { return "error: nothing is waiting" }
        r.paused = false
        let w = r.items.filter(\.waits)
        for it in w { it.waits = false; tellWhenReady(it, "jmux was restarted while you worked on this. Look at where you were and carry on.") }
        fillTasks()
        return "resumed\t\(w.count) under way, \(r.items.filter { $0.state == .queued }.count) queued"
    }

    /// A restored pane may still be starting its agent again (`claude --resume`): wait until that can hear us.
    private func tellWhenReady(_ it: TaskRun.Item, _ text: String, tries: Int = 20) {
        it.state = .running; it.note = ""
        guard it.ws != nil else {  // its workspace was closed or never saved: open it again
            if let r = taskRun { startTask(it, prompt: "\(it.text). Another agent started on this in this folder: look at git log and git diff \(r.base) first. \(text)", select: false) }
            return
        }
        if let p = it.ws.flatMap(agentPane), p.agent == nil, p.running, tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, it.state == .running else { return }
                self.tellWhenReady(it, text, tries: tries - 1)
            }
            return
        }
        tell(it, text)
    }
}

// MARK: 55, what comes after what; 56, races

extension TaskRun {
    /// "after 1, 2: write the docs" waits until those lines of the checklist are merged. Numbers count every line of it,
    /// ticked ones too, and a ticked one is already done.
    static func order(_ s: String) -> (after: [Int], text: String) {
        guard let r = s.range(of: #"^after [0-9]+(( *, *| +and +| +)[0-9]+)*:"#, options: [.regularExpression, .caseInsensitive]) else { return ([], s) }
        let text = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let nums = s[r].split { !$0.isNumber }.compactMap { Int($0) }
        return text.isEmpty ? ([], s) : (nums, text)
    }

    /// Numbers of the checklist's lines (all of them) turned into this run's tasks. An error when one isn't there or they go in a circle.
    static func resolve(_ text: String, _ wants: [[Int]]) -> Result<[[Int]], SimError> {
        var open: [Int: Int] = [:], all = 0, n = 0
        for l in text.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.range(of: #"^[-*] \[[ xX]\] +\S"#, options: .regularExpression) != nil else { continue }
            all += 1
            if t.hasPrefix("- [ ]") || t.hasPrefix("* [ ]") { n += 1; open[all] = n }
        }
        var out: [[Int]] = []
        for (i, w) in wants.enumerated() {
            for k in w where k < 1 || k > all || open[k] == i + 1 {
                return .failure(SimError("task \(i + 1) can't come after \(k): " + (open[k] == i + 1 ? "that's itself" : "the checklist has \(all) lines")))
            }
            out.append(w.compactMap { open[$0] })
        }
        var ready: Set<Int> = []
        while let next = out.indices.first(where: { !ready.contains($0 + 1) && out[$0].allSatisfy(ready.contains) }) { ready.insert(next + 1) }
        let stuck = out.indices.map { $0 + 1 }.filter { !ready.contains($0) }
        return stuck.isEmpty ? .success(out) : .failure(SimError("tasks \(stuck.map(String.init).joined(separator: ", ")) wait for each other"))
    }

    /// What a queued task is still waiting for.
    func waiting(_ it: Item) -> [Item] { it.after.compactMap(item).filter { $0.state != .merged } }
}

extension AppState {
    /// `jmux tasks race "fix the login" --agents "claude, codex"`: the same task for each agent, side by side. Merging one
    /// drops the rest. With `--merge`, the first to pass the check wins.
    func raceTasks(_ text: String, cwd: String, agents: [String], options: String) -> String {
        if let r = taskRun, r.going { return "error: a run from \(r.group) is still going (jmux tasks stop)" }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "error: tasks race \"<task>\" --agents \"claude, codex\"" }
        guard agents.count > 1 else { return "error: a race needs two agents or more: --agents \"claude, codex\"" }
        guard agents.count <= 8 else { return "error: that's \(agents.count) agents; 8 is the most" }
        let at = { (a: [String]) in (Self.run("/usr/bin/git", ["-C", cwd] + a) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let repo = at(["rev-parse", "--show-toplevel"])
        guard !repo.isEmpty else { return "error: \(cwd) isn't in a git repo" }
        let r = TaskRun(plan: "", repo: repo, base: at(["rev-parse", "--abbrev-ref", "HEAD"]), agent: agents[0], max: agents.count)
        switch TaskLimits.parse(options, repo: repo) {
        case .failure(let e): return "error: " + e.message
        case .success(let l): r.limits = l
        }
        r.race = true
        r.label = "Race: " + (t.count > 34 ? String(t.prefix(33)) + "…" : t)
        let stamp = TaskRun.stamp()
        r.items = agents.enumerated().map { i, a in
            let it = TaskRun.Item(n: i + 1, text: t, line: -1, branch: "race/\(stamp)-\(i + 1)-\(TaskRun.slug(a))")
            it.agent = a
            return it
        }
        taskRun = r
        fillTasks()
        emit("tasks-started", detail: "race \(agents.count) \(t)")
        return tasksStatus
    }

    /// One of a race has landed: the others' work goes.
    func endRace(winner: TaskRun.Item) {
        guard let r = taskRun, r.race else { return }
        for it in r.items where it !== winner && it.state != .discarded && it.state != .merged { _ = discardTask(it.n) }
    }

    /// `--merge`: a task whose check passed goes straight in. When it conflicts, its agent sorts that out, twice at most.
    func autoMerge(_ it: TaskRun.Item, tries: Int = 3) {
        guard let r = taskRun, r.limits.merge, r.limits.check != nil, it.state == .done else { return }
        let said = mergeTask(it.n)
        if said.hasPrefix("merged") { return }
        if said.hasPrefix("conflict") {
            it.conflicts += 1
            guard it.conflicts <= 2, r.over(it) == nil else { return }
            let files = said.split(separator: "\t").dropFirst().joined()
            tell(it, "This is done, but it conflicts with \(r.base)\(files.isEmpty ? "" : " in \(files)"). Merge \(r.base) into this branch, keep both sides' intent, commit, and stop.")
        } else if said.contains(".lock"), tries > 0 {  // another git has the repo for a moment
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.autoMerge(it, tries: tries - 1) }
        } else {
            it.note = "Not merged: " + said.replacingOccurrences(of: "error: ", with: "")
            if let p = it.ws.flatMap(agentPane) { notify(pane: p, title: "Not merged", body: said.replacingOccurrences(of: "error: ", with: "")) }
            refreshTaskNotes()
        }
    }
}
