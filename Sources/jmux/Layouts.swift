import Foundation

/// Saved layouts (45.0): a workspace's splits, sizes, tabs, folders and web pages under a name, to open again later
/// or over another folder. One JSON file each in ~/.config/jmux/layouts, so they can live with your dotfiles.
enum Layouts {
    static var dir: String { (ConfigFile.path as NSString).deletingLastPathComponent + "/layouts" }

    private static func file(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !n.hasPrefix("."), !n.contains("/") else { return nil }
        return dir + "/" + n + ".json"
    }

    static func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    /// The folder's real path: shells disagree on whether /tmp/x is /tmp/x or /private/tmp/x, and links do the same at home.
    private static func real(_ path: String) -> String {
        guard let r = realpath(path, nil) else { return path }
        defer { free(r) }
        return String(cString: r)
    }

    /// Folders inside `base` (a real path) are kept relative to it, so the layout opens over any other folder.
    private static func pack(_ d: [String: Any], base: String) -> [String: Any] {
        if let cwd = d["cwd"] as? String {
            // Nothing of the session itself: no agent, no text, no shell to reattach.
            let at = real(cwd)
            var o: [String: Any] = ["cwd": at == base ? "." : at.hasPrefix(base + "/") ? "./" + at.dropFirst(base.count + 1) : cwd]
            if let u = d["url"] { o["url"] = u }
            return o
        }
        return mapKids(d) { pack($0, base: base) }
    }

    private static func unpack(_ d: [String: Any], base: String) -> [String: Any] {
        if let cwd = d["cwd"] as? String {
            var o = d
            let full = cwd == "." ? base : cwd.hasPrefix("./") ? base + "/" + cwd.dropFirst(2) : cwd
            // A folder the other project doesn't have: start at its top rather than at home.
            o["cwd"] = FileManager.default.fileExists(atPath: full) ? full : base
            return o
        }
        return mapKids(d) { unpack($0, base: base) }
    }

    private static func mapKids(_ d: [String: Any], _ f: ([String: Any]) -> [String: Any]) -> [String: Any] {
        var o = d
        for k in ["children", "tabs"] { if let kids = d[k] as? [[String: Any]] { o[k] = kids.map(f) } }
        return o
    }

    static func save(_ name: String, _ ws: Workspace) -> String {
        guard let f = file(name) else { return "error: a layout name can't be empty, start with a dot or have a slash" }
        let base = ws.panes[0].cwd
        let obj: [String: Any] = ["version": 1, "folder": base, "layout": pack(ws.root.dict(), base: real(base))]
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: f), options: .atomic)
        } catch { return "error: couldn't save the layout: \(error.localizedDescription)" }
        return "saved \(name): \(ws.panes.count) pane\(ws.panes.count == 1 ? "" : "s")"
    }

    static func open(_ name: String, over folder: String?, in state: AppState) -> String {
        guard let f = file(name), let data = FileManager.default.contents(atPath: f) else {
            let have = names()
            return "error: no layout called \(name)" + (have.isEmpty ? " (save one with jmux layout save <name>)" : " (saved: \(have.joined(separator: ", ")))")
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let l = obj["layout"] as? [String: Any] else {
            return "error: \(f) isn't a layout"
        }
        let base = folder ?? obj["folder"] as? String ?? Home.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base, isDirectory: &isDir), isDir.boolValue else { return "error: no such folder: \(base)" }
        guard let root = Node.from(unpack(l, base: base)) else { return "error: \(f) has no panes" }
        return state.newWorkspace(cwd: base, name: name, root: root).id.uuidString
    }

    static func remove(_ name: String) -> String {
        guard let f = file(name), FileManager.default.fileExists(atPath: f) else { return "error: no layout called \(name)" }
        do { try FileManager.default.removeItem(atPath: f) } catch { return "error: \(error.localizedDescription)" }
        return "removed \(name)"
    }
}
