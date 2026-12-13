import Foundation

/// Agents that don't report to jmux (OpenCode, Aider, Amp…) still show working and idle: jmux knows the command a
/// pane runs, and an agent that prints is working while one that has gone quiet is waiting for you.
/// An agent whose hooks do report always wins; this never touches its state.
extension AppState {
    static let knownAgents = ["opencode", "aider", "amp", "goose", "crush", "cursor-agent", "droid", "qwen", "copilot", "auggie", "kiro-cli", "cline", "plandex", "openhands"]

    /// `detect-agents = opencode, my-agent` replaces the list; `detect-agents = false` turns this off.
    static var detectable: [String] {
        guard let v = ConfigFile.value("detect-agents") else { return knownAgents }
        if v == "false" || v == "off" { return [] }
        return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The agent a command line starts, if it's one jmux watches: the program's own name, past `VAR=x`, env, npx and friends.
    static func agentName(in command: String, known: [String]) -> String? {
        for w in command.split(separator: " ").prefix(5) {
            let name = (String(w) as NSString).lastPathComponent
            if known.contains(name) { return name }
            if name.contains("=") || name.hasPrefix("-") || ["env", "npx", "bunx", "uvx", "pnpm", "dlx", "exec", "command", "sudo", "caffeinate"].contains(name) { continue }
            return nil
        }
        return nil
    }

    /// The pane's command changed (shell integration reports it as the title; empty means back at the prompt).
    func detectAgent(_ p: Pane, command: String) {
        guard let name = Self.agentName(in: command, known: Self.detectable) else {
            // Agents retitle the window while they run; only the prompt coming back ends the watch.
            if command.isEmpty { p.detected = nil; p.detectTimer?.invalidate(); p.detectTimer = nil }
            return
        }
        guard p.agent == nil, p.detected == nil else { return }
        p.detected = name
        p.lastOutput = Date()
        p.outputBytes = 0
        setAgent(.idle, pane: p)
        p.detectTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self, weak p] t in
            guard let self, let p, p.detected != nil, p.workspace != nil else { return t.invalidate() }
            self.detectTick(p)
        }
    }

    /// Typing echoes a few bytes at a time and a cursor blinks; a working agent redraws its spinner or streams text.
    /// ponytail: a byte threshold over a second of output; read the screen for a prompt if an agent fools it.
    func detectTick(_ p: Pane, now: Date = Date()) {
        let quiet = now.timeIntervalSince(p.lastOutput ?? .distantPast)
        if p.agent == .idle {
            if p.outputBytes > 400, now.timeIntervalSince(p.lastTyped ?? .distantPast) > 0.6 { setAgent(.working, pane: p) }
            p.outputBytes = 0
        } else if p.agent == .working, quiet >= Self.detectQuiet {
            p.outputBytes = 0
            setAgent(.idle, pane: p)
            notify(pane: p, title: p.detected?.capitalized ?? "Agent", body: "Finished, or waiting for you")
        }
    }

    static let detectQuiet = Double(ProcessInfo.processInfo.environment["JMUX_DETECT_QUIET"] ?? "") ?? 4
}
