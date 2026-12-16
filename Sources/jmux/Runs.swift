import AppKit
import SwiftUI

/// 71 to 80: what became of every `jmux test`, here or on GitHub's Macs: which flows passed, at which commit, how long each
/// took, and the picture or video of the ones that didn't. One folder per run; the newest 200 are kept.
struct RunRecord: Codable, Identifiable {
    struct Flow: Codable {
        var name: String, ok: Bool, seconds: Double
        var tries = 1          // more than one and ok: it passed on another go
        var why: String?, line: Int?
        var said: String?      // what the run printed under it
        var shot: String?, video: String?  // files in the run's folder
    }
    var n = 0
    var when = Date()
    var repo = "", branch = "", commit = "", dirty = false
    var place = "here"         // or "github"
    var label = ""             // a device matrix's setup
    var url: String?
    var seconds = 0.0
    var flows: [Flow] = []

    var id: Int { n }
    var passed: Int { flows.filter(\.ok).count }
    var ok: Bool { passed == flows.count }
    var shaky: [Flow] { flows.filter { $0.ok && $0.tries > 1 } }
    var commitName: String { commit.isEmpty ? "" : String(commit.prefix(7)) + (dirty ? " and changes" : "") }
}

final class Runs {
    let dir: URL
    init(dir: URL) { self.dir = dir }

