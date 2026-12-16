import AppKit
import SwiftTerm
import UserNotifications

/// Workspace names from prompts, prompt marks, and where a clicked link goes.
extension AppState {
    // MARK: auto names

    /// Name a workspace from the first prompt its agent gets, unless it has a name already.
    /// `auto-name-command` in the config (prompt on stdin, title on stdout) replaces the built-in guess;
    /// `auto-name = off` turns it off.
    func autoName(_ ws: Workspace, from prompt: String) {
        guard ws.customName == nil, ws.autoName == nil, ConfigFile.value("auto-name") != "off" else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        ws.autoName = Self.guessTitle(text)   // right away; a command may refine it below
        ws.objectWillChange.send(); objectWillChange.send(); save()
        guard let cmd = ConfigFile.value("auto-name-command"), !cmd.isEmpty else { return }
        DispatchQueue.global().async { [weak self, weak ws] in
            let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/zsh"); t.arguments = ["-lc", cmd]
            let inp = Pipe(), out = Pipe(); t.standardInput = inp; t.standardOutput = out; t.standardError = FileHandle.nullDevice
            guard (try? t.run()) != nil else { return }
            inp.fileHandleForWriting.write(text.data(using: .utf8) ?? Data()); try? inp.fileHandleForWriting.close()
            let data = out.fileHandleForReading.readDataToEndOfFile(); t.waitUntilExit()
            let line = String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)?
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'.`*#"))) ?? ""
            guard !line.isEmpty, line.count <= 48 else { return }
            DispatchQueue.main.async {
                guard let self, let ws, ws.customName == nil else { return }
                ws.autoName = line; ws.objectWillChange.send(); self.objectWillChange.send(); self.save()
            }
        }
    }

    /// "Can you please fix the failing login tests in auth" → "Fix failing login tests".
    static func guessTitle(_ prompt: String) -> String {
        var s = prompt.components(separatedBy: CharacterSet(charactersIn: ".?!\n")).first ?? prompt
        s = s.lowercased()
        for lead in ["could you please ", "can you please ", "could you ", "can you ", "would you ", "please ", "i want you to ",
                     "i need you to ", "i'd like you to ", "help me ", "let's ", "lets ", "go ahead and ", "now "] where s.hasPrefix(lead) {
            s = String(s.dropFirst(lead.count))
        }
        let stop: Set<String> = ["the", "a", "an", "to", "of", "in", "on", "for", "and", "with", "my", "our", "this", "that", "it",
                                 "is", "are", "be", "so", "we", "i", "you", "me", "some", "all", "from", "into", "at", "by", "just"]
        let words = s.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./#")).inverted)
            .filter { !$0.isEmpty && !stop.contains($0) }
        let title = words.prefix(4).joined(separator: " ")
        guard let f = title.first else { return "" }
        return f.uppercased() + title.dropFirst()
    }

    // MARK: prompt marks

    func addMark(_ p: Pane) {
        guard p.url == nil else { return }
        let t = p.view.term.getTerminal()
        let r = t.buffer.totalLinesTrimmed + t.buffer.yDisp + t.getCursorLocation().y
        if p.marks.last != r { p.marks.append(r) }
        if p.marks.count > 1000 { p.marks.removeFirst(p.marks.count - 1000) }
    }

    /// Scroll the focused pane so the previous (-1) or next (+1) mark sits at the top; past the last, back to the bottom.
    func jumpMark(_ d: Int) {
        guard let p = selected?.focused, p.url == nil else { return }
        let tv = p.view.term, t = tv.getTerminal()
        let trimmed = t.buffer.totalLinesTrimmed
        let top = trimmed + t.getTopVisibleRow()
        let live = p.marks.filter { $0 >= trimmed }
        if d < 0, let m = live.last(where: { $0 < top }) { tv.scrollTo(row: m - trimmed); return }
        if d > 0, let m = live.first(where: { $0 > top }) { tv.scrollTo(row: m - trimmed); return }
        if d > 0 { tv.scrollTo(row: Int.max / 2) }
    }

    /// ⌘K: drop the scrollback and let the shell redraw its prompt at the top.
    func clearScrollback() {
        guard let p = selected?.focused, p.url == nil else { return }
        p.view.term.getTerminal().clearScrollback()
        p.marks.removeAll()
        p.view.term.send([0x0c])
    }

    /// Where a ⌘-clicked link goes: localhost pages into a browser pane, other URLs to the browser,
    /// files (with :line) to `editor` from the config or their default app, folders to Finder.
    /// Returns what it did, for QA; under QA nothing outside jmux is opened.
    @discardableResult
    func openLink(_ link: String, from p: Pane) -> String {
        let s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("://") || s.hasPrefix("mailto:") {
            guard let u = URL(string: s) else { return "error: bad url" }
            if let h = u.host, ["localhost", "127.0.0.1", "0.0.0.0", "[::1]"].contains(h), u.scheme?.hasPrefix("http") == true {
                if let ws = p.workspace { select(ws); ws.focused = p }
                openBrowser(u)
                return "browser \(u.absoluteString)"
            }
            if !Self.qa { NSWorkspace.shared.open(u) }
            return "url \(u.absoluteString)"
        }
        // path[:line[:col]]
        var path = s, line: Int?
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count >= 2, let l = Int(parts[1]) { path = parts[0]; line = l }
        if path.hasPrefix("~") { path = (path as NSString).expandingTildeInPath }
        if !path.hasPrefix("/") { path = (p.cwd as NSString).appendingPathComponent(path) }
        path = (path as NSString).standardizingPath
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir) else { return "missing \(path)" }
        if dir.boolValue {
            if !Self.qa { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            return "folder \(path)"
        }
        // Markdown and images open in a preview pane (`preview = off` sends them to the editor too).
        let ext = (path as NSString).pathExtension.lowercased()
        if line == nil, ConfigFile.value("preview") != "off", Preview.markdownExts.contains(ext) || Preview.imageExts.contains(ext) {
            if let ws = p.workspace { select(ws); ws.focused = p }
            openPreview(path)
            return "preview \(path)"
        }
        if let ed = ConfigFile.value("editor"), !ed.isEmpty {
            let cmd = ed.replacingOccurrences(of: "{file}", with: "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'")
                        .replacingOccurrences(of: "{line}", with: String(line ?? 1))
            let full = ed.contains("{file}") ? cmd : cmd + " '" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            if !Self.qa {
                let t = Process(); t.executableURL = URL(fileURLWithPath: "/bin/zsh"); t.arguments = ["-lc", full]
                try? t.run()
            }
            return "editor \(full)"
        }
        if !Self.qa { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        return "file \(path)" + (line.map { ":\($0)" } ?? "")
    }
}
