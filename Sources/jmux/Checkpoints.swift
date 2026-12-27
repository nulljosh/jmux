import Foundation

/// A picture of the repo before each agent turn, so a turn can be reviewed on its own or taken back.
/// Each one is a commit on refs/jmux/turns/<session>/<n>: git keeps the files, nothing shows up in your branches,
/// and the index, HEAD and stash are never touched.
enum Checkpoints {
    struct Turn { let n: Int; let commit: String; let at: Date; let prompt: String }
    struct Failed: Error { let message: String }
    static let keep = 30
    /// One git job at a time, off the main thread.
    static let queue = DispatchQueue(label: "jmux.checkpoints", qos: .userInitiated)

    @discardableResult
    static func git(_ dir: String, _ args: [String], index: String? = nil, input: Data? = nil, limit: Double? = nil) -> (ok: Bool, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "-c", "core.hooksPath=/dev/null"] + args
        var env = ProcessInfo.processInfo.environment
        for k in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"] { env[k] = nil }
        if let index { env["GIT_INDEX_FILE"] = index }
        for who in ["AUTHOR", "COMMITTER"] { env["GIT_\(who)_NAME"] = "jmux"; env["GIT_\(who)_EMAIL"] = "jmux@localhost" }
        p.environment = env
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        p.standardInput = input == nil ? FileHandle.nullDevice : inp
        guard (try? p.run()) != nil else { return (false, "") }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        if let limit { DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop) }
        defer { stop.cancel() }
        if let input { DispatchQueue.global().async { try? inp.fileHandleForWriting.write(contentsOf: input); try? inp.fileHandleForWriting.close() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }

    static func root(_ dir: String) -> String? {
        let r = git(dir, ["rev-parse", "--show-toplevel"])
        let s = r.out.trimmingCharacters(in: .newlines)
        return r.ok && !s.isEmpty && !holdsHome(s) ? s : nil
    }

    /// A home folder that is itself a git repo (dotfiles kept that way) is never pictured: `git add` would
    /// copy everything you own into .git, keys included, and hold up every prompt while it did.
    static func holdsHome(_ root: String) -> Bool {
        let real = { (p: String) in URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        let home = real(ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()), r = real(root)
        return r == "/" || home == r || home.hasPrefix(r + "/")
    }

    /// Claude Code waits for a turn's picture before it starts, and gives its hook 30 seconds. Undo and review have no limit.
    static let turnLimit = ProcessInfo.processInfo.environment["JMUX_TURN_LIMIT"].flatMap(Double.init) ?? 20
    /// A turn whose picture couldn't be taken keeps its place in the list under this mark, so undo never
    /// reaches past it to the turn before.
    static let missed = "(no picture) "

    /// The working tree as a git tree: tracked and untracked files, ignored ones left out.
    static func tree(_ root: String, limit: Double? = nil) -> String? {
        let tmp = NSTemporaryDirectory() + "jmux-index-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        // Starting from the real index means only changed files are read again.
        let real = git(root, ["rev-parse", "--git-path", "index"]).out.trimmingCharacters(in: .newlines)
        let path = real.hasPrefix("/") ? real : (root as NSString).appendingPathComponent(real)
        try? FileManager.default.copyItem(atPath: path, toPath: tmp)
        guard git(root, ["add", "-A", "--", "."], index: tmp, limit: limit).ok else { return nil }
        let t = git(root, ["write-tree"], index: tmp)
        return t.ok ? t.out.trimmingCharacters(in: .newlines) : nil
    }

    static func ref(_ session: String) -> String { "refs/jmux/turns/" + session }

    /// Oldest first.
    static func list(_ dir: String, session: String) -> [Turn] {
        git(dir, ["for-each-ref", "--format=%(refname:lstrip=4)%09%(objectname)%09%(committerdate:unix)%09%(contents:subject)", ref(session)]).out
            .split(separator: "\n").compactMap { line in
                let f = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                guard f.count == 4, let n = Int(f[0]), let t = Double(f[2]) else { return nil }
                return Turn(n: n, commit: f[1], at: Date(timeIntervalSince1970: t), prompt: f[3])
            }.sorted { $0.n < $1.n }
    }

    @discardableResult
    static func take(_ dir: String, session: String, prompt: String, limit: Double? = nil) -> Turn? {
        guard let root = root(dir) else { return nil }
        if let tree = tree(root, limit: limit) { return record(root, session: session, tree: tree, prompt: prompt) }
        if limit != nil {
            let empty = git(root, ["mktree"], input: Data()).out.trimmingCharacters(in: .newlines)
            if !empty.isEmpty { record(root, session: session, tree: empty, prompt: missed + prompt) }
        }
        return nil
    }

    @discardableResult
    private static func record(_ root: String, session: String, tree: String, prompt: String) -> Turn? {
        let old = list(root, session: session)
        let n = (old.last?.n ?? 0) + 1
        let title = prompt.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let c = git(root, ["commit-tree", tree, "-m", title.isEmpty ? "turn" : String(title.prefix(200))])
        let commit = c.out.trimmingCharacters(in: .newlines)
        guard c.ok, git(root, ["update-ref", "\(ref(session))/\(n)", commit]).ok else { return nil }
        for t in old.dropLast(keep - 1) { git(root, ["update-ref", "-d", "\(ref(session))/\(t.n)"]) }
        return Turn(n: n, commit: commit, at: Date(), prompt: title)
    }

    /// What changed from a turn's start until now.
    static func diff(_ dir: String, since t: Turn) -> String? {
        guard let root = root(dir), let now = tree(root) else { return nil }
        return git(root, ["diff", "--no-color", "--no-ext-diff", "-U3", t.commit, now]).out
    }

    /// Put the files back as they were when turn `n` began (nil: the last one). What's there now is kept as a
    /// checkpoint first, so an undo can be undone. Files git ignores are left alone.
    static func restore(_ dir: String, session: String, to n: Int?) -> Result<String, Failed> {
        guard let root = root(dir) else { return .failure(Failed(message: "not a git repo")) }
        let turns = list(root, session: session)
        guard let t = n.map({ n in turns.first { $0.n == n } }) ?? turns.last else {
            return .failure(Failed(message: n == nil ? "no turns saved for this pane yet" : "no turn \(n!)"))
        }
        if t.prompt.hasPrefix(missed) {
            let before = turns.last { $0.n < t.n && !$0.prompt.hasPrefix(missed) }
            return .failure(Failed(message: "turn \(t.n) has no picture (git took too long or failed), so it can't be undone on its own"
                + (before.map { "; jmux undo \($0.n) goes back further, to before turn \($0.n)" } ?? "")))
        }
        guard let saved = take(root, session: session, prompt: "before undo of turn \(t.n)") else {
            return .failure(Failed(message: "couldn't save the files as they are now, so nothing was changed"))
        }
        let names = { (filter: String) in
            git(root, ["diff", "--name-only", "--no-renames", "-z", "--diff-filter=" + filter, t.commit, saved.commit]).out
                .split(separator: "\0").map(String.init)
        }
        let added = names("A"), changed = names("MDT")
        if !changed.isEmpty {
            let list = Data(changed.joined(separator: "\0").utf8)
            guard git(root, ["--literal-pathspecs", "restore", "--source=" + t.commit, "--worktree", "--pathspec-from-file=-", "--pathspec-file-nul"], input: list).ok else {
                return .failure(Failed(message: "git couldn't restore the files; turn \(saved.n) has them as they were"))
            }
        }
        for f in added { try? FileManager.default.removeItem(atPath: (root as NSString).appendingPathComponent(f)) }
        let count = added.count + changed.count
        return .success("turn \(t.n) undone: \(count) file\(count == 1 ? "" : "s") put back; jmux undo \(saved.n) brings them back")
    }
}

extension AppState {
    /// The shell pane a workspace's agent works in.
    func agentPane(_ ws: Workspace) -> Pane? { ws.agentPanes.first ?? ws.panes.first { $0.url == nil } }

    /// What the agent changed since its last prompt, in the review pane.
    func reviewLastTurn(_ ws: Workspace, reply: @escaping (String) -> Void) {
        guard let p = agentPane(ws) else { return reply("error: no shell in that workspace") }
        let dir = p.cwd, session = p.sessionID
        Checkpoints.queue.async {
            let turn = Checkpoints.list(dir, session: session).last { !$0.prompt.hasPrefix("before undo of turn ") }
            let gone = turn?.prompt.hasPrefix(Checkpoints.missed) ?? false
            let diff = gone ? nil : turn.flatMap { Checkpoints.diff(dir, since: $0) }
            DispatchQueue.main.async {
                if gone, let turn { return reply("error: turn \(turn.n) has no picture (git took too long or failed)") }
                guard let turn, let diff else { return reply("error: no turns saved for this pane yet (jmux hooks setup turns them on)") }
                let page = Review.html(Review.parse(diff), title: ws.displayName + " · turn \(turn.n): " + turn.prompt, empty: "This turn changed no files.")
                reply(self.showReview(page, in: ws).map { $0.id.uuidString } ?? "error: no workspace")
            }
        }
    }
}

extension AppDelegate {
    /// turn <pane> <prompt>: save the files as a turn starts · turns [pane]: list them · undo [pane] [n] [force]
    func turnCommand(_ f: [String], reply: @escaping (String) -> Void) {
        let arg = { (i: Int) -> String in f.count > i ? f[i] : "" }
        guard let p = targetPane(arg(1)), p.url == nil else { return reply("error: no pane") }
        let dir = p.cwd, session = p.sessionID
        switch f[0] {
        case "turn":
            if ConfigFile.value("checkpoints") == "false" { return reply("off") }
            let prompt = arg(2)
            Checkpoints.queue.async {
                let t = Checkpoints.take(dir, session: session, prompt: prompt, limit: Checkpoints.turnLimit)
                DispatchQueue.main.async { reply(t.map { String($0.n) } ?? "none") }
            }
        case "turns":
            Checkpoints.queue.async {
                let df = DateFormatter(); df.dateFormat = "MMM d HH:mm"
                let out = Checkpoints.list(dir, session: session).map { "\($0.n)\t\(df.string(from: $0.at))\t\($0.prompt)" }.joined(separator: "\n")
                DispatchQueue.main.async { reply(out.isEmpty ? "no turns saved for this pane yet" : out) }
            }
        default:
            // Files changing under a working agent confuse it, and it would write over them anyway.
            if p.agent == .working, arg(3) != "force" { return reply("error: the agent is still working; wait for it, or add --force") }
            let n = Int(arg(2))
            if n == nil, !arg(2).isEmpty { return reply("error: undo [turn number]") }
            Checkpoints.queue.async {
                let r = Checkpoints.restore(dir, session: session, to: n)
                DispatchQueue.main.async {
                    if let ws = p.workspace { self.state.refreshBranch(ws) }
                    switch r { case .success(let s): reply(s); case .failure(let e): reply("error: " + e.message) }
                }
            }
        }
    }

    @objc func reviewLastTurn(_ s: Any?) {
        guard let ws = state.selected else { return }
        state.reviewLastTurn(ws) { r in if r.hasPrefix("error") { ws.focused.view.flash(String(r.dropFirst(7))) } }
    }
}
