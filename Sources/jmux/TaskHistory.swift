import Foundation

/// 57 to 59: what became of every task, kept after its run is over. Scores per agent come from it, `jmux bench` fills it
/// by giving tasks that already landed to other agents, and `jmux tasks report` writes a run up.
struct TaskRecord: Codable {
    var when: Date, repo: String, kind: String  // task, race or bench
    var text: String, agent: String
    var result: String      // merged, passed, failed, discarded or handed over
    var checked: Bool       // there was a check
    var first: Bool         // it passed without going back
    var cost: Double, seconds: Double
}

final class TaskHistory {
    private let file: URL
    private(set) var records: [TaskRecord]
    init(file: URL) {
        self.file = file
        records = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([TaskRecord].self, from: $0) } ?? []
    }

    func add(_ r: TaskRecord) {
        records.append(r)
        if records.count > 5000 { records.removeFirst(records.count - 5000) }
        guard let d = try? JSONEncoder().encode(records) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// One line per agent, best first: agent, tasks, landed, passed first time (of those checked), dollars and seconds a task.
    /// In a bench "landed" is passing the check; nothing merges there.
    func scores(kind: String?, repo: String?, days: Int?) -> String {
        let from = days.map { Date().addingTimeInterval(-Double($0) * 86400) } ?? .distantPast
        let rows = records.filter { $0.when >= from && (kind == nil ? $0.kind != "bench" : $0.kind == kind) && (repo == nil || $0.repo == repo) }
        return Dictionary(grouping: rows, by: \.agent).map { agent, rs -> (Double, Double, String) in
            let n = Double(rs.count), good = Double(rs.filter { ["merged", "passed"].contains($0.result) }.count)
            let checked = rs.filter(\.checked), paid = rs.filter { $0.cost > 0 }
            // Agents that report no cost show none, rather than free.
            let cost = paid.isEmpty ? "" : String(format: "%.2f", paid.reduce(0) { $0 + $1.cost } / Double(paid.count))
            let line = [agent, "\(rs.count)", "\(Int(good))", checked.isEmpty ? "" : "\(checked.filter(\.first).count)/\(checked.count)",
                        cost, "\(Int(rs.reduce(0) { $0 + $1.seconds } / n))"].joined(separator: "\t")
            return (good / n, paid.reduce(0) { $0 + $1.cost } / n, line)
        }.sorted { ($1.0, $0.1, $0.2) < ($0.0, $1.1, $1.2) }.map(\.2).joined(separator: "\n")
    }

    static func time(_ s: Double) -> String { s < 60 ? "\(Int(s))s" : s < 3600 ? "\(Int(s / 60))m" : "\(Int(s / 3600))h \(Int(s.truncatingRemainder(dividingBy: 3600) / 60))m" }
}

extension TaskRun {
    /// "claude --model opus" rather than the whole path to it.
    func agentName(_ it: Item) -> String {
        let a = it.agent ?? agent, first = a.prefix { $0 != " " }
        return (String(first) as NSString).lastPathComponent + a.dropFirst(first.count)
    }
    var kind: String { bench ? "bench" : race ? "race" : "task" }
}

extension AppState {
    /// An agent's turn at a task is over, one way or another.
    func record(_ it: TaskRun.Item, _ result: String) {
        guard let r = taskRun, let began = it.began else { return }
        let end = it.finished ?? Date()
        it.seconds += max(0, end.timeIntervalSince(began))
        taskHistory.add(TaskRecord(when: Date(), repo: r.repo, kind: r.kind, text: it.text, agent: r.agentName(it), result: result,
                                   checked: r.limits.check != nil, first: it.passed && it.tries == 0, cost: max(0, it.cost - it.costBefore),
                                   seconds: max(0, end.timeIntervalSince(began))))
        it.began = nil
    }

    // MARK: 57, bench

