import Foundation

/// What each Claude Code session cost, kept per day (46.0). Claude's status line reports a running total at API prices;
/// this remembers it after the session ends. On a Claude plan it's what the work would have cost, not a bill.
final class Costs {
    struct Session: Codable {
        var name: String        // the workspace, or the folder outside jmux
        var project: String
        var branch: String?
        var model: String
        /// Claude's counter as last seen, and how long that process had run: together they tell a restart from a late report.
        var counter = 0.0
        var ran = 0.0
        var days: [String: Double] = [:]
        var last = Date()
        var total: Double { days.values.reduce(0, +) }
    }

    private let file: URL
    private(set) var sessions: [String: Session]
    private var saving = false

    init(file: URL) {
        self.file = file
        sessions = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Session].self, from: $0) } ?? [:]
    }

    static func day(_ d: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Returns what this report added.
    @discardableResult
    func report(_ j: [String: Any], workspace ws: Workspace?, project: String? = nil) -> Double {
        guard let id = j["session_id"] as? String, let cost = j["cost"] as? [String: Any],
              let now = cost["total_cost_usd"] as? Double, now.isFinite, now >= 0 else { return 0 }
        let ran = cost["total_duration_ms"] as? Double ?? 0
        let w = j["workspace"] as? [String: Any]
        let folder = w?["project_dir"] as? String ?? j["cwd"] as? String ?? ws?.panes.first?.cwd ?? ""
        var s = sessions[id] ?? Session(name: "", project: "", branch: nil, model: "")
        // The counter starts again when a session is resumed in a new process. Reports can also arrive out of order,
        // a little behind the last one: those add nothing.
        let restarted = now < s.counter && ran < s.ran / 2
        guard restarted || now >= s.counter else { return 0 }
        let spent = restarted ? now : now - s.counter
        guard spent > 0 || sessions[id] != nil else { return 0 }
        s.counter = now; s.ran = ran
        s.name = ws?.displayName ?? (folder as NSString).lastPathComponent
        // A worktree's workspace is grouped under its repo.
        s.project = project ?? (ws?.worktree == true ? ws?.group : nil) ?? (folder as NSString).lastPathComponent
        s.branch = ws?.branch ?? s.branch
        s.model = (j["model"] as? [String: Any])?["display_name"] as? String ?? s.model
        if spent > 0 { s.days[Self.day(), default: 0] += spent; s.last = Date() }
        sessions[id] = s
        saveSoon()
        return spent
    }

    private func saveSoon() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.save() }
    }

    func save() {
        guard saving else { return }
        saving = false
        let old = Date().addingTimeInterval(-365 * 86400)
        sessions = sessions.filter { $0.value.last > old }
        let d = (try? JSONEncoder().encode(sessions)) ?? Data()
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Spend since the start of the day `days - 1` days ago (nil: all of it), grouped, biggest first; days run newest first.
    /// One line each: dollars, name, detail. The total comes first.
    func table(days: Int?, by: String) -> String {
        let from = days.map { Self.day(Calendar.current.date(byAdding: .day, value: 1 - $0, to: Date())!) } ?? ""
        struct Row { var cost = 0.0; var name = ""; var detail = ""; var sessions = 0 }
        var rows: [String: Row] = [:]
        for (id, s) in sessions {
            for (day, spent) in s.days where day >= from {
                let key = by == "day" ? day : by == "project" ? s.project : id
                var r = rows[key] ?? Row()
                if by == "session" {
                    r.name = s.name; r.detail = [s.branch, s.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                } else { r.name = key }
                r.cost += spent
                rows[key] = r
            }
            if by != "session" {
                for key in Set(s.days.keys.filter { $0 >= from }.map { by == "day" ? $0 : s.project }) { rows[key]?.sessions += 1 }
            }
        }
        let total = rows.values.reduce(0) { $0 + $1.cost }
        let sorted = rows.values.sorted { by == "day" ? $0.name > $1.name : ($0.cost, $1.name) > ($1.cost, $0.name) }
        let line = { (c: Double, n: String, d: String) in String(format: "%.2f", c) + "\t\(n)\t\(d)" }
        return ([line(total, "total", "")] + sorted.map {
            line($0.cost, $0.name, by == "session" ? $0.detail : "\($0.sessions) session\($0.sessions == 1 ? "" : "s")")
        }).map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
    }
}
