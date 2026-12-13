import Foundation

/// `jmux sim perf`: how long the app takes to show its first screen, and how much memory it uses, with budgets.
/// Simulator apps are processes on this Mac, so memory is the app process's resident size.
enum Perf {
    /// "2s", "1500ms", "2" → seconds; "300MB", "1GB", "300" → megabytes.
    static func seconds(_ s: String) -> Double? {
        let t = s.lowercased()
        if t.hasSuffix("ms") { return Double(t.dropLast(2)).map { $0 / 1000 } }
        return Double(t.hasSuffix("s") ? String(t.dropLast()) : t)
    }
    static func megabytes(_ s: String) -> Double? {
        let t = s.lowercased()
        if t.hasSuffix("gb") { return Double(t.dropLast(2)).map { $0 * 1024 } }
        if t.hasSuffix("mb") { return Double(t.dropLast(2)) }
        return Double(t)
    }
    static func fmt(_ x: Double) -> String { String(format: "%.2f", x).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }

    /// Running apps on a device, from launchctl: (pid, bundle id), apps you installed first.
    static func apps(_ launchctl: String) -> [(pid: Int, bid: String)] {
        launchctl.split(separator: "\n").compactMap { l -> (Int, String)? in
            let f = l.split(separator: "\t")
            guard f.count >= 3, let pid = Int(f[0]), let r = f[2].range(of: "UIKitApplication:") else { return nil }
            return (pid, String(f[2][r.upperBound...].prefix { $0 != "[" }))
        }.sorted { !$0.1.hasPrefix("com.apple.") && $1.1.hasPrefix("com.apple.") }
    }

    /// The resident memory of a process on this Mac, in megabytes.
    static func rss(_ pid: Int) -> Double? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["JMUX_PS"] ?? "/bin/ps")
        p.arguments = ["-o", "rss=", "-p", String(pid)]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        return Double(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 / 1024 }
    }
}

extension AppDelegate {
    /// perf <launch|memory|""> <udid> <budget> <runs> <app>; replies one line per measure, "error: …" if one is over budget.
    func simPerf(_ what: String, udid u: String, budget: String, runs: Int, app: String, reply: @escaping (String) -> Void) {
        let st = state
        Sim.simctlAsync(["spawn", u, "launchctl", "list"]) { _, out, _ in
            let running = Perf.apps(out)
            guard let bid = app.isEmpty ? running.first(where: { !$0.bid.hasPrefix("com.apple.") })?.bid : app else {
                return reply("error: no app of yours is running on this simulator (jmux sim run, or --app <bundle id>)")
            }
            func memory(_ then: @escaping (String) -> Void) {
                Sim.simctlAsync(["spawn", u, "launchctl", "list"]) { _, out, _ in
                    guard let pid = Perf.apps(out).first(where: { $0.bid == bid })?.pid, let mb = Perf.rss(pid) else {
                        return then("error: \(bid) isn't running, so there's no memory to measure")
                    }
                    let m = "memory \(Int(mb.rounded())) MB"
                    guard !budget.isEmpty, what == "memory" else { return then("\(m) (\(bid))") }
                    guard let b = Perf.megabytes(budget) else { return then("error: \(budget) isn't a memory budget (like 300MB or 1GB)") }
                    then(mb <= b ? "\(m), under the \(Perf.fmt(b)) MB budget (\(bid))" : "error: \(m), over the \(Perf.fmt(b)) MB budget (\(bid))")
                }
            }
            func launch(_ then: @escaping (String) -> Void) {
                if !budget.isEmpty, what == "launch", Perf.seconds(budget) == nil { return then("error: \(budget) isn't a time budget (like 2s or 800ms)") }
                let limit = Double(ProcessInfo.processInfo.environment["JMUX_PERF_TIMEOUT"] ?? "") ?? 30
                var times: [Double] = []
                func once() {
                    let t0 = Date()
                    Sim.simctlAsync(["launch", "--terminate-running-process", u, bid]) { code, _, err in
                        guard code == 0 else { return then("error: couldn't launch \(bid): \(err.trimmingCharacters(in: .whitespacesAndNewlines))") }
                        // The first screen: the first time the accessibility tree has something on it.
                        func poll() {
                            st.simUI(u) { r in
                                if case .success(let ui) = r, ui.els.contains(where: { $0.shown && $0.depth > 0 }) {
                                    times.append(Date().timeIntervalSince(t0))
                                    return times.count < runs ? once() : done()
                                }
                                guard Date().timeIntervalSince(t0) < limit else { return then("error: \(bid) didn't show anything within \(Perf.fmt(limit))s of launching") }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll() }
                            }
                        }
                        DispatchQueue.main.async { poll() }
                    }
                }
                func done() {
                    let med = times.sorted()[times.count / 2]
                    var m = "launch \(Perf.fmt(med))s"
                    if times.count > 1 { m += " (median of \(times.count): " + times.map { Perf.fmt($0) + "s" }.joined(separator: ", ") + ")" }
                    guard !budget.isEmpty, what == "launch", let b = Perf.seconds(budget) else { return then("\(m) (\(bid))") }
                    then(med <= b ? "\(m), under the \(Perf.fmt(b))s budget (\(bid))" : "error: \(m), over the \(Perf.fmt(b))s budget (\(bid))")
                }
                once()
            }
            DispatchQueue.main.async {
                switch what {
                case "memory": memory(reply)
                case "launch": launch(reply)
                default: launch { l in l.hasPrefix("error") ? reply(l) : memory { m in reply(l + "\n" + m) } }
                }
            }
        }
    }
}
