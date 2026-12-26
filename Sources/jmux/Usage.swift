import Foundation
import SwiftUI

/// 11.0: the plan meter. Claude's half is here, Codex's in CodexUsage.swift.
///
/// Claude Code's status line knows how much of the plan's 5-hour and weekly limits is used. `jmux statusline`
/// passes that to jmux, which shows it at the foot of the sidebar, splits each rise in the 5-hour meter between
/// workspaces by what their agents spent, and near the limit holds new prompts and sends them itself after the reset.
final class PlanMeter: ObservableObject {
    struct Window: Equatable {
        var used: Double
        var resets: Date?
        /// Past its reset time the window starts again from nothing.
        var now: Double { (resets.map { $0 < Date() } ?? false) ? 0 : used }
    }

    @Published var five: Window?
    @Published var seven: Window?
    /// Codex's own limits, read from its session files (CodexUsage.swift).
    @Published var codex: [CodexUsage.Limit] = []
    var updated: Date?
    /// Spend from Claude sessions outside jmux: it takes its share of a rise, so workspaces aren't blamed for it.
    static let outside = UUID()
    /// Points of the 5-hour window each workspace used, this window, keyed by workspace id.
    @Published var points: [UUID: Double] = [:]

    /// Spend since the last rise, per workspace; the next rise is split by it.
    private var pending: [UUID: Double] = [:]
    /// Each Claude session's running total, to turn totals into spend.
    private var lastCost: [String: Double] = [:]
    private var lastFive: Double?
    private var lastFiveResets: Date?
    private let started = Date()
    private var fileStamp: Date?

    var hasClaude: Bool { five != nil || seven != nil }

    /// `usage-hold = N` holds new prompts once either window reaches N percent (95 by default); `off` never holds.
    static var holdAt: Double? {
        let v = (ConfigFile.value("usage-hold") ?? "95").trimmingCharacters(in: .whitespaces).lowercased()
        if v == "off" || v == "false" || v == "0" { return nil }
        return Double(v.replacingOccurrences(of: "%", with: "")).map { min(max($0, 1), 100) } ?? 95
    }

    /// The window that's over the line, if any: its label, use and reset time.
    func over(_ limit: Double?) -> (label: String, used: Double, resets: Date?)? {
        guard let limit else { return nil }
        if let f = five, f.now >= limit { return ("5-hour", f.now, f.resets) }
        if let s = seven, s.now >= limit { return ("weekly", s.now, s.resets) }
        return nil
    }

    /// One status line report: the plan's windows and this session's spend.
    func report(_ j: [String: Any], workspace: UUID?) {
        let limits = j["rate_limits"] as? [String: Any] ?? [:]
        let f = Self.window(limits["five_hour"]), s = Self.window(limits["seven_day"])
        if let sid = j["session_id"] as? String, let cost = (j["cost"] as? [String: Any])?["total_cost_usd"] as? Double {
            let ws = workspace ?? Self.outside
            let ran = ((j["cost"] as? [String: Any])?["total_duration_ms"] as? Double ?? .infinity) / 1000
            // A session seen for the first time counts in full only if it began while jmux was watching.
            let before = lastCost[sid] ?? (ran <= Date().timeIntervalSince(started) ? 0 : cost)
            pending[ws, default: 0] += max(0, cost - before)
            lastCost[sid] = cost
        }
        if let f { take(five: f, from: workspace) }
        if let f, f != five { five = f }
        if let s, s != seven { seven = s }
        if f != nil || s != nil { updated = Date() }
    }

    private func take(five f: Window, from ws: UUID?) {
        defer { lastFive = f.used; lastFiveResets = f.resets }
        // The first report is the baseline: spend before it can't be matched to a rise.
        guard let last = lastFive else { pending = [:]; return }
        // A new window: the reset time moved on, or the meter fell.
        let newWindow = f.used < last - 0.5 || {
            guard let a = lastFiveResets, let b = f.resets else { return false }
            return b.timeIntervalSince(a) > 3600
        }()
        if newWindow { points = [:]; pending = [:]; return }
        let rise = f.used - last
        guard rise > 0 else { return }
        let total = pending.values.reduce(0, +)
        if total > 0 {
            for (id, spent) in pending where spent > 0 { points[id, default: 0] += rise * spent / total }
        } else if let ws {
            points[ws, default: 0] += rise
        }
        pending = [:]
    }

