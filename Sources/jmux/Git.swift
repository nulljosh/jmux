import AppKit
import SwiftTerm
import UserNotifications

/// Branch, changes and pull request of each workspace, and running git.
extension AppState {
    /// Branch + dirty flag from one `git status`, debounced per workspace (it runs at every prompt).
    func refreshBranch(_ ws: Workspace) {
        let key = ObjectIdentifier(ws)
        gitJobs[key]?.cancel()
        let dir = ws.focused.cwd
        // Weak: the job stays in gitJobs, and would keep a closed workspace and its terminals in memory.
        let job = DispatchWorkItem { [weak self, weak ws] in
            let out = Self.run("/usr/bin/git", ["-C", dir, "status", "--porcelain", "-b"]) ?? ""
            let (branch, dirty) = Self.parseStatus(out)
            // A linked worktree has its own git dir, separate from the shared one.
            let dirs = branch == nil ? [] : (Self.run("/usr/bin/git", ["-C", dir, "rev-parse", "--git-dir", "--git-common-dir", "--show-toplevel"]) ?? "")
                .split(separator: "\n").map { URL(fileURLWithPath: String($0), relativeTo: URL(fileURLWithPath: dir)).resolvingSymlinksInPath().path }
            let linked = dirs.count > 1 && dirs[0] != dirs[1]
            DispatchQueue.main.async {
                guard let self else { return }
                self.gitJobs = self.gitJobs.filter { k, _ in self.workspaces.contains { ObjectIdentifier($0) == k } }
                guard let ws else { return }
                ws.repo = dirs.count > 2 ? dirs[1] : nil; ws.repoTop = dirs.count > 2 ? dirs[2] : nil
                if ws.branch != branch || ws.dirty != dirty || ws.worktree != linked {
                    ws.branch = branch; ws.dirty = dirty; ws.worktree = linked; self.objectWillChange.send()
                }
                self.overlapsSoon(ws)
                if let b = branch { self.refreshPR(ws, dir: dir, branch: b) } else { ws.pr = nil }
            }
        }
        gitJobs[key] = job
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25, execute: job)
    }

    static func parseStatus(_ out: String) -> (String?, Bool) {
        let lines = out.split(separator: "\n", omittingEmptySubsequences: true)
        guard let head = lines.first, head.hasPrefix("## ") else { return (nil, false) }
        var b = String(head.dropFirst(3))
        if b.hasPrefix("No commits yet on ") { b = String(b.dropFirst("No commits yet on ".count)) }
        if let r = b.range(of: "...") { b = String(b[..<r.lowerBound]) }
        if let sp = b.firstIndex(of: " ") { b = String(b[..<sp]) }
        return (b.isEmpty ? nil : b, lines.count > 1)
    }

    static let gh: String? = {
        let env = ProcessInfo.processInfo.environment
        let candidates = [env["JMUX_GH"], "/opt/homebrew/bin/gh", "/usr/local/bin/gh", Home.path + "/.local/bin/gh"]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// The pull request for this branch, if `gh` is installed and signed in. Cached a minute per repo+branch.
    func refreshPR(_ ws: Workspace, dir: String, branch: String) {
        guard let gh = Self.gh, branch != "main", branch != "master" else { if ws.pr != nil { ws.pr = nil }; return }
        let key = dir + "\u{0}" + branch
        if let (at, pr) = prCache[key], Date().timeIntervalSince(at) < 60 {
            if ws.pr != pr { ws.pr = pr; objectWillChange.send() }
            return
        }
        prCache[key] = (Date(), ws.pr)
        DispatchQueue.global(qos: .utility).async { [weak ws] in
            let out = Self.run(gh, ["pr", "view", branch, "--json", "number,state,isDraft"], cwd: dir) ?? ""
            var pr: PullRequest?
            if let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
               let n = obj["number"] as? Int {
                let draft = obj["isDraft"] as? Bool ?? false
                pr = PullRequest(number: n, state: draft ? "DRAFT" : (obj["state"] as? String ?? "OPEN"))
            }
            DispatchQueue.main.async {
                self.prCache[key] = (Date(), pr)
                if let ws, ws.branch == branch, ws.pr != pr { ws.pr = pr; self.objectWillChange.send() }
            }
        }
    }

    // Avoids the Command Line Tools install prompt when git is only a shim.
    private static let hasGit = FileManager.default.fileExists(atPath: "/Applications/Xcode.app")
        || FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/git")

    /// Looking at a repo must never lock it: by default `git status` takes the index lock for a moment to save what it
    /// learned, and an agent's commit that lands in that moment fails.
    static let quietGit = ProcessInfo.processInfo.environment.merging(["GIT_OPTIONAL_LOCKS": "0"]) { $1 }

    static func run(_ exe: String, _ args: [String], cwd: String? = nil) -> String? {
        if exe == "/usr/bin/git" && !hasGit { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if exe == "/usr/bin/git" { p.environment = quietGit }
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
