import Foundation

/// Workspaces on other machines. `jmux ssh <host>` (or "SSH to <host>" in the palette) opens a workspace whose
/// shell runs on the host, with jmux's socket forwarded there and the jmux CLI copied over, so an agent's hooks on
/// that machine (`jmux claude-hook`, `jmux agent`, `jmux notify`) reach this pane as if it ran here.
extension AppState {
    /// Your ssh config's hosts (no wildcards) and the ones you've opened from jmux, most recent first.
    func sshHosts() -> [String] {
        var seen = Set<String>()
        return (recentHosts() + configHosts()).filter { seen.insert($0).inserted }
    }

    func configHosts() -> [String] {
        let path = ProcessInfo.processInfo.environment["JMUX_SSH_CONFIG"] ?? Home.path + "/.ssh/config"
        guard let text = try? String(contentsOfFile: path) else { return [] }
        return text.split(separator: "\n").flatMap { line -> [String] in
            let parts = line.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.first?.lowercased() == "host" else { return [] }
            return parts.dropFirst().map(String.init).filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
        }
    }

    private var hostsFile: URL { supportDir.appendingPathComponent("hosts") }

    func recentHosts() -> [String] {
        ((try? String(contentsOf: hostsFile)) ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func remember(host: String) {
        let list = ([host] + recentHosts().filter { $0 != host }).prefix(12)
        try? (list.joined(separator: "\n") + "\n").write(to: hostsFile, atomically: true, encoding: .utf8)
    }

    /// A new workspace named after the host, its shell on the host. `command` runs there instead of a login shell.
    @discardableResult
    func openSSH(host: String, command: String? = nil) -> Result<Workspace, Failure> {
        guard !host.isEmpty, !host.hasPrefix("-"), host.allSatisfy({ !$0.isWhitespace && $0 != "'" }) else {
            return .failure(Failure(message: "not a host: \(host)"))
        }
        let ws = newWorkspace(cwd: Home.path, name: host)
        let p = ws.focused
        guard let script = sshScript(for: p, host: host, command: command) else { return .failure(Failure(message: "couldn't write the ssh script")) }
        p.view.term.send(txt: "sh " + Self.shq(script) + "\r")
        remember(host: host)
        return .success(ws)
    }

    /// What a host may say, and where in the line its pane id sits. A host is not this Mac: nothing that runs,
    /// types, reads or saves a command.
    static let fromHost = ["agent": 2, "notify": 3, "status": 2, "progress": 2, "log": 2, "inbox-take": 1]
    var sshSocketPath: String { supportDir.appendingPathComponent("ssh.sock").path }

    /// Only for panes `jmux ssh` opened (each has a script here).
    func allowsFromHost(_ f: [String]) -> Bool {
        if f == ["ping"] { return true }
        guard let i = f.first.flatMap({ Self.fromHost[$0] }), f.count > i, let id = UUID(uuidString: f[i]) else { return false }
        return FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("ssh/\(id.uuidString).sh").path)
    }

    /// The script a pane runs to reach the host. A file rather than a typed line, so it works the same under any shell.
    private func sshScript(for p: Pane, host: String, command: String?) -> String? {
        let dir = supportDir.appendingPathComponent("ssh")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cli = Bundle.main.resourceURL?.appendingPathComponent("bin/jmux").path ?? ""
        let ssh = ProcessInfo.processInfo.environment["JMUX_SSH"] ?? "ssh"
        let remoteSock = "/tmp/jmux-\(p.id.uuidString.prefix(8).lowercased()).sock"
        let run = command.map { "exec ${SHELL:-/bin/sh} -lc " + Self.shq($0) } ?? "exec ${SHELL:-/bin/sh} -l"
        let session = "JMUX_SOCKET=\(remoteSock) JMUX_PANE_ID=\(p.id.uuidString) JMUX_WORKSPACE_ID=\(p.workspace?.id.uuidString ?? "") "
            + "TERM_PROGRAM=jmux PATH=\"$HOME/.local/bin:$PATH\" " + run
        // Step 1 copies the CLI to ~/.local/bin/jmux (unless a different jmux lives there) and clears a stale socket.
        let install = "rm -f \(remoteSock); mkdir -p ~/.local/bin; f=~/.local/bin/jmux; "
            + "if [ ! -e \"$f\" ] || grep -q '^# jmux CLI' \"$f\"; then cat > \"$f.tmp\" && chmod +x \"$f.tmp\" && mv \"$f.tmp\" \"$f\"; else cat >/dev/null; fi; "
            + "grep -qs 'jmux claude-hook' ~/.claude/settings.json || echo 'jmux: run \"jmux hooks setup\" here once so its agents show in jmux.' >&2"
        let text = """
        #!/bin/sh
        # jmux ssh \(host): this pane's shell on \(host), with jmux's socket forwarded so agent hooks there reach jmux.
        opts="-o ControlMaster=auto -o ControlPath=/tmp/jmux-ssh-$(id -u)-%C -o ControlPersist=30"
        \(Self.shq(ssh)) $opts \(Self.shq(host)) \(Self.shq(install)) < \(Self.shq(cli)) \\
          || echo "jmux: couldn't copy the jmux CLI to \(host), so its agents won't show here." >&2
        exec \(Self.shq(ssh)) $opts -R \(Self.shq(remoteSock + ":" + sshSocketPath)) -t \(Self.shq(host)) \(Self.shq(session))

        """
        let url = dir.appendingPathComponent("\(p.id.uuidString).sh")
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url.path
    }

}
