import AppKit
import SwiftUI

/// 12.0: the session vault. Every Claude Code session on this Mac, searchable, and one step from running again:
/// resume it, fork it, or fork it from any earlier prompt.
///
/// Claude Code keeps each session as JSON lines in ~/.claude/projects/<project>/<session id>.jsonl. The files only grow,
/// so the index remembers how far it read each one and reads just the new part next time. The index lives in
/// jmux's support folder; nothing under ~/.claude is changed, except that a fork from a prompt writes a new session file.
struct VaultTurn: Codable, Identifiable, Hashable {
    let id: String          // the uuid of the prompt's line
    let at: Date?
    let prompt: String
    var reply: String
}

struct VaultSession: Codable, Identifiable {
    let id: String
    let path: String
    var cwd = ""
    var branch: String?
    var title: String?
    var aiTitle: String?
    var started: Date?
    var updated: Date?
    var turns: [VaultTurn] = []
    var offset: UInt64 = 0

    var display: String { title ?? aiTitle ?? turns.first.map { String($0.prompt.prefix(80)) } ?? "Untitled session" }
    var folder: String { cwd.isEmpty ? "" : (cwd as NSString).lastPathComponent }
}

struct VaultHit: Identifiable {
    let session: VaultSession
    /// The first prompt that matched, when the match isn't in the title or folder.
    let turn: VaultTurn?
    var id: String { session.id }
}

final class Vault: ObservableObject {
    @Published private(set) var sessions: [VaultSession] = []
    @Published private(set) var indexing = false

    private var byPath: [String: VaultSession] = [:]   // only touched on `queue`
    private var loaded = false
    private var waiters: [() -> Void] = []
    private let queue = DispatchQueue(label: "jmux.vault", qos: .utility)
    private let cacheURL: URL

    init(cache: URL) { cacheURL = cache }

    static var root: String {
        (ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? Home.path + "/.claude") + "/projects"
    }

    /// Catch up with the files on disk, in the background; `done` runs on the main thread.
    func refresh(_ done: (() -> Void)? = nil) {
        if let done { waiters.append(done) }
        guard !indexing else { return }
        indexing = true
        queue.async { [self] in
            if !loaded { loadCache(); loaded = true }
            let changed = scan()
            if changed { saveCache() }
            let list = listed()
            DispatchQueue.main.async { [self] in
                sessions = list
                indexing = false
                let w = waiters; waiters = []
                w.forEach { $0() }
            }
        }
    }

    private func listed() -> [VaultSession] {
        byPath.values.filter { !$0.turns.isEmpty }.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
    }

    func session(_ id: String) -> VaultSession? { sessions.first { $0.id == id || $0.id.hasPrefix(id) } }

