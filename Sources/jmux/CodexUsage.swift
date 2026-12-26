import Foundation

/// The Codex half of the plan meter.
///
/// Codex has no status line to listen to, but it writes its plan's limits into each session's file
/// (~/.codex/sessions/2026/03/21/rollout-….jsonl) after every reply. The newest one says how much is used.
enum CodexUsage {
    struct Limit: Equatable, Identifiable {
        var id: String          // "5h", "7d": how long the window is
        var window: PlanMeter.Window
    }

    static var sessions: String { (Hooks.codexPath as NSString).deletingLastPathComponent + "/sessions" }

    /// The limits as last written, or none once every window has started again: an old number says nothing about now.
    static func read(_ root: String = sessions, now: Date = Date()) -> [Limit] {
        for f in newest(root) {
            guard let l = last(in: f) else { continue }
            return l.contains { $0.window.resets.map { $0 > now } ?? false } ? l : []
        }
        return []
    }

    /// The session files written to last, from the newest eight day folders (the longest window is a week).
    static func newest(_ root: String) -> [String] {
        let fm = FileManager.default
        let inside = { (d: String) in ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") }.sorted(by: >).map { d + "/" + $0 } }
        var days: [String] = []
        search: for y in inside(root) {
            for m in inside(y) {
                for d in inside(m) {
                    days.append(d)
                    if days.count == 8 { break search }
                }
            }
        }
        let files = days.flatMap(inside).filter { $0.hasSuffix(".jsonl") }.map { f in
            (f, (try? fm.attributesOfItem(atPath: f))?[.modificationDate] as? Date ?? .distantPast)
        }
        return files.sorted { $0.1 > $1.1 }.prefix(5).map(\.0)
    }

    /// The last limits in one session file. Sessions grow to many megabytes, so only the end is read.
    static func last(in file: String) -> [Limit]? {
        guard let h = FileHandle(forReadingAtPath: file) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 512_000 ? size - 512_000 : 0)
        guard let d = try? h.readToEnd() else { return nil }
        for line in d.split(separator: UInt8(ascii: "\n")).reversed() where line.range(of: Data("\"rate_limits\"".utf8)) != nil {
            guard let j = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let r = (j["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { continue }
            // Some models have a limit of their own, reported the same way: the plan's is the one called codex.
            if let id = r["limit_id"] as? String, id != "codex" { continue }
            let l = ["primary", "secondary"].compactMap { limit(r[$0]) }
            if !l.isEmpty { return l }
        }
        return nil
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
