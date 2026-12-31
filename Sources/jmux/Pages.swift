import AppKit
import SwiftTerm
import UserNotifications

/// Pages jmux makes itself, in a pane: file previews and reviews.
extension AppState {
    // MARK: preview

    /// Markdown rendered, an image shown, or any text file with line numbers, in a pane beside this one.
    /// It refreshes itself when the file changes.
    @discardableResult
    func openPreview(_ path: String, in ws: Workspace? = nil) -> Pane? {
        guard let ws = ws ?? selected else { return nil }
        let path = (path as NSString).standardizingPath
        let folder = supportDir.appendingPathComponent("preview")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var h: UInt64 = 14695981039346656037
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let url = folder.appendingPathComponent(String(h, radix: 36) + ".html")
        try? Preview.html(for: path).write(to: url, atomically: true, encoding: .utf8)
        previews[url] = (path, Self.mtime(path))
        if selected !== ws { select(ws) }
        openBrowser(url)
        if previewTimer == nil {
            previewTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.refreshPreviews() }
        }
        return ws.panes.first { $0.url == url }
    }

    /// A click in the files pane: a folder opens in place, a file opens in a preview beside it.
    func openFromFiles(_ path: String, in p: Pane) {
        var dir: ObjCBool = false
        guard let url = p.url, previews[url] != nil, FileManager.default.fileExists(atPath: path, isDirectory: &dir) else { return }
        guard dir.boolValue else { openPreview(path, in: p.workspace); return }
        previews[url] = (path, Self.mtime(path))
        try? Preview.html(for: path).write(to: url, atomically: true, encoding: .utf8)
        p.view.browser?.reload()
    }

    static func mtime(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private func refreshPreviews() {
        let open = Dictionary(workspaces.flatMap(\.panes).compactMap { p in p.url.map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        for (url, src) in previews {
            guard let p = open[url] else { previews[url] = nil; continue }
            let m = Self.mtime(src.path)
            guard m != src.mtime else { continue }
            previews[url] = (src.path, m)
            try? Preview.html(for: src.path).write(to: url, atomically: true, encoding: .utf8)
            p.view.browser?.reload()
        }
        if previews.isEmpty { previewTimer?.invalidate(); previewTimer = nil }
    }

    // MARK: review

    /// ⌥⌘D: the workspace's uncommitted changes as a page beside it. Running it again refreshes the page.
    @discardableResult
    func openReview(_ ws: Workspace? = nil, scope: Review.Scope = .uncommitted) -> Pane? {
        guard let ws = ws ?? selected else { return nil }
        let dir = ws.panes.first(where: { $0.url == nil })?.cwd ?? ws.focused.cwd
        guard let files = Review.files(in: dir, scope: scope) else { return nil }
        let html: String
        switch scope {
        case .uncommitted: html = Review.html(files, title: ws.displayName)
        case .staged: html = Review.html(files, title: ws.displayName + " · staged", empty: "Nothing staged.")
        case .branch(let b): html = Review.html(files, title: ws.displayName + " · since " + b, empty: "No changes since \(b).")
        }
        return showReview(html, in: ws)
    }

    /// Show a review page in the workspace's review pane, opening it if it isn't there.
    func showReview(_ html: String, in ws: Workspace) -> Pane? {
        let folder = supportDir.appendingPathComponent("review")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(ws.id.uuidString).html")
        try? html.write(to: url, atomically: true, encoding: .utf8)
        if selected !== ws { select(ws) }
        openBrowser(url)
        return ws.panes.first { $0.url == url }
    }

    /// A message from one of jmux's own pages.
    func handleScript(_ body: [String: Any], from p: Pane) {
        if body["type"] as? String == "sim", let a = body["action"] as? String, let u = simUDID(p) { return simAction(a, udid: u, from: p, body: body) }
        if body["type"] as? String == "files", let path = body["path"] as? String { return openFromFiles(path, in: p) }
        // Comments are typed into an agent, so only jmux's own review pages may send them. By folder, not by
        // workspace id: ids change at every launch and a restored page keeps its old name.
        let real = { (u: String) in URL(fileURLWithPath: u).resolvingSymlinksInPath().path }
        guard body["type"] as? String == "review", let ws = p.workspace,
              real(body["from"] as? String ?? "").hasPrefix(real(supportDir.appendingPathComponent("review").path) + "/"),
              let list = body["comments"] as? [[String: Any]] else { return }
        let comments = list.compactMap { c -> (ref: String, text: String)? in
            guard let r = c["ref"] as? String, let t = c["text"] as? String, !t.isEmpty else { return nil }
            return (r, t)
        }
        guard !comments.isEmpty, let to = ws.agentPanes.first ?? ws.panes.first(where: { $0.url == nil }) else { return }
        let state = message(Review.message(comments), to: to, from: "review")
        p.view.browser?.evaluateJavaScript("sent('\(state.rawValue)')")
    }
}