    static func window(_ v: Any?) -> Window? {
        guard let d = v as? [String: Any] else { return nil }
        guard let used = (d["used_percentage"] ?? d["utilization"]).flatMap({ ($0 as? Double) ?? ($0 as? String).flatMap(Double.init) }) else { return nil }
        var resets: Date?
        if let n = d["resets_at"] as? Double { resets = Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
        else if let t = d["resets_at"] as? String { resets = ISO8601DateFormatter().date(from: t) ?? Double(t).map { Date(timeIntervalSince1970: $0) } }
        return Window(used: used, resets: resets)
    }

    /// `usage-file = path`: a JSON file with `five_hour` and `seven_day` (the same shape as the status line's
    /// `rate_limits`), for a status line script that already saves one. Read when it changes.
    func readFile() {
        guard let p = ConfigFile.value("usage-file"), !p.isEmpty else { return }
        let path = (p as NSString).expandingTildeInPath
        guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, m != fileStamp,
              let d = FileManager.default.contents(atPath: path),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        fileStamp = m
        if let u = updated, u > m { return } // the status line said something newer
        report(["rate_limits": j], workspace: nil)
    }

    /// "in 2h 10m", "in 4 min", or a weekday for the weekly window.
    static func until(_ d: Date?) -> String {
        guard let d else { return "" }
        let s = d.timeIntervalSinceNow
        if s <= 60 { return "in a minute" }
        if s < 3600 { return "in \(Int(s / 60)) min" }
        if s < 86400 { return "in \(Int(s / 3600))h \(Int(s.truncatingRemainder(dividingBy: 3600) / 60))m" }
        let f = DateFormatter(); f.dateFormat = "EEE"
        return f.string(from: d)
    }

    static func clock(_ d: Date?) -> String {
        guard let d else { return "the reset" }
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = d.timeIntervalSinceNow > 86400 ? .short : .none
        return f.string(from: d)
    }
}

extension AppState {
    /// A status line report from a pane (base64 JSON, as Claude Code passed it).
    func usageReport(_ b64: String, pane p: Pane?) {
        guard let d = Data(base64Encoded: b64), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        let wasOver = meter.over(PlanMeter.holdAt) != nil
        meter.report(j, workspace: p?.workspace?.id)
        // A task's workspace is grouped under its checklist, but its money belongs to the repo.
        let task = taskRun.flatMap { r in r.item(p?.workspace).map { _ in (r.repo as NSString).lastPathComponent } }
        taskSpent(p?.workspace, costs.report(j, workspace: p?.workspace, project: task))
        afterUsageChange(wasOver: wasOver)
    }

    func afterUsageChange(wasOver: Bool) {
        let o = meter.over(PlanMeter.holdAt)
        if !wasOver, let o { emit("limit", detail: "\(o.label) \(Int(o.used))%") }
        if wasOver, o == nil { emit("reset", detail: "") }
        releaseHeld()
        startPlanTimer()
    }

