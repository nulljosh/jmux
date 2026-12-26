import SwiftUI

/// Wires coding agents to jmux so panes know when an agent is working, blocked or idle.
/// Claude Code: hook entries in ~/.claude/settings.json. Codex: `notify` in ~/.codex/config.toml.
/// Edits are additive and idempotent, and the old file is kept as `<file>.jmux-backup`.
enum Hooks {
    static let events = ["UserPromptSubmit", "PostToolUse", "Notification", "Stop", "SessionEnd"]
    static let marker = "jmux claude-hook"

    static var claudePath: String {
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? Home.path + "/.claude"
        return dir + "/settings.json"
    }
    /// `codex-home = path`: opened from the Dock, jmux can't see a CODEX_HOME that a shell profile sets.
    static var codexPath: String {
        let set = ConfigFile.value("codex-home").flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return (set ?? ProcessInfo.processInfo.environment["CODEX_HOME"] ?? Home.path + "/.codex") + "/config.toml"
    }

    /// The CLI path to put in hooks: the ~/.local/bin link when there is one (it survives updates), else the bundle's copy.
    static var cli: String {
        let link = Home.path + "/.local/bin/jmux"
        if FileManager.default.isExecutableFile(atPath: link) { return "$HOME/.local/bin/jmux" }
        return Bundle.main.resourcePath.map { $0 + "/bin/jmux" } ?? "jmux"
    }

    // MARK: Claude Code

    private static func load(_ path: String) throws -> [String: Any] {
        guard let d = FileManager.default.contents(atPath: path), !d.isEmpty else { return [:] }
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw NSError(domain: "jmux", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(path) is not a JSON object"])
        }
        return o
    }