    func folder(_ n: Int) -> URL { dir.appendingPathComponent(String(n)) }
    var numbers: [Int] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).compactMap(Int.init).sorted() }

    func run(_ n: Int) -> RunRecord? {
        guard let d = try? Data(contentsOf: folder(n).appendingPathComponent("run.json")) else { return nil }
        return try? JSONDecoder().decode(RunRecord.self, from: d)
    }

    /// Newest first.
    func all(repo: String = "") -> [RunRecord] { numbers.reversed().compactMap(run).filter { repo.isEmpty || $0.repo == repo } }

    /// Files named in the flows are copied into the run's folder. A hidden jmux and yours can both be writing:
    /// making the folder is what claims the number.
    @discardableResult
    func add(_ r: RunRecord) -> RunRecord? {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var n = (numbers.last ?? 0) + 1
        while (try? fm.createDirectory(at: folder(n), withIntermediateDirectories: false)) == nil {
            guard fm.fileExists(atPath: folder(n).path) else { return nil }
            n += 1
        }
        var r = r
        r.n = n
        for i in r.flows.indices {
            for path in [\RunRecord.Flow.shot, \RunRecord.Flow.video] {
                guard let from = r.flows[i][keyPath: path] else { continue }
                let name = String(format: "%02d-", i + 1) + (from as NSString).lastPathComponent
                let to = folder(n).appendingPathComponent(name)
                r.flows[i][keyPath: path] = (try? fm.copyItem(atPath: from, toPath: to.path)) == nil ? nil : name
            }
        }
        guard let d = try? JSONEncoder().encode(r), (try? d.write(to: folder(n).appendingPathComponent("run.json"), options: .atomic)) != nil else { return nil }
        for old in numbers.dropLast(200) { try? fm.removeItem(at: folder(old)) }
        return r
    }

    // MARK: 72, flaky

    /// Flows that both passed and failed with nothing changed in between, or needed another go: name, how often, the last reason.
    func flaky(repo: String, days: Int) -> [(name: String, failed: Int, of: Int, why: String)] {
        let from = Date().addingTimeInterval(-Double(days) * 86400)
        struct Tally { var ok = 0, failed = 0, again = 0, why = "" }
        var same: [String: [String: Tally]] = [:]  // flow (and setup), then commit
        for r in all(repo: repo) where r.when >= from && !r.commit.isEmpty && !r.dirty {
            for f in r.flows {
                let key = f.name + (r.label.isEmpty ? "" : " · \(r.label)")
                var t = same[key]?[r.commit] ?? Tally()
                if f.ok { t.ok += 1 } else { t.failed += 1 }
                if f.ok, f.tries > 1 { t.again += 1 }
                if t.why.isEmpty, let w = f.why { t.why = w }  // newest first
                same[key, default: [:]][r.commit] = t
            }
        }
        return same.compactMap { name, commits in
            let shaky = commits.values.filter { ($0.ok > 0 && $0.failed > 0) || $0.again > 0 }
            guard !shaky.isEmpty else { return nil }
            return (name, shaky.reduce(0) { $0 + $1.failed + $1.again }, shaky.reduce(0) { $0 + $1.ok + $1.failed }, shaky.first { !$0.why.isEmpty }?.why ?? "")
        }.sorted { (Double($1.failed) / Double($1.of), $0.name) < (Double($0.failed) / Double($0.of), $1.name) }
    }

    // MARK: 78, compare

    static func compare(_ a: RunRecord, _ b: RunRecord) -> String {
        let old = Dictionary(a.flows.map { ($0.name, $0) }) { x, _ in x }, new = Dictionary(b.flows.map { ($0.name, $0) }) { x, _ in x }
        var out: [String] = []
        for f in b.flows {
            guard let o = old[f.name] else { out.append("new      \(f.name)\(f.ok ? "" : ", and it fails: \(f.why ?? "")")"); continue }
            if o.ok, !f.ok { out.append("broke    \(f.name): \(f.why ?? "")") }
            else if !o.ok, f.ok { out.append("fixed    \(f.name)") }
            else if f.ok, f.seconds > o.seconds * 1.5, f.seconds - o.seconds > 2 { out.append(String(format: "slower   %@: %.1fs, was %.1fs", f.name, f.seconds, o.seconds)) }
            else if !f.ok { out.append("still    \(f.name) fails: \(f.why ?? "")") }
        }
        out += a.flows.filter { new[$0.name] == nil }.map { "gone     \($0.name)" }
        let head = "run \(a.n) (\(a.commitName.isEmpty ? "no commit" : a.commitName)) to run \(b.n) (\(b.commitName.isEmpty ? "no commit" : b.commitName))"
        return ([head] + (out.isEmpty ? ["nothing changed: \(b.passed) of \(b.flows.count) pass"] : out)).joined(separator: "\n")
    }

    // MARK: 80, the write-up

    static func markdown(_ r: RunRecord) -> String {
        let cell = { (s: String) in s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "<", with: "&lt;") }
        var facts = ["\(r.passed) of \(r.flows.count) flows passed in \(TaskHistory.time(r.seconds))"]
        if !r.commitName.isEmpty { facts.append("at \(r.commitName)") }
        if !r.label.isEmpty { facts.append("on \(r.label)") }
        var out = ["### \(r.ok ? "✅" : "❌") jmux flows", "", facts.joined(separator: " ") + (r.url.map { " ([run](\($0)))" } ?? "") + "."]
        let bad = r.flows.filter { !$0.ok }
        if !bad.isEmpty { out += ["", "| Failed | Line | Why |", "|---|---|---|"] + bad.map { "| `\(cell($0.name))` | \($0.line.map(String.init) ?? "") | \(cell($0.why ?? "")) |" } }
        if !r.shaky.isEmpty { out += ["", "Passed on another go: " + r.shaky.map { "`\(cell($0.name))` (try \($0.tries))" }.joined(separator: ", ") + "."] }
        return out.joined(separator: "\n")
    }

    // MARK: 77, results from somewhere else

    /// The folders of one run that other machines shared between them, taken into this history as one.
    func take(_ folders: [String], repo: String, url: String) -> RunRecord? {
        let parts = folders.compactMap { part($0) }
        guard var r = parts.first else { return nil }
        r.flows = parts.flatMap(\.flows).sorted { $0.name < $1.name }
        r.seconds = parts.map(\.seconds).max() ?? 0  // they ran side by side
        r.repo = repo; r.place = "github"; r.url = url.isEmpty ? r.url : url
        // It ran from a branch made for it: "jmux-cloud/work-1797429254" is work.
        if r.branch.hasPrefix("jmux-cloud/") { r.branch = r.branch.dropFirst("jmux-cloud/".count).replacingOccurrences(of: "-[0-9]+$", with: "", options: .regularExpression) }
        return add(r)
    }

    /// The names in it must be plain files in that folder: it came from somewhere else.
    private func part(_ from: String) -> RunRecord? {
        guard let d = FileManager.default.contents(atPath: (from as NSString).appendingPathComponent("run.json")), var r = try? JSONDecoder().decode(RunRecord.self, from: d) else { return nil }
        for i in r.flows.indices {
            for path in [\RunRecord.Flow.shot, \RunRecord.Flow.video] {
                guard let name = r.flows[i][keyPath: path] else { continue }
                let p = (from as NSString).appendingPathComponent(name)
                let plain = !name.contains("/") && !name.hasPrefix(".") && (try? FileManager.default.attributesOfItem(atPath: p)[.type] as? FileAttributeType) == .typeRegular
                r.flows[i][keyPath: path] = plain ? p : nil
            }
        }
        return r
    }
}

