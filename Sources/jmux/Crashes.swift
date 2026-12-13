import Foundation

/// Simulator app crashes, read from macOS's crash reports (.ips: a JSON header line, then the JSON report).
/// Apps built for the simulator keep their symbols, so the crashed frame already names the function and line.
enum Crashes {
    struct Crash { let app: String; let when: Date; let summary: String; let file: String }

    static var dir: String {
        ProcessInfo.processInfo.environment["JMUX_CRASH_DIR"] ?? (NSHomeDirectory() + "/Library/Logs/DiagnosticReports")
    }

    /// Crashes of apps in a simulator (one device, if given) whose report was written since `since`, newest first.
    static func recent(since: Date, udid: String? = nil) -> [Crash] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".ips") }.compactMap { name -> Crash? in
            let path = dir + "/" + name
            guard let mod = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date, mod >= since,
                  let c = parse(path, when: mod), let proc = c.proc, proc.contains("/CoreSimulator/Devices/"),
                  udid.map({ proc.contains("/Devices/\($0)/") }) ?? true else { return nil }
            return c.crash
        }.sorted { $0.when > $1.when }
    }

    static func parse(_ path: String, when: Date) -> (crash: Crash, proc: String?)? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), let nl = text.firstIndex(of: "\n"),
              let head = try? JSONSerialization.jsonObject(with: Data(text[..<nl].utf8)) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: Data(text[text.index(after: nl)...].utf8)) as? [String: Any]
        else { return nil }
        let app = (head["app_name"] as? String) ?? (head["name"] as? String) ?? (body["procName"] as? String) ?? "the app"
        let proc = body["procPath"] as? String
        var why = ""
        if let ex = body["exception"] as? [String: Any] {
            why = (ex["type"] as? String) ?? ""
            if let sig = ex["signal"] as? String, !sig.isEmpty { why += " (\(sig))" }
        }
        // The first frame of the crashed thread that's in the app itself, else the first with a name.
        var at = ""
        let images = (body["usedImages"] as? [[String: Any]]) ?? []
        if let threads = body["threads"] as? [[String: Any]] {
            let t = (body["faultingThread"] as? Int).flatMap { $0 < threads.count ? threads[$0] : nil }
                ?? threads.first { ($0["triggered"] as? Bool) == true } ?? threads.first
            let frames = (t?["frames"] as? [[String: Any]]) ?? []
            let mine = frames.first { f in
                guard let i = f["imageIndex"] as? Int, i < images.count, let p = images[i]["path"] as? String else { return false }
                return proc.map { p == $0 } ?? p.contains(".app/")
            } ?? frames.first { $0["symbol"] != nil }
            if let f = mine, let sym = f["symbol"] as? String {
                at = " in \(sym)"
                if let file = f["sourceFile"] as? String { at += " at \(file)" + ((f["sourceLine"] as? Int).map { ":\($0)" } ?? "") }
            }
        }
        // Swift's own message, when it stopped the app on purpose (a force unwrap of nil, an index out of range).
        var note = ""
        if let asi = body["asi"] as? [String: [String]], let m = asi.values.flatMap({ $0 }).first {
            note = " · " + m.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        }
        let summary = "\(app) crashed\(why.isEmpty ? "" : ": " + why)\(at)\(note)"
        return (Crash(app: app, when: when, summary: summary, file: path), proc)
    }
}