    /// Sessions whose title, folder, prompts or replies contain every word of the query, newest first.
    func search(_ q: String) -> [VaultHit] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return sessions.map { VaultHit(session: $0, turn: nil) } }
        func has(_ s: String) -> Bool { let l = s.lowercased(); return words.allSatisfy { l.contains($0) } }
        return sessions.compactMap { s in
            if has(s.display + " " + s.cwd + " " + (s.branch ?? "")) { return VaultHit(session: s, turn: nil) }
            if let t = s.turns.first(where: { has($0.prompt + " " + $0.reply) }) { return VaultHit(session: s, turn: t) }
            return nil
        }
    }

    // MARK: Reading Claude Code's files

    private func scan() -> Bool {
        let fm = FileManager.default
        var seen = Set<String>(), changed = false
        var shown = Date()
        for dir in (try? fm.contentsOfDirectory(atPath: Self.root)) ?? [] where !dir.hasPrefix(".") {
            let d = Self.root + "/" + dir
            for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".jsonl") {
                let p = d + "/" + f
                seen.insert(p)
                let size = ((try? fm.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.uint64Value ?? 0
                var s = byPath[p] ?? VaultSession(id: String(f.dropLast(6)), path: p)
                if size < s.offset { s = VaultSession(id: s.id, path: p) }   // rewritten: start over
                guard size > s.offset else { continue }
                read(&s)
                byPath[p] = s
                changed = true
                // The first read of a big history takes a while: show what's there every couple of seconds.
                if Date().timeIntervalSince(shown) > 2 {
                    shown = Date()
                    let list = listed()
                    DispatchQueue.main.async { [self] in sessions = list }
                }
            }
        }
        let before = byPath.count
        byPath = byPath.filter { seen.contains($0.key) }
        return changed || byPath.count != before
    }

    private func read(_ s: inout VaultSession) {
        guard let h = FileHandle(forReadingAtPath: s.path) else { return }
        defer { try? h.close() }
        do { try h.seek(toOffset: s.offset) } catch { return }
        var carry = Data(), pos = s.offset
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty {
            carry.append(chunk)
            var start = carry.startIndex
            while let nl = carry[start...].firstIndex(of: 10) {
                ingest(carry[start..<nl], into: &s)
                pos += UInt64(nl - start + 1)
                start = nl + 1
            }
            carry.removeSubrange(carry.startIndex..<start)
        }
        s.offset = pos   // a half-written last line is read next time
    }

    private static let userTag = Data(#""type":"user""#.utf8)
    private static let assistantTag = Data(#""type":"assistant""#.utf8)
    private static let textTag = Data(#""type":"text""#.utf8)
    private static let toolResultTag = Data(#""tool_use_id""#.utf8)
    private static let titleTags = [Data(#""type":"custom-title""#.utf8), Data(#""type":"ai-title""#.utf8)]

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        return iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    private func ingest(_ line: Data, into s: inout VaultSession) {
        let user = line.range(of: Self.userTag) != nil
        let assistant = !user && line.range(of: Self.assistantTag) != nil && line.range(of: Self.textTag) != nil
        let title = !user && !assistant && Self.titleTags.contains { line.range(of: $0) != nil }
        // Tool results are most of a transcript's bytes, and never something you typed: skip them unparsed.
        guard user ? line.range(of: Self.toolResultTag) == nil : (assistant || title) else { return }
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = d["type"] as? String else { return }
        switch type {
        case "custom-title": if let t = d["customTitle"] as? String, !t.isEmpty { s.title = t }
        case "ai-title": if let t = d["aiTitle"] as? String, !t.isEmpty { s.aiTitle = t }
        case "user":
            guard d["isSidechain"] as? Bool != true, d["isMeta"] as? Bool != true, let uuid = d["uuid"] as? String,
                  let text = Self.prompt(d["message"] as? [String: Any]) else { return }
            let at = Self.date(d["timestamp"])
            if let c = d["cwd"] as? String, !c.isEmpty { s.cwd = c }
            if let b = d["gitBranch"] as? String, !b.isEmpty { s.branch = b }
            if s.started == nil { s.started = at }
            if let at { s.updated = at }
            s.turns.append(VaultTurn(id: uuid, at: at, prompt: String(text.prefix(2000)), reply: ""))
        case "assistant":
            guard d["isSidechain"] as? Bool != true, !s.turns.isEmpty,
                  let blocks = (d["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
            let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: " ")
            let i = s.turns.count - 1
            if s.turns[i].reply.count < 600, !text.isEmpty {
                let r = (s.turns[i].reply.isEmpty ? "" : s.turns[i].reply + " ") + text.replacingOccurrences(of: "\n", with: " ")
                s.turns[i].reply = String(r.prefix(600))
            }
            if let at = Self.date(d["timestamp"]) { s.updated = at }
        default: break
        }
    }

    /// What you typed, from a user line: plain text, or "/command args" for a slash command. Nil for the rest.
    static func prompt(_ m: [String: Any]?) -> String? {
        var t: String
        if let c = m?["content"] as? String { t = c }
        else if let a = m?["content"] as? [[String: Any]] {
            if a.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
            t = a.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        } else { return nil }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name = tag("command-name", in: t) {
            let args = tag("command-args", in: t) ?? ""
            return (name + (args.isEmpty ? "" : " " + args)).trimmingCharacters(in: .whitespaces)
        }
        for skip in ["<local-command", "<command-", "<system-reminder>", "<task-notification>", "Caveat:", "[Request interrupted"] where t.hasPrefix(skip) {
            return nil
        }
        return t.isEmpty ? nil : t
    }

    private static func tag(_ name: String, in s: String) -> String? {
        guard let a = s.range(of: "<\(name)>"), let b = s.range(of: "</\(name)>", range: a.upperBound..<s.endIndex) else { return nil }
        return String(s[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Cache

    private func loadCache() {
        guard let d = try? Data(contentsOf: cacheURL), let list = try? JSONDecoder().decode([VaultSession].self, from: d) else { return }
        for s in list { byPath[s.path] = s }
    }

    private func saveCache() {
        guard let d = try? JSONEncoder().encode(Array(byPath.values)) else { return }
        try? d.write(to: cacheURL, options: .atomic)
    }

    // MARK: Forking

    /// A new session holding everything before `turn`: Claude Code resumes it as if that prompt hadn't been sent yet.
    /// The original file is only read. Returns the new session id.
    func fork(_ s: VaultSession, before turn: VaultTurn) throws -> String {
        let new = UUID().uuidString.lowercased()
        let dest = (s.path as NSString).deletingLastPathComponent + "/\(new).jsonl"
        guard let h = FileHandle(forReadingAtPath: s.path) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { try? h.close() }
        FileManager.default.createFile(atPath: dest, contents: nil)
        guard let out = FileHandle(forWritingAtPath: dest) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? out.close() }
        let cut = Data("\"uuid\":\"\(turn.id)\"".utf8)
        let old = Data(s.id.utf8), now = Data(new.utf8)
        var carry = Data(), found = false
        reading: while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty {
            carry.append(chunk)
            var start = carry.startIndex
            while let nl = carry[start...].firstIndex(of: 10) {
                var line = Data(carry[start...nl])
                start = nl + 1
                if line.range(of: cut) != nil, line.range(of: Self.userTag) != nil { found = true; break reading }
                // The session id is in every line ("sessionId" and "session_id"); the fork has its own.
                while let r = line.range(of: old) { line.replaceSubrange(r, with: now) }
                try out.write(contentsOf: line)
            }
            carry.removeSubrange(carry.startIndex..<start)
        }
        guard found else {
            try? FileManager.default.removeItem(atPath: dest)
            throw NSError(domain: "jmux", code: 2, userInfo: [NSLocalizedDescriptionKey: "That prompt isn't in the session file."])
        }
        // Its own name, so the fork is told apart from the original here and in Claude Code's /resume list.
        let n = s.turns.firstIndex { $0.id == turn.id }.map { $0 + 1 } ?? 0
        let title = ["type": "custom-title", "customTitle": "\(s.display.prefix(60)) (fork at \(n))", "sessionId": new]
        if let d = try? JSONSerialization.data(withJSONObject: title, options: [.sortedKeys, .withoutEscapingSlashes]) {
            try out.write(contentsOf: d + Data([10]))
        }
        return new
    }
}

// MARK: - Running a session again

extension AppState {
    enum VaultMode { case resume, fork, from(VaultTurn) }

    /// `claude --resume` in a new workspace, in the folder the session ran in. `JMUX_CLAUDE` overrides the binary (QA).
    @discardableResult
    func openVault(_ s: VaultSession, _ mode: VaultMode) throws -> Workspace {
        let claude = ProcessInfo.processInfo.environment["JMUX_CLAUDE"] ?? "claude"
        let cmd: String
        switch mode {
        case .resume: cmd = "\(claude) --resume \(s.id)"
        case .fork: cmd = "\(claude) --resume \(s.id) --fork-session"
        case .from(let t): cmd = "\(claude) --resume \(try vault.fork(s, before: t))"
        }
        let dir = FileManager.default.fileExists(atPath: s.cwd) ? s.cwd : Home.path
        let ws = newWorkspace(cwd: dir, name: String(s.display.prefix(40)), command: cmd)
        emit("vault", workspace: ws, detail: cmd)
        vault.refresh()
        return ws
    }
}

// MARK: - The window

@MainActor
struct VaultView: View {
    @ObservedObject var vault: Vault
    let open: (VaultSession, AppState.VaultMode) -> Void
    @State var query = ""
    @State var picked: String?

    var body: some View {
        let hits = vault.search(query)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search every session", text: $query).textFieldStyle(.plain)
                    if vault.indexing { ProgressView().controlSize(.small) }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .padding(12)
                List(selection: $picked) {
                    ForEach(hits) { h in row(h).tag(h.session.id) }
                }
                .listStyle(.sidebar)
                Text(vault.indexing && vault.sessions.isEmpty ? "Reading sessions…" : "\(hits.count) of \(vault.sessions.count) sessions")
                    .font(.caption).foregroundStyle(.secondary).padding(8)
            }
            .frame(width: 320)
            Divider()
            if let id = picked ?? hits.first?.session.id, let s = vault.session(id) {
                detail(s, match: hits.first { $0.session.id == id }?.turn)
            } else {
                Text(vault.indexing ? "Reading sessions…" : "No sessions yet").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 860, minHeight: 520)
        .onAppear { vault.refresh(); if picked == nil { picked = hits.first?.session.id } }
        .onChange(of: hits.map(\.id)) { ids in if picked.map({ !ids.contains($0) }) ?? true { picked = ids.first } }
    }

    private func row(_ h: VaultHit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(h.session.display).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text([h.session.folder, h.session.updated.map(Self.when) ?? "", "\(h.session.turns.count) prompt\(h.session.turns.count == 1 ? "" : "s")"]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            if let t = h.turn {
                Text(t.prompt).font(.system(size: 11)).foregroundStyle(Color.accentColor).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }

    private func detail(_ s: VaultSession, match: VaultTurn?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(s.display).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                Text([s.cwd.replacingOccurrences(of: Home.path, with: "~"), s.branch ?? "", s.started.map { "started " + Self.when($0) } ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 8) {
                    Button { open(s, .resume) } label: { Label("Resume", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                    Button { open(s, .fork) } label: { Label("Fork", systemImage: "arrow.triangle.branch") }
                    Spacer()
                    Text(s.id.prefix(8)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).textSelection(.enabled)
                }
                .controlSize(.large)
                .padding(.top, 6)
            }
            .padding(20)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(s.turns.enumerated()), id: \.element.id) { i, t in
                            turn(s, t, number: i + 1, hit: t.id == match?.id).id(t.id)
                            Divider().padding(.leading, 20)
                        }
                    }
                }
                .onAppear { if let m = match { proxy.scrollTo(m.id, anchor: .top) } }
                .onChange(of: match?.id) { if let m = $0 { proxy.scrollTo(m, anchor: .top) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func turn(_ s: VaultSession, _ t: VaultTurn, number: Int, hit: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(t.prompt).font(.system(size: 13)).lineLimit(4).textSelection(.enabled)
                if !t.reply.isEmpty {
                    Text(t.reply).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                if let at = t.at { Text(Self.when(at)).font(.system(size: 10.5)).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 8)
            if number > 1 {
                Button("Fork from here") { open(s, .from(t)) }
                    .controlSize(.small)
                    .help("A new session with everything before this prompt; Claude picks up from there")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(hit ? Color.accentColor.opacity(0.10) : Color.clear)
    }

    static func when(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
        return abs(d.timeIntervalSinceNow) < 60 ? "just now" : f.localizedString(for: d, relativeTo: Date())
    }
}

final class VaultWindowController: NSWindowController {
    convenience init(vault: Vault, query: String = "", open: @escaping (VaultSession, AppState.VaultMode) -> Void) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Session Vault"
        w.appearance = Theme.appearance
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: VaultView(vault: vault, open: open, query: query))
        w.setContentSize(NSSize(width: 960, height: 620))
        w.center()
        self.init(window: w)
    }
}

extension AppDelegate {
    @objc func showVault(_ sender: Any?) { showVault(query: nil) }

    /// The vault window, fresh with `query` in its search field when one is given.
    func showVault(query: String?) {
        if vaultWindow == nil || query != nil {
            vaultWindow?.close()
            vaultWindow = VaultWindowController(vault: state.vault, query: query ?? "") { [weak self] s, m in self?.openFromVault(s, m) }
        }
        if AppState.qa { vaultWindow?.window?.setFrameOrigin(NSPoint(x: -9000, y: -6000)); vaultWindow?.window?.orderBack(nil) }
        else { vaultWindow?.showWindow(nil); vaultWindow?.window?.makeKeyAndOrderFront(nil) }
    }

    func openFromVault(_ s: VaultSession, _ m: AppState.VaultMode) {
        do {
            try state.openVault(s, m)
            if !AppState.qa { window.window?.makeKeyAndOrderFront(nil) }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't open that session"; a.informativeText = error.localizedDescription
            if !AppState.qa { a.runModal() }
        }
    }

    /// vault | vault search <words> | vault show <id> | vault open <id> [fork|N] | vault fork <id> N | vault status | vault ui [query]
    func vaultCommand(_ f: [String], reply: @escaping (String) -> Void) {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        func flat(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let v = state.vault
        if a(1) == "status" { return reply("\(v.sessions.count)\t\(v.indexing ? "indexing" : "ready")") }
        // A first read of a long history can outlast the socket's wait: after 50 s, answer from what's read so far.
        final class Once { var done = false }
        let once = Once()
        let go: () -> Void = { [self] in
            guard !once.done else { return }
            once.done = true
            switch a(1) {
            case "ui":
                showVault(query: a(2)); reply("ok")
            case "show":
                guard let s = v.session(a(2)), !a(2).isEmpty else { return reply("error: no session \(a(2))") }
                reply(s.turns.enumerated().map { "\($0 + 1)\t\($1.id)\t\(flat(String($1.prompt.prefix(300))))" }.joined(separator: "\n"))
            case "open", "fork":
                guard let s = v.session(a(2)), !a(2).isEmpty else { return reply("error: no session \(a(2))") }
                var mode = AppState.VaultMode.resume
                if a(3) == "fork" { mode = .fork }
                else if let n = Int(a(3)) {
                    guard n >= 1, n <= s.turns.count else { return reply("error: prompt \(n) of \(s.turns.count)") }
                    mode = .from(s.turns[n - 1])
                } else if a(1) == "fork" { return reply("error: vault fork <id> <prompt number>") }
                do {
                    if a(1) == "fork", case .from(let t) = mode { return reply(try v.fork(s, before: t)) }
                    let ws = try state.openVault(s, mode)
                    reply(ws.focused.id.uuidString)
                } catch { reply("error: \(error.localizedDescription)") }
            default:
                let q = a(1) == "search" ? f.dropFirst(2).joined(separator: " ") : ""
                let iso = ISO8601DateFormatter()
                reply(v.search(q).map { h in
                    [h.session.id, h.session.updated.map { iso.string(from: $0) } ?? "", String(h.session.turns.count),
                     h.session.cwd, flat(h.session.display), flat(String((h.turn?.prompt ?? "").prefix(200)))].joined(separator: "\t")
                }.joined(separator: "\n"))
            }
        }
        v.refresh(go)
        DispatchQueue.main.asyncAfter(deadline: .now() + 50, execute: go)
    }
}
