import Foundation

/// 66 to 69: what a team shares through the repo, and what it tells each other.
extension AppState {
    // MARK: 66, the repo's own settings

    /// The numbers under "tasks" in the repo's jmux.json: {"tasks": {"budget": 2, "total": 10, "retries": 1, "check": "npm test"}}.
    /// Your own config wins over them. Commands in there (the check, a worktree's setup) are only a suggestion until
    /// `jmux trust` copies them into git's config, which a clone never brings along.
    static func repoTaskSettings(_ repo: String) -> [String: String] {
        guard let d = FileManager.default.contents(atPath: (repo as NSString).appendingPathComponent("jmux.json")),
              let t = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["tasks"] as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for k in ["budget", "total", "retries"] {
            if let n = t[k] as? NSNumber { out[k] = n.stringValue } else if let s = t[k] as? String { out[k] = s }
        }
        return out
    }

    // MARK: 68, notes on a task

    /// What someone said about a task stays with it, into the report. A comment on its pane is one too.
    func noteTask(_ n: Int, _ text: String, from: String = "") -> String {
        guard let r = taskRun, let it = r.item(n) else { return "error: no task \(n)" }
        let t = Shares.plain(text, 2000)
        guard !t.isEmpty else { return it.notes.isEmpty ? "no notes on task \(n)" : it.notes.joined(separator: "\n") }
        it.notes.append(from.isEmpty ? t : "\(from): \(t)")
        saveTasks()
        objectWillChange.send()
        return "ok"
    }

    // MARK: 69, the standup

    /// Midnight at the start of the last working day: on a Monday that's Friday's.
    static func lastWorkday(_ now: Date = Date()) -> Date {
        let c = Calendar.current
        var d = c.startOfDay(for: now)
        repeat { d = c.date(byAdding: .day, value: -1, to: d)! } while c.isDateInWeekend(d)
        return d
    }

    /// What you and your agents got done, what's under way and what waits for someone, in Markdown.
    func standup(days: Int?, then: @escaping (String) -> Void) {
        let from = days.map { Calendar.current.date(byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: Date()))! } ?? Self.lastWorkday()
        let landed = taskHistory.records.filter { $0.when >= from && $0.result == "merged" && $0.kind != "bench" }
        // The repo's main checkout where there is one, so its worktrees count once.
        let open = workspaces.compactMap { ws in ws.repo.map { ($0 as NSString).lastPathComponent == ".git" ? ($0 as NSString).deletingLastPathComponent : ws.repoTop ?? $0 } }
        let repos = Set(open + landed.map { URL(fileURLWithPath: $0.repo).resolvingSymlinksInPath().path }).sorted()
        let name = { (p: String) in (p as NSString).lastPathComponent }

        var waiting: [String] = [], going: [String] = []
        for ws in workspaces {
            let place = ws.repoTop.map { top in ws.worktree ? (ws.group ?? name(top)) : name(top) }
            let title = "**\(ws.displayName)**" + (place.map { $0 == ws.displayName ? "" : " (\($0))" } ?? "")
            for p in ws.panes {
                let said = (p.status ?? (p.agent == .blocked ? ws.lastNote?.body : nil) ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if p.agent == .blocked { waiting.append("- \(title): \(said.isEmpty ? "needs an answer" : said)") }
                if p.agent == .working { going.append("- \(title)\(said.isEmpty ? "" : ": \(said)")") }
            }
            if !ws.panes.contains(where: { $0.agent == .blocked || $0.agent == .working }), ws.worktree, ws.dirty { going.append("- \(title): changes not committed yet") }
        }
        let clash = overlaps.map { "- `\($0.file)` is changed in \($0.names.joined(separator: " and "))" }
        let today = Costs.day(from)
        let spent = costs.sessions.values.flatMap(\.days).filter { $0.key >= today }.reduce(0) { $0 + $1.value }
        let date = DateFormatter(); date.locale = Locale(identifier: "en_US_POSIX"); date.dateFormat = "EEEE d MMMM"

        DispatchQueue.global(qos: .userInitiated).async {
            var done: [String] = []
            for r in repos where FileManager.default.fileExists(atPath: r) {
                let mail = (Self.run("/usr/bin/git", ["-C", r, "config", "user.email"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                var a = ["-C", r, "log", "--branches", "--no-merges", "--since=\(Int(from.timeIntervalSince1970))", "--format=%s", "-n", "500"]
                if !mail.isEmpty { a += ["--fixed-strings", "--author=<\(mail)>"] }
                var seen = Set<String>()
                let said = (Self.run("/usr/bin/git", a) ?? "").split(separator: "\n").map(String.init).filter { seen.insert($0).inserted }
                let tasks = landed.filter { URL(fileURLWithPath: $0.repo).resolvingSymlinksInPath().path == r }
                guard !said.isEmpty || !tasks.isEmpty else { continue }
                var facts: [String] = []
                if !said.isEmpty { facts.append("\(said.count) commit\(said.count == 1 ? "" : "s")") }
                if !tasks.isEmpty { facts.append("\(tasks.count) task\(tasks.count == 1 ? "" : "s") merged") }
                done.append("- **\(name(r))**: \(facts.joined(separator: ", "))")
                // Tasks say what was done better than the commits they're made of.
                let lines = tasks.map(\.text) + said
                done += lines.prefix(8).map { "  - \($0)" }
                if lines.count > 8 { done.append("  - and \(lines.count - 8) more") }
            }
            var out = ["# \(date.string(from: Date()))", "", "Since \(date.string(from: from))."]
            for (head, rows) in [("Done", done), ("Under way", going), ("Waiting for an answer", waiting), ("Will collide", clash)] where !rows.isEmpty { out += ["", "## \(head)", ""] + rows }
            if done.isEmpty, going.isEmpty, waiting.isEmpty { out += ["", "Nothing yet."] }
            if spent >= 0.005 { out += ["", "Agents used \(TaskLimits.money(spent)) at API prices."] }
            DispatchQueue.main.async { then(out.joined(separator: "\n")) }
        }
    }
}
