import Foundation

/// Prompts that run on a schedule: `jmux schedule "every weekday 9:00" "update the dependencies"`.
/// They run while jmux is open. Nothing is installed in the background.
final class Schedule {
    struct Plan: Codable {
        var n: Int
        var when: String
        var prompt: String
        var folder: String
        var agent: String?
        var worktree = false
        var next: Date?          // nil: ran once, or missed
        var note = ""            // what happened last time
        /// The last run's workspace, for as long as this jmux is running.
        var workspace: UUID?
        enum CodingKeys: String, CodingKey { case n, when, prompt, folder, agent, worktree, next, note }
    }

    private let file: URL
    var plans: [Plan] { didSet { save() } }
    var timer: Timer?

    init(file: URL) {
        self.file = file
        plans = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Plan].self, from: $0) } ?? []
    }

    private func save() {
        FileManager.default.createFile(atPath: file.path, contents: (try? JSONEncoder().encode(plans)) ?? Data(), attributes: [.posixPermissions: 0o600])
    }

    // MARK: when

    enum When: Equatable {
        case after(Double)                    // in 2h
        case every(Double)                    // every 2h
        case at(Int, Int, days: Set<Int>, once: Bool, skip: Int)   // Calendar weekdays (1 = Sunday); skip: days to leave out first

        var repeats: Bool {
            switch self { case .after: return false; case .every: return true; case .at(_, _, _, let once, _): return !once }
        }
    }

    /// "in 2h", "18:30", "9am", "tomorrow 9:00", "every 2h", "every day 9:00", "every weekday 9:00", "every mon,thu 9:00".
    static func parse(_ text: String) -> When? {
        var w = text.lowercased().replacingOccurrences(of: ", ", with: ",").split(separator: " ").map(String.init).filter { $0 != "at" }
        guard let first = w.first else { return nil }
        let all = Set(1...7)
        switch first {
        case "in":
            guard w.count == 2, let s = span(w[1]), s >= 60 else { return nil }
            return .after(s)
        case "every", "daily":
            w.removeFirst()
            if first == "every", w.count == 1, let s = span(w[0]) { return s >= 300 ? .every(s) : nil }
            var days = all
            if first == "every" {
                guard w.count == 2 else { return nil }
                switch w.removeFirst() {
                case "day": break
                case "weekday": days = Set(2...6)
                case "weekend": days = [1, 7]
                case let list:
                    let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
                    let full = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                    days = []
                    for d in list.split(separator: ",").map(String.init) {
                        guard let i = names.firstIndex(of: d) ?? full.firstIndex(of: d) else { return nil }
                        days.insert(i + 1)
                    }
                    if days.isEmpty { return nil }
                }
            }
            guard w.count == 1, let (h, m) = clock(w[0]) else { return nil }
            return .at(h, m, days: days, once: false, skip: 0)
        case "tomorrow":
            guard w.count == 2, let (h, m) = clock(w[1]) else { return nil }
            return .at(h, m, days: all, once: true, skip: 1)
        default:
            guard w.count == 1, let (h, m) = clock(first) else { return nil }
            return .at(h, m, days: all, once: true, skip: 0)
        }
    }

    private static func span(_ s: String) -> Double? {
        guard let unit = s.last, let n = Double(s.dropLast()), n > 0, n < 1000 else { return nil }
        return ["m": 60.0, "h": 3600, "d": 86400][unit].map { $0 * n }
    }

    private static func clock(_ s: String) -> (Int, Int)? {
        var t = s, add: Int?
        for (suffix, plus) in [("am", 0), ("pm", 12)] where t.hasSuffix(suffix) { t = String(t.dropLast(2)); add = plus }
        let p = t.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        // A bare number is only a time with am or pm after it.
        guard p.count == 2 || (p.count == 1 && add != nil), var h = p[0], let m = p.count == 2 ? p[1] : 0, (0..<60).contains(m) else { return nil }
        if let add { guard (1...12).contains(h) else { return nil }; h = h % 12 + add }
        return (0..<24).contains(h) ? (h, m) : nil
    }

    static func next(_ w: When, after d: Date, calendar c: Calendar = .current) -> Date? {
        switch w {
        case .after(let s), .every(let s): return d.addingTimeInterval(s)
        case .at(let h, let m, let days, _, let skip):
            // Tomorrow means from midnight on; the calendar deals with the days a clock change makes longer or shorter.
            var from = skip == 0 ? d : c.date(byAdding: .day, value: skip, to: c.startOfDay(for: d))!.addingTimeInterval(-1)
            for _ in 0..<8 {
                guard let t = c.nextDate(after: from, matching: DateComponents(hour: h, minute: m, second: 0), matchingPolicy: .nextTime) else { return nil }
                if days.contains(c.component(.weekday, from: t)) { return t }
                from = t
            }
            return nil
        }
    }

    static func say(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }
}