    /// `jmux bench`: tasks that jmux merged before, done again from where the repo was then, by each agent. The check decides,
    /// with the tests that landed with the task put back first (`--tests`), so an agent can't pass on last week's.
    func benchTasks(cwd: String, agents: [String], last: Int, tests: [String], max: Int, options: String) -> String {
        if let r = taskRun, r.going { return "error: a run from \(r.group) is still going (jmux tasks stop)" }
        guard !agents.isEmpty else { return "error: bench --agents \"claude, claude --model haiku\"" }
        let at = { (a: [String]) in (Self.run("/usr/bin/git", ["-C", cwd] + a) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let repo = at(["rev-parse", "--show-toplevel"])
        guard !repo.isEmpty else { return "error: \(cwd) isn't in a git repo" }
        for t in tests where t.hasPrefix("/") || t.split(separator: "/").contains("..") || t.hasPrefix("-") { return "error: --tests takes folders or files in the repo, not \(t)" }
        let done = at(["log", "--merges", "--first-parent", "--grep=^Merge task: ", "--format=%H%x09%s", "-n", String(min(Swift.max(1, last), 50))])
            .split(separator: "\n").compactMap { l -> (String, String)? in
                let p = l.split(separator: "\t", maxSplits: 1)
                return p.count == 2 ? (String(p[0]), String(p[1].dropFirst("Merge task: ".count))) : nil
            }
        guard !done.isEmpty else { return "error: no merged tasks in this repo yet: jmux bench replays what jmux tasks merged" }
        guard done.count * agents.count <= 100 else { return "error: that's \(done.count * agents.count) runs; 100 is the most" }
        let r = TaskRun(plan: "", repo: repo, base: at(["rev-parse", "--abbrev-ref", "HEAD"]), agent: agents[0], max: Swift.max(1, max))
        switch TaskLimits.parse(options, repo: repo) {
        case .failure(let e): return "error: " + e.message
        case .success(let l): r.limits = l
        }
        guard r.limits.check != nil else { return "error: a bench needs a check to judge by: --check \"npm test\", or jmux tasks check" }
        r.limits.merge = false; r.limits.then = nil
        if !options.contains("retries=") { r.limits.retries = 0 }  // first try, unless you ask otherwise
        r.bench = true; r.tests = tests
        r.label = "Bench"
        let stamp = TaskRun.stamp()
        for (landed, text) in done {
            for a in agents {
                let n = r.items.count + 1
                let it = TaskRun.Item(n: n, text: text, line: -1, branch: "bench/\(stamp)-\(n)-\(TaskRun.slug(text))")
                it.agent = a; it.landed = landed
                r.items.append(it)
            }
        }
        taskRun = r
        fillTasks()
        emit("tasks-started", detail: "bench \(done.count) tasks, \(agents.count) agents")
        return "started\t\(done.count) task\(done.count == 1 ? "" : "s"), \(agents.count) agent\(agents.count == 1 ? "" : "s")"
    }

    /// The tests as they landed with the task, put into the worktree just before the check.
    func bringTests(_ it: TaskRun.Item) {
        guard let r = taskRun, r.bench, let landed = it.landed else { return }
        for t in r.tests { _ = Self.runWithError("/usr/bin/git", ["-C", it.path, "checkout", "-q", landed, "--", t]) }
    }

    /// Judged: write it down, throw the work away, start the next.
    func benchDone(_ it: TaskRun.Item, passed: Bool) {
        guard let r = taskRun, r.bench else { return }
        it.passed = passed
        it.finished = Date()
        let cost = it.cost >= 0.005 ? " · \(TaskLimits.money(it.cost))" : "", took = TaskHistory.time(it.finished!.timeIntervalSince(it.began ?? Date()))
        record(it, passed ? "passed" : "failed")
        _ = discardTask(it.n)
        it.note = "\(passed ? "Passed" : "Failed") · \(r.agentName(it))\(cost) · \(took)"
        if !r.going { emit("bench-done", detail: "\(r.items.filter(\.passed).count) of \(r.items.count) passed") }
        saveTasks()
    }

    // MARK: 59, report

    /// The run in Markdown, to paste into a pull request.
    var taskReport: String {
        guard let r = taskRun else { return "error: no run" }
        let cell = { (s: String) in s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        let merged = r.items.filter { $0.state == .merged }.count
        var facts = ["\(merged) of \(r.items.count) merged into `\(r.base)`"]
        if r.cost >= 0.005 { facts.append("\(TaskLimits.money(r.cost)) at API prices") }
        if let c = r.limits.check { facts.append("checked with `\(c)`") }
        var out = ["## \(r.group)", "", facts.joined(separator: ", ") + ".", "", "| Task | Agent | Result | Changes | Cost | Time |", "|---|---|---|---|---|---|"]
        for it in r.items {
            var result = it.state.rawValue
            if it.state == .merged, r.limits.check != nil { result += it.tries == 0 ? ", passed first time" : ", passed after \(it.tries) fix\(it.tries == 1 ? "" : "es")" }
            if r.bench, !it.note.isEmpty { result = it.passed ? "passed" : "failed" }
            let secs = it.seconds + (it.began.map { (it.finished ?? Date()).timeIntervalSince($0) } ?? 0)
            out.append("| \(cell(it.text)) | \(cell(r.agentName(it))) | \(result) | \(it.changed.isEmpty ? taskDiff(it) : it.changed) | \(it.cost >= 0.005 ? TaskLimits.money(it.cost) : "") | \(secs >= 1 ? TaskHistory.time(secs) : "") |")
        }
        let left = r.items.filter { ![.merged, .discarded].contains($0.state) && !$0.note.isEmpty }
        if !left.isEmpty { out += ["", "Still open:", ""] + left.map { "- \($0.text): \($0.note)" } }
        let said = r.items.filter { !$0.notes.isEmpty }
        if !said.isEmpty { out += ["", "Notes:", ""] + said.flatMap { it in it.notes.map { "- \(it.text): \($0)" } } }
        return out.joined(separator: "\n")
    }
}