extension AppState {
    /// "repo=…", "branch=…", … from the CLI, which knows the folder; nil when a run isn't to be kept.
    static func runRecord(_ facts: String) -> RunRecord? {
        guard !facts.isEmpty else { return nil }
        var r = RunRecord()
        for part in facts.split(separator: "\u{1F}") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "repo": r.repo = kv[1]
            case "branch": r.branch = kv[1]
            case "commit": r.commit = kv[1]
            case "dirty": r.dirty = kv[1] == "1"
            case "place": r.place = kv[1]
            case "url": r.url = kv[1].isEmpty ? nil : kv[1]
            default: break
            }
        }
        return r
    }

    /// runs [list <repo>] | show N | flaky <repo> <days> | compare A B <repo> | report N | take <folders> <repo> <url> | folder N | latest <repo>
    func runsCommand(_ f: [String]) -> String {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        func one(_ s: String) -> RunRecord? { Int(s).flatMap(runs.run) }
        switch a(1) {
        case "", "list":
            let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "d MMM HH:mm"
            return runs.all(repo: a(2)).prefix(20).map { r in
                [String(r.n), day.string(from: r.when), r.ok ? "PASS" : "FAIL", "\(r.passed)/\(r.flows.count)", TaskHistory.time(r.seconds),
                 [r.branch, r.commitName].filter { !$0.isEmpty }.joined(separator: " "), r.place, r.label].joined(separator: "\t")
            }.joined(separator: "\n")
        case "latest": return runs.all(repo: a(2)).first.map { String($0.n) } ?? ""
        case "show":
            guard let r = one(a(2)) else { return "error: no run \(a(2))" }
            var out = ["run \(r.n): \(r.passed) of \(r.flows.count) passed in \(TaskHistory.time(r.seconds))" + [r.branch, r.commitName, r.label, r.url ?? ""].filter { !$0.isEmpty }.map { " · " + $0 }.joined()]
            for x in r.flows {
                out.append(String(format: "%@ %@ (%.1fs%@)", x.ok ? "PASS" : "FAIL", x.name, x.seconds, x.tries > 1 ? ", \(x.tries) tries" : ""))
                if let w = x.why, !x.ok { out.append("    \(w)") }
                for file in [x.shot, x.video].compactMap({ $0 }) { out.append("    " + runs.folder(r.n).appendingPathComponent(file).path) }
            }
            return out.joined(separator: "\n")
        case "flaky":
            return runs.flaky(repo: a(2), days: Int(a(3)) ?? 30).map { "\($0.name)\t\($0.failed) of \($0.of)\t\($0.why)" }.joined(separator: "\n")
        case "compare":
            let of = runs.all(repo: a(4))
            // With one number, or none: the newest, against the one before it on the same setup.
            let b = a(3).isEmpty ? (a(2).isEmpty ? of.first : one(a(2))) : one(a(3))
            guard let b else { return a(2).isEmpty ? "error: no runs here yet" : "error: no run \(a(3).isEmpty ? a(2) : a(3))" }
            guard let o = a(3).isEmpty ? of.first(where: { $0.n < b.n && $0.label == b.label }) : one(a(2)) else { return a(3).isEmpty ? "error: nothing before run \(b.n) to compare it to" : "error: no run \(a(2))" }
            return Runs.compare(o, b)
        case "report":
            guard let r = one(a(2)) else { return "error: no run \(a(2))" }
            return Runs.markdown(r)
        case "take":
            guard let r = runs.take(a(2).split(separator: "\u{1F}").map(String.init), repo: a(3), url: a(4)) else { return "error: no run in \(a(2))" }
            emit("run-done", detail: "\(r.passed)/\(r.flows.count) github")
            objectWillChange.send()
            return String(r.n)
        case "folder":
            guard let r = one(a(2)) else { return "error: no run \(a(2))" }
            return runs.folder(r.n).path
        default: return "error: runs [list | show N | flaky | compare A B | report N]"
        }
    }
}