extension AppState {
    func startSchedule() {
        guard schedule.timer == nil, schedule.plans.contains(where: { $0.next != nil }) else { return }
        schedule.timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.scheduleTick() }
    }

    func scheduleAdd(_ when: String, _ prompt: String, folder: String, agent: String, worktree: Bool) -> String {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !text.isEmpty else { return "error: what should it do?" }
        guard let w = Schedule.parse(when), let next = Schedule.next(w, after: Date()) else {
            return "error: \"\(when)\" isn't a time jmux knows. Try \"in 2h\", \"18:30\", \"tomorrow 9am\", \"every 2h\", \"every day 9:00\", \"every weekday 9:00\" or \"every mon,thu 9:00\""
        }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &dir), dir.boolValue else { return "error: no such folder: \(folder)" }
        let n = (schedule.plans.map(\.n).max() ?? 0) + 1
        schedule.plans.append(.init(n: n, when: when, prompt: text, folder: folder, agent: agent.isEmpty ? nil : agent, worktree: worktree, next: next))
        startSchedule()
        return "\(n)\t\(Schedule.say(next))"
    }

    /// Number, next run, when, folder, prompt, what happened last time.
    var scheduleList: String {
        schedule.plans.map { p in
            [String(p.n), p.next.map(Schedule.say) ?? "-", p.when, (p.folder as NSString).abbreviatingWithTildeInPath, p.prompt, p.note].joined(separator: "\t")
        }.joined(separator: "\n")
    }

    func scheduleTick(now: Date = Date()) {
        for p in schedule.plans {
            guard let due = p.next, due <= now, let i = schedule.plans.firstIndex(where: { $0.n == p.n }) else { continue }
            // Asleep, or jmux was closed: a prompt meant for 9:00 shouldn't start work at midnight.
            let missed = now.timeIntervalSince(due) > 3600
            let w = Schedule.parse(p.when)
            schedule.plans[i].next = w.flatMap { $0.repeats ? Schedule.next($0, after: now) : nil }
            if missed { schedule.plans[i].note = "missed \(Schedule.say(due)): jmux was closed or the Mac was asleep"; emit("schedule-missed", detail: "\(p.n) \(p.prompt)") }
            else { _ = scheduleRun(p.n, now: now) }
        }
    }

    /// Start a plan's agent, or hand the prompt to the one its last run left open.
    func scheduleRun(_ n: Int, now: Date = Date()) -> String {
        guard let i = schedule.plans.firstIndex(where: { $0.n == n }) else { return "error: no schedule \(n)" }
        let p = schedule.plans[i]
        func done(_ note: String, ok: Bool = true) -> String {
            schedule.plans[i].note = note
            emit(ok ? "schedule-run" : "schedule-skipped", detail: "\(n) \(p.prompt)")
            return ok ? "ok" : "error: \(note)"
        }
        let stamp = Schedule.say(now)
        if let ws = workspaces.first(where: { $0.id == p.workspace }), let pane = ws.agentPanes.first {
            guard pane.agent == .idle else { return done("skipped \(stamp): its last run is still going", ok: false) }
            if !p.worktree { _ = message(p.prompt, to: pane, from: "schedule \(n)"); return done("ran \(stamp)") }
        }
        let cmd = "\(p.agent ?? ConfigFile.value("tasks-agent") ?? "claude") \(TaskRun.shq(p.prompt))"
        let name = String(p.prompt.prefix(40))
        let ws: Workspace
        if p.worktree {
            let f = DateFormatter(); f.dateFormat = "MMdd-HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
            switch newWorktree(branch: "scheduled/\(f.string(from: now))-\(TaskRun.slug(p.prompt))", from: p.folder, command: cmd, select: false) {
            case .success(let w): ws = w
            case .failure(let e): return done("failed \(stamp): \(e.message)", ok: false)
            }
            ws.customName = name
        } else { ws = newWorkspace(cwd: p.folder, name: name, command: cmd, select: false) }
        schedule.plans[i].workspace = ws.id
        return done("ran \(stamp)")
    }
}
