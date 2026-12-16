import Foundation

/// 65: two worktrees of one repo changing the same file, said while it's cheap to sort out and not at the merge.
struct Overlap: Equatable {
    let file: String
    let names: [String]   // the workspaces, in sidebar order
}

extension AppState {
    /// Every file a checkout has changed since it left main: committed, uncommitted and new ones.
    static func changedFiles(_ dir: String, branch: String) -> Set<String> {
        func git(_ a: [String]) -> String { run("/usr/bin/git", ["-C", dir] + a) ?? "" }
        // On main itself only uncommitted work counts: the rest is what the others started from.
        var base = "HEAD"
        if branch != "main", branch != "master" {
            let refs = git(["for-each-ref", "--format=%(refname)", "refs/remotes/origin/HEAD", "refs/remotes/origin/main", "refs/remotes/origin/master",
                            "refs/heads/main", "refs/heads/master"]).split(separator: "\n").map(String.init)
            // With several, git takes the point nearest to HEAD, so a local main that's ahead of origin's is the one that counts.
            let b = refs.isEmpty ? "" : git(["merge-base", "HEAD"] + refs).trimmingCharacters(in: .whitespacesAndNewlines)
            if !b.isEmpty { base = b }
        }
        // From the top of the checkout, or ls-files would name files from the folder the pane is in.
        let top = git(["rev-parse", "--show-toplevel"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !top.isEmpty else { return [] }
        let changed = (run("/usr/bin/git", ["-C", top, "diff", "--name-only", "-z", base]) ?? "")
            + (run("/usr/bin/git", ["-C", top, "ls-files", "-o", "--exclude-standard", "-z"]) ?? "")
        return Set(changed.split(separator: "\0").map(String.init))
    }

    /// Looks at every checkout of `repo` (or of every repo) that has a workspace, in the background.
    func findOverlaps(repo: String? = nil, then: (([Overlap]) -> Void)? = nil) {
        // One per checkout: two workspaces in the same folder share its files on purpose.
        var seen = Set<String>(), places: [(ws: Workspace, repo: String, dir: String, branch: String)] = []
        for ws in workspaces {
            guard let r = ws.repo, let top = ws.repoTop, let b = ws.branch, repo == nil || r == repo, seen.insert(top).inserted else { continue }
            places.append((ws, r, top, b))
        }
        let groups = Dictionary(grouping: places, by: \.repo)
        let busy = groups.values.filter { $0.count > 1 }.flatMap { $0 }
        DispatchQueue.global(qos: .utility).async {
            let files = busy.map { (place: $0, files: Self.changedFiles($0.dir, branch: $0.branch)) }
            DispatchQueue.main.async {
                var found: [Overlap] = [], mine: [ObjectIdentifier: [String]] = [:]
                for r in groups.keys.sorted() {
                    var who: [String: [Workspace]] = [:]
                    for f in files where f.place.repo == r { for x in f.files { who[x, default: []].append(f.place.ws) } }
                    for (file, list) in who.sorted(by: { $0.key < $1.key }) where list.count > 1 {
                        found.append(Overlap(file: file, names: list.map(\.displayName)))
                        for ws in list {
                            mine[ObjectIdentifier(ws), default: []].append("\(file), also in \(list.filter { $0 !== ws }.map(\.displayName).joined(separator: " and "))")
                        }
                    }
                }
                for p in places where p.ws.overlaps != mine[ObjectIdentifier(p.ws)] ?? [] { p.ws.overlaps = mine[ObjectIdentifier(p.ws)] ?? [] }
                let known = Set(self.overlaps.map { $0.file + "\t" + $0.names.joined(separator: "\t") })
                for o in found where !known.contains(o.file + "\t" + o.names.joined(separator: "\t")) {
                    self.emit("overlap", detail: "\(o.file) · \(o.names.joined(separator: ", "))")
                }
                // A look at one repo leaves the others' as they were.
                let names = Set(places.map(\.ws.displayName))
                self.overlaps = repo == nil ? found : self.overlaps.filter { !$0.names.contains(where: names.contains) } + found
                then?(found)
            }
        }
    }

    /// After a prompt or an agent's turn, once things have settled: only if another checkout of this repo is open.
    func overlapsSoon(_ ws: Workspace) {
        guard let r = ws.repo, workspaces.contains(where: { $0 !== ws && $0.repo == r && $0.repoTop != ws.repoTop }) else {
            if !ws.overlaps.isEmpty { ws.overlaps = [] }
            return
        }
        overlapJobs[r]?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.findOverlaps(repo: r) }
        overlapJobs[r] = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: job)
    }
}