    /// The UserPromptSubmit gate. Over the line, the prompt is held and Claude Code gets a block reply;
    /// sending the same prompt again within two minutes lets it through.
    func usageGate(_ b64: String, pane p: Pane) -> String {
        guard let o = meter.over(PlanMeter.holdAt),
              let d = Data(base64Encoded: b64), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return "" }
        let prompt = (j["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return "" }
        if let l = p.lastHeld, l.text == prompt, Date().timeIntervalSince(l.at) < 120 {
            p.held = nil; p.lastHeld = nil
            p.workspace?.objectWillChange.send(); objectWillChange.send()
            emit("unheld", pane: p, detail: "sent anyway")
            return ""
        }
        p.held = prompt
        p.lastHeld = (prompt, Date())
        emit("held", pane: p, detail: String(prompt.prefix(200)))
        log(pane: p, text: "Held a prompt: plan at \(Int(o.used))% (\(o.label))")
        p.workspace?.objectWillChange.send(); objectWillChange.send()
        startPlanTimer()
        let reason = "jmux: your Claude plan is at \(Int(o.used))% of its \(o.label) limit, so this prompt is held. "
            + "jmux sends it by itself when the limit resets (\(PlanMeter.clock(o.resets))). Send it again to go now."
        let data = (try? JSONSerialization.data(withJSONObject: ["decision": "block", "reason": reason], options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    var heldPanes: [Pane] { workspaces.flatMap(\.panes).filter { $0.held != nil } }

    /// Under the line again (or `force`): type each held prompt into its agent, once the agent is idle.
    /// Messages from other agents that waited behind the limit go too.
    @discardableResult
    func releaseHeld(force: Bool = false) -> Int {
        guard force || meter.over(PlanMeter.holdAt) == nil else { return 0 }
        var sent = 0
        for p in workspaces.flatMap(\.panes) where p.url == nil && p.agent != .working && p.agent != .blocked {
            var text = p.held
            if text == nil, p.agent == .idle {
                let q = takeMessages(for: p)
                if !q.isEmpty { text = q.map(\.prompt).joined(separator: " ") }
            }
            guard let t = text else { continue }
            p.held = nil
            p.lastHeld = nil
            p.view.term.send(txt: t.replacingOccurrences(of: "\n", with: " "))
            p.view.term.send(txt: "\r")
            if p.agent != nil { setAgent(.working, pane: p) }
            emit("released", pane: p, detail: String(t.prefix(200)))
            p.workspace?.objectWillChange.send()
            sent += 1
        }
        if sent > 0 { objectWillChange.send() }
        return sent
    }

    /// While anything is held, or a usage file is set, look again every 20 seconds.
    func startPlanTimer() {
        let need = !heldPanes.isEmpty || !(ConfigFile.value("usage-file") ?? "").isEmpty
        if need, planTimer == nil {
            planTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
                self?.planTick()
            }
        } else if !need {
            planTimer?.invalidate(); planTimer = nil
        }
    }

    func planTick() {
        let wasOver = meter.over(PlanMeter.holdAt) != nil
        meter.readFile()
        afterUsageChange(wasOver: wasOver)
    }

    /// For `jmux usage`.
    var usageStatus: String {
        var lines: [String] = []
        if let f = meter.five { lines.append("5h\t\(Int(f.now.rounded()))\t\(f.resets.map { String(Int($0.timeIntervalSince1970)) } ?? "")") }
        if let s = meter.seven { lines.append("7d\t\(Int(s.now.rounded()))\t\(s.resets.map { String(Int($0.timeIntervalSince1970)) } ?? "")") }
        if lines.isEmpty { lines.append("none\tnot reported yet: jmux hooks setup adds jmux statusline") }
        lines.append("hold\t\(PlanMeter.holdAt.map { String(Int($0)) } ?? "off")")
        lines.append("held\t\(heldPanes.count)")
        for l in meter.codex { lines.append("codex-\(l.id)\t\(Int(l.window.now.rounded()))\t\(l.window.resets.map { String(Int($0.timeIntervalSince1970)) } ?? "")") }
        return lines.joined(separator: "\n")
    }

    var usageByWorkspace: String {
        workspaces.compactMap { ws in meter.points[ws.id].map { (ws.displayName, $0) } }
            .sorted { $0.1 > $1.1 }
            .map { "\($0.0)\t\(String(format: "%.1f", $0.1))" }
            .joined(separator: "\n")
    }
}

/// The meter at the foot of the sidebar: two thin bars, who used the most, and what's held.
@MainActor
struct PlanMeterView: View {
    @ObservedObject var state: AppState
    @ObservedObject var meter: PlanMeter

    var body: some View {
        if meter.hasClaude || !meter.codex.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    if meter.hasClaude, !meter.codex.isEmpty { heading("Claude") }
                    if let f = meter.five { bar("5h", f, plan: "Claude") }
                    if let s = meter.seven { bar("7d", s, plan: "Claude") }
                    if !top.isEmpty {
                        Text(top).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                            .help("This 5-hour window, split by what each workspace's agents spent")
                    }
                    let held = state.heldPanes.count
                    if held > 0 {
                        HStack(spacing: 5) {
                            Image(systemName: "pause.circle.fill").foregroundStyle(Color.purple)
                            Text("\(held) prompt\(held == 1 ? "" : "s") held until the reset")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .help("jmux sends them by itself when the plan resets. Send one again to go now.")
                    }
                    if !meter.codex.isEmpty {
                        heading("Codex").padding(.top, meter.hasClaude ? 4 : 0)
                        ForEach(meter.codex) { bar($0.id, $0.window, plan: "Codex") }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
            }
        }
    }

    private var top: String {
        state.workspaces.compactMap { ws in meter.points[ws.id].flatMap { $0 >= 0.5 ? (ws.displayName, $0) : nil } }
            .sorted { $0.1 > $1.1 }.prefix(2)
            .map { "\($0.0) \(Int($0.1.rounded()))%" }
            .joined(separator: " · ")
    }

    private func color(_ v: Double) -> Color {
        let hold = PlanMeter.holdAt ?? 100
        if v >= hold { return .red }
        if v >= min(75, hold - 10) { return .orange }
        return .accentColor
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
    }

    private func bar(_ label: String, _ w: PlanMeter.Window, plan: String) -> some View {
        let v = w.now
        return HStack(spacing: 8) {
            Text(label).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color(v)).frame(width: max(4, g.size.width * min(v, 100) / 100))
                }
            }
            .frame(height: 5)
            Text("\(Int(v.rounded()))%").font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(v >= (PlanMeter.holdAt ?? 100) ? Color.red : Color.primary.opacity(0.8))
                .frame(width: 32, alignment: .trailing)
        }
        .help("\(plan)'s \(label == "5h" ? "5-hour" : label == "7d" ? "weekly" : label) limit · resets \(PlanMeter.until(w.resets))")
    }
}