    private static func save(_ o: [String: Any], to path: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if fm.fileExists(atPath: path) {
            let bak = path + ".jmux-backup"
            try? fm.removeItem(atPath: bak)
            try fm.copyItem(atPath: path, toPath: bak)
        }
        let d = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try d.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    private static func hasJmux(_ groups: [[String: Any]]) -> Bool {
        groups.contains { g in
            (g["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String ?? "").contains(marker) }
        }
    }

    /// Events that already call jmux.
    static func claudeInstalled(path: String = claudePath) -> [String] {
        let hooks = (try? load(path))?["hooks"] as? [String: Any] ?? [:]
        return events.filter { hasJmux(hooks[$0] as? [[String: Any]] ?? []) }
    }

    /// Add the jmux hook to every event that lacks it. Returns how many were added.
    @discardableResult
    static func setupClaude(path: String = claudePath, cli: String = cli) throws -> Int {
        var o = try load(path)
        var hooks = o["hooks"] as? [String: Any] ?? [:]
        var added = 0
        for e in events {
            var groups = hooks[e] as? [[String: Any]] ?? []
            guard !hasJmux(groups) else { continue }
            groups.append(["hooks": [["type": "command", "command": "\(cli) claude-hook || true"]]])
            hooks[e] = groups
            added += 1
        }
        let wrapped = wrapStatusLine(&o, cli: cli)
        guard added > 0 || wrapped else { return 0 }
        o["hooks"] = hooks
        try save(o, to: path)
        return added
    }

    // MARK: Gemini CLI

    static let geminiEvents = ["BeforeAgent", "AfterTool", "AfterAgent", "Notification", "SessionEnd"]
    static let geminiMarker = "jmux gemini-hook"
    static var geminiPath: String { (ProcessInfo.processInfo.environment["GEMINI_CLI_HOME"] ?? Home.path) + "/.gemini/settings.json" }

    static func geminiInstalled(path: String = geminiPath) -> Bool {
        let hooks = (try? load(path))?["hooks"] as? [String: Any] ?? [:]
        return geminiEvents.allSatisfy { "\(hooks[$0] ?? "")".contains(geminiMarker) }
    }

    /// Only when Gemini CLI has been used here: jmux doesn't make settings for tools you don't have.
    @discardableResult
    static func setupGemini(path: String = geminiPath, cli: String = cli) throws -> Bool {
        guard FileManager.default.fileExists(atPath: (path as NSString).deletingLastPathComponent) else { return false }
        if geminiInstalled(path: path) { return true }
        var o = try load(path)
        var hooks = o["hooks"] as? [String: Any] ?? [:]
        for e in geminiEvents {
            var groups = hooks[e] as? [[String: Any]] ?? []
            guard !"\(groups)".contains(geminiMarker) else { continue }
            groups.append(["hooks": [["type": "command", "name": "jmux", "command": "\(cli) gemini-hook || true"]]])
            hooks[e] = groups
        }
        o["hooks"] = hooks
        try save(o, to: path)
        return true
    }

    static func removeGemini(path: String = geminiPath) throws {
        var o = try load(path)
        guard var hooks = o["hooks"] as? [String: Any], "\(hooks)".contains(geminiMarker) else { return }
        for (e, v) in hooks {
            guard let groups = v as? [[String: Any]] else { continue }
            let kept = groups.compactMap { g -> [String: Any]? in
                let all = g["hooks"] as? [[String: Any]] ?? []
                let hs = all.filter { !($0["command"] as? String ?? "").contains(geminiMarker) }
                if hs.count == all.count { return g }
                if hs.isEmpty { return nil }
                var g = g; g["hooks"] = hs; return g
            }
            if kept.isEmpty { hooks.removeValue(forKey: e) } else { hooks[e] = kept }
        }
        if hooks.isEmpty { o.removeValue(forKey: "hooks") } else { o["hooks"] = hooks }
        try save(o, to: path)
    }

    // MARK: Status line (the plan meter, 11.0)

    static let statusMarker = "jmux statusline"

    /// Claude Code's status line goes through `jmux statusline`, which tells jmux the plan's use and then
    /// runs your own status line command (after `--`) on the same input, so what you see doesn't change.
    static func wrapStatusLine(_ o: inout [String: Any], cli: String) -> Bool {
        var sl = o["statusLine"] as? [String: Any] ?? [:]
        let old = (sl["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if old.contains(statusMarker) { return false }
        sl["type"] = "command"
        sl["command"] = old.isEmpty ? "\(cli) statusline" : "\(cli) statusline -- \(old)"
        o["statusLine"] = sl
        return true
    }

    /// Back to your own status line command, or none if jmux added the only one.
    static func unwrapStatusLine(_ o: inout [String: Any]) -> Bool {
        guard var sl = o["statusLine"] as? [String: Any], let c = sl["command"] as? String, c.contains(statusMarker) else { return false }
        if let r = c.range(of: " statusline -- ") {
            sl["command"] = String(c[r.upperBound...]); o["statusLine"] = sl
        } else {
            o.removeValue(forKey: "statusLine")
        }
        return true
    }

    static func statusLineInstalled(path: String = claudePath) -> Bool {
        (((try? load(path))?["statusLine"] as? [String: Any])?["command"] as? String ?? "").contains(statusMarker)
    }

    /// Take the jmux entries out again, leaving every other hook alone.
    @discardableResult
    static func removeClaude(path: String = claudePath) throws -> Int {
        var o = try load(path)
        let unwrapped = unwrapStatusLine(&o)
        guard var hooks = o["hooks"] as? [String: Any] else {
            if unwrapped { try save(o, to: path) }
            return 0
        }
        var removed = 0
        for (e, v) in hooks {
            guard let groups = v as? [[String: Any]] else { continue }
            let kept = groups.compactMap { g -> [String: Any]? in
                let hs = (g["hooks"] as? [[String: Any]] ?? []).filter { !($0["command"] as? String ?? "").contains(marker) }
                if hs.count == (g["hooks"] as? [[String: Any]] ?? []).count { return g }
                removed += 1
                if hs.isEmpty { return nil }
                var g = g; g["hooks"] = hs; return g
            }
            if kept.isEmpty { hooks.removeValue(forKey: e) } else { hooks[e] = kept }
        }
        guard removed > 0 || unwrapped else { return 0 }
        if hooks.isEmpty { o.removeValue(forKey: "hooks") } else { o["hooks"] = hooks }
        try save(o, to: path)
        return removed
    }

    // MARK: Codex

    static func codexInstalled(path: String = codexPath) -> Bool {
        (try? String(contentsOfFile: path, encoding: .utf8))?.contains("codex-hook") == true
    }

    /// Codex runs `notify` after each turn. A top-level key has to come before any [table], so it goes first.
    /// Returns false when the file already sets its own notify (jmux won't overwrite it).
    @discardableResult
    static func setupCodex(path: String = codexPath, cli: String = cli) throws -> Bool {
        let old = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        if old.contains("codex-hook") { return true }
        if old.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("notify") }) { return false }
        let exe = cli.replacingOccurrences(of: "$HOME", with: Home.path)
        let line = "notify = [\"\(exe)\", \"codex-hook\"]  # added by jmux\n"
        let fm = FileManager.default
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if fm.fileExists(atPath: path) { try? fm.removeItem(atPath: path + ".jmux-backup"); try fm.copyItem(atPath: path, toPath: path + ".jmux-backup") }
        try (line + old).write(toFile: path, atomically: true, encoding: .utf8)
        return true
    }

    /// One line per agent, for `jmux hooks` and Settings.
    static func report(claude: String = claudePath, codex: String = codexPath) -> String {
        let c = claudeInstalled(path: claude)
        let cs = c.count == events.count ? "installed" : c.isEmpty ? "not installed" : "partly installed (\(c.joined(separator: ", ")))"
        return "claude\t\(cs)\t\(claude)\ncodex\t\(codexInstalled(path: codex) ? "installed" : "not installed")\t\(codex)"
            + "\ngemini\t\(geminiInstalled() ? "installed" : "not installed")\t\(geminiPath)"
            + "\nstatusline\t\(statusLineInstalled(path: claude) ? "installed" : "not installed")\t\(claude)"
    }
}

/// Settings → Agents: one button that wires Claude Code and Codex to jmux.
struct HooksSection: View {
    @State private var claude = Hooks.claudeInstalled().count == Hooks.events.count && Hooks.statusLineInstalled()
    @State private var codex = Hooks.codexInstalled()
    @State private var gemini = Hooks.geminiInstalled()
    @State private var error: String?

    var body: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude Code")
                    Text(claude ? "Hooks and plan meter installed" : "Not set up").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if claude {
                    Button("Remove") { run { try Hooks.removeClaude() } }
                } else {
                    Button("Set Up") { run { try Hooks.setupClaude() } }
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Codex")
                    Text(codex ? "Notify installed" : "Not set up").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !codex { Button("Set Up") { run { if try !Hooks.setupCodex() { error = "config.toml already has its own notify." } } } }
            }
            if gemini || FileManager.default.fileExists(atPath: (Hooks.geminiPath as NSString).deletingLastPathComponent) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gemini CLI")
                        Text(gemini ? "Hooks installed" : "Not set up").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if gemini { Button("Remove") { run { try Hooks.removeGemini() } } } else { Button("Set Up") { run { try Hooks.setupGemini() } } }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        } header: { Text("Agents") } footer: {
            Text("Lets panes show working, needs you and idle, and the sidebar show the plan meter. Your other hooks and your own status line stay; the old file is kept as .jmux-backup.").font(.caption)
        }
    }

    private func run(_ f: () throws -> Void) {
        do { error = nil; try f() } catch { self.error = error.localizedDescription }
        claude = Hooks.claudeInstalled().count == Hooks.events.count && Hooks.statusLineInstalled()
        codex = Hooks.codexInstalled()
        gemini = Hooks.geminiInstalled()
    }
}