// MARK: - 79, the window

struct RunsView: View {
    @ObservedObject var state: AppState
    @State private var list: [RunRecord] = []
    @State private var picked: Int?
    private let clock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if list.isEmpty {
                VStack(spacing: 8) {
                    Text("No test runs yet").font(.title3.weight(.semibold))
                    Text("Run jmux test in a project with flows and each run is kept here.").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(list, selection: $picked) { r in row(r).tag(r.n) }.listStyle(.inset).frame(minWidth: 250, idealWidth: 290, maxWidth: 380)
                    if let r = list.first(where: { $0.n == picked }) ?? list.first { detail(r).frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
        }
        .frame(minWidth: 680, minHeight: 360)
        .onAppear(perform: read)
        .onReceive(clock) { _ in read() }
    }

    private func read() {
        if state.runs.numbers.last != list.first?.n { list = state.runs.all() }
    }

    private func row(_ r: RunRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(r.ok ? Color.green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text((r.repo as NSString).lastPathComponent + (r.branch.isEmpty ? "" : " · " + r.branch)).lineLimit(1)
                Text("\(r.passed) of \(r.flows.count) · \(TaskHistory.time(r.seconds)) · \(r.when.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if r.place != "here" { Image(systemName: "cloud").foregroundStyle(.secondary).help("Ran on GitHub") }
        }.padding(.vertical, 4)
    }

    private func detail(_ r: RunRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Run \(r.n)").font(.title3.weight(.semibold))
                    Text([r.commitName, r.label].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let u = r.url.flatMap(URL.init), u.scheme == "https" { Button("Open on GitHub") { NSWorkspace.shared.open(u) } }
                Button("Copy Report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Runs.markdown(r), forType: .string) }
            }.padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(r.flows.enumerated()), id: \.offset) { _, f in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: !f.ok ? "xmark.circle.fill" : f.tries > 1 ? "arrow.triangle.2.circlepath.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(!f.ok ? Color.red : f.tries > 1 ? .orange : .green)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.name).lineLimit(1).truncationMode(.middle)
                                if f.tries > 1, f.ok { Text("Passed on try \(f.tries)").font(.caption).foregroundStyle(.orange) }
                                if !f.ok, let w = f.why { Text(w).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                                if !f.ok, let s = f.shot, let i = NSImage(contentsOf: state.runs.folder(r.n).appendingPathComponent(s)) {
                                    Image(nsImage: i).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 260, alignment: .leading)
                                        .clipShape(RoundedRectangle(cornerRadius: 6)).onTapGesture { NSWorkspace.shared.open(state.runs.folder(r.n).appendingPathComponent(s)) }
                                }
                            }
                            Spacer(minLength: 8)
                            if let v = f.video { Button("Video") { NSWorkspace.shared.open(state.runs.folder(r.n).appendingPathComponent(v)) }.controlSize(.small) }
                            Text(String(format: "%.1fs", f.seconds)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }.padding(18)
            }
        }
    }
}

extension AppDelegate {
    /// Window → Test Runs.
    @objc func showRuns(_ sender: Any?) {
        if runsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Test Runs"
            w.appearance = Theme.appearance
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: RunsView(state: state))
            w.setContentSize(NSSize(width: 860, height: 520))
            w.center()
            runsWindow = w
        }
        if AppState.qa { runsWindow?.setFrameOrigin(NSPoint(x: -9000, y: -6000)); runsWindow?.orderBack(nil) }
        else { runsWindow?.makeKeyAndOrderFront(nil) }
    }
}
