import Foundation

/// The Codex half of the plan meter.
///
/// Codex has no status line to listen to, but it writes its plan's limits into each session's file
/// (~/.codex/sessions/2026/03/21/rollout-….jsonl) after every reply. The newest of those says how much is used.
enum CodexUsage {
    struct Limit: Equatable, Identifiable {
        var id: String          // "5h", "7d": how long the window is
        var window: PlanMeter.Window
    }

    /// What Codex said, and when: a file can change for other reasons, so its own date doesn't tell.
    struct Report { var limits: [Limit]; var at: Date }

    static var sessions: String { (Hooks.codexPath as NSString).deletingLastPathComponent + "/sessions" }

    /// How far each session file has been read, and the last report found in it: a look reads only what's new.
    private static var seen: [String: (end: UInt64, report: Report?)] = [:]
    private static let lock = NSLock()

    /// The limits as last reported, or none once every window has started again: an old number says nothing about now.
    static func read(_ root: String = sessions, now: Date = Date()) -> [Limit] {
        lock.lock(); defer { lock.unlock() }
        let files = recent(root, now: now)
        let paths = Set(files.map(\.path))
        seen = seen.filter { paths.contains($0.key) }
        var best: Report?
        for f in files {
            // Newest first, and nothing in a file is newer than the file: the rest can't beat this.
            if let b = best, b.at >= f.changed { break }
            if let r = last(in: f.path, changed: f.changed), r.at > best?.at ?? .distantPast { best = r }
        }
        guard let l = best?.limits, l.contains(where: { $0.window.resets.map { $0 > now } ?? false }) else { return [] }
        return l
    }

    /// The session files written to in the last eight days (the longest window is a week), the latest first.
    /// All day folders count: a resumed session goes on in the file of the day it began.
    static func recent(_ root: String, now: Date) -> [(path: String, changed: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let since = now.addingTimeInterval(-8 * 86400)
        var files: [(path: String, changed: Date)] = []
        for case let u as URL in all where u.pathExtension == "jsonl" {
            if let d = (try? u.resourceValues(forKeys: Set(keys)))?.contentModificationDate, d > since { files.append((u.path, d)) }
        }
        return files.sorted { $0.changed > $1.changed }
    }

    /// The last report in one session file, looking back from its end as far as the last look got.
    private static func last(in file: String, changed: Date) -> Report? {
        guard let h = FileHandle(forReadingAtPath: file) else { return seen[file]?.report }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        var before = seen[file] ?? (0, nil)
        if size < before.end { before = (0, nil) } // written anew
        let nl = UInt8(ascii: "\n"), mark = Data("\"rate_limits\"".utf8)
        var top = size, end: UInt64?, rest = Data() // rest: the end of a line that began before `top`
        while top > before.end {
            let from = top - min(top - before.end, 512_000)
            try? h.seek(toOffset: from)
            guard var d = try? h.read(upToCount: Int(top - from)), d.count == Int(top - from) else { break }
            d.append(rest)
            top = from
            // Only whole lines are done with; one still being written is read again next time.
            if end == nil, let n = d.lastIndex(of: nl) { end = from + UInt64(d.distance(from: d.startIndex, to: n)) + 1 }
            var lines = d[...]
            if from > before.end {
                guard let n = d.firstIndex(of: nl) else { rest = d; continue }
                rest = Data(d[...n]); lines = d[d.index(after: n)...]
            }
            for line in lines.split(separator: nl).reversed() where line.range(of: mark) != nil {
                guard let r = report(Data(line), changed: changed) else { continue }
                seen[file] = (end ?? before.end, r)
                return r
            }
        }
        seen[file] = (end ?? before.end, before.report)
        return before.report
    }

    private static func report(_ line: Data, changed: Date) -> Report? {
        guard let j = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let r = (j["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { return nil }
        // Some models have a limit of their own, reported the same way: the plan's is the one called codex.
        if let id = r["limit_id"] as? String, id != "codex" { return nil }
        let l = ["primary", "secondary"].compactMap { limit(r[$0]) }
        return l.isEmpty ? nil : Report(limits: l, at: (j["timestamp"] as? String).flatMap(date) ?? changed)
    }

    private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    private static func limit(_ v: Any?) -> Limit? {
        guard let d = v as? [String: Any], let used = d["used_percent"] as? Double, let min = d["window_minutes"] as? Double else { return nil }
        let hours = Int((min / 60).rounded())
        return Limit(id: hours < 24 ? "\(hours)h" : "\(Int((min / 1440).rounded()))d",
                     window: .init(used: used, resets: (d["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) }))
    }
}

extension AppState {
    /// Looks once a minute, off the main thread. Without Codex on this Mac there's no folder, and nothing to read.
    func startCodexMeter() {
        let look = { [weak self] in
            DispatchQueue.global(qos: .utility).async {
                let l = CodexUsage.read()
                DispatchQueue.main.async { if let m = self?.meter, m.codex != l { m.codex = l } }
            }
        }
        look()
        codexTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in look() }
        codexTimer?.tolerance = 10
    }
}
