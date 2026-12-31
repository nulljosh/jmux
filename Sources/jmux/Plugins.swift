import AppKit
import SwiftUI

/// 15.0: plugins. Small scripts in ~/.config/jmux/plugins add to the sidebar. The file name says how often it
/// runs (`todo.30s.sh`, `ci.2m.sh`, as in xbar); it runs once per workspace, in that workspace's folder.
/// Its first line becomes a badge on the row; lines after `---` become actions, in the row's menu and the palette:
///
///     3 todos | color=orange
///     ---
///     List them | send=git grep -n TODO
///     Open CI | href=https://github.com/me/app/actions
///     Re-run checks | run=gh run rerun --failed
struct PluginItem: Equatable {
    enum Action: Equatable { case run(String), send(String), href(String) }
    let title: String
    let action: Action?
}

struct PluginBadge: Equatable {
    let plugin: String
    let text: String
    let color: String?
    let help: String?
    let items: [PluginItem]
}

final class PluginHost {
    struct Plugin: Equatable {
        let name: String
        let path: String
        let every: TimeInterval
        var shell: Bool   // not executable: run with /bin/sh
    }
    struct Record { var at = Date.distantPast; var ms = 0; var error: String?; var running = false; var next = Date.distantPast }

    private(set) var plugins: [Plugin] = []
    var records: [String: Record] = [:]   // "plugin|workspace id"
    private var dirStamp: [Date]?
    private var waiters: [(Set<String>, () -> Void)] = []

    static var dir: String { (ConfigFile.path as NSString).deletingLastPathComponent + "/plugins" }
    static var timeout: TimeInterval { ConfigFile.value("plugin-timeout").flatMap(Double.init) ?? 10 }

    /// `todo.30s.sh` → every 30 s; `ci.2m.py` → 2 min; no interval → once a minute. Never faster than a second.
    static func every(_ file: String) -> TimeInterval {
        let parts = file.split(separator: ".")
        guard parts.count >= 2 else { return 60 }
        for p in parts.dropFirst() {
            guard let unit = p.last, "smh".contains(unit), let n = Double(p.dropLast()) else { continue }
            return max(1, n * (unit == "s" ? 1 : unit == "m" ? 60 : 3600))
        }
        return 60
    }

    /// Re-read the folder when it changes.
    func scan(force: Bool = false) -> Bool {
        let fm = FileManager.default
        // Yours, and the installed packs' (installing one changes the packs folder).
        let stamp = [Self.dir, Pack.root].compactMap { (try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date }
        guard force || stamp != dirStamp else { return false }
        dirStamp = stamp
        let files = ([Self.dir] + Pack.folders("plugins")).flatMap { d in ((try? fm.contentsOfDirectory(atPath: d)) ?? []).sorted().map { (d, $0) } }
        var taken = Set<String>()   // two with one name: yours is the one that runs
        let found: [Plugin] = files.compactMap { d, f in
            guard !f.hasPrefix("."), !f.hasSuffix("~") else { return nil }
            let path = d + "/" + f
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &dir), !dir.boolValue else { return nil }
            let exec = fm.isExecutableFile(atPath: path)
            guard exec || f.hasSuffix(".sh") else { return nil }
            let name = String(f.split(separator: ".").first ?? Substring(f))
            guard d == Self.dir || !taken.contains(name) else { return nil }
            taken.insert(name)
            return Plugin(name: name, path: path, every: Self.every(f), shell: !exec)
        }
        guard found != plugins else { return false }
        plugins = found
        let names = Set(found.map(\.name))
        records = records.filter { names.contains(String($0.key.split(separator: "|").first ?? "")) }
        return true
    }

    /// What a plugin printed: the badge line and its actions.
    static func parse(_ out: String, plugin: String) -> PluginBadge? {
        let lines = out.components(separatedBy: "\n")
        guard let first = lines.first else { return nil }
        let (text, p) = split(first)
        var items: [PluginItem] = []
        if let sep = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for l in lines[(sep + 1)...] where !l.trimmingCharacters(in: .whitespaces).isEmpty {
                let (t, q) = split(l)
                let action: PluginItem.Action? = q["run"].map { .run($0) } ?? q["send"].map { .send($0) } ?? q["href"].map { .href($0) }
                items.append(PluginItem(title: t, action: action))
            }
        }
        if text.isEmpty && items.isEmpty { return nil }
        return PluginBadge(plugin: plugin, text: text, color: p["color"], help: p["help"], items: items)
    }

    /// "text | color=red run=make test" → ("text", ["color": "red", "run": "make test"]).
    private static func split(_ line: String) -> (String, [String: String]) {
        guard let bar = line.range(of: " | ") else { return (line.trimmingCharacters(in: .whitespaces), [:]) }
        let text = line[..<bar.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = String(line[bar.upperBound...])
        let keys = ["color", "help", "run", "send", "href"]
        var marks: [(String, Range<String.Index>)] = []
        for k in keys {
            var from = rest.startIndex
            while let r = rest.range(of: k + "=", range: from..<rest.endIndex) {
                if r.lowerBound == rest.startIndex || rest[rest.index(before: r.lowerBound)] == " " { marks.append((k, r)); break }
                from = r.upperBound
            }
        }
        marks.sort { $0.1.lowerBound < $1.1.lowerBound }
        var out: [String: String] = [:]
        for (i, m) in marks.enumerated() {
            let end = i + 1 < marks.count ? marks[i + 1].1.lowerBound : rest.endIndex
            out[m.0] = rest[m.1.upperBound..<end].trimmingCharacters(in: .whitespaces)
        }
        return (text, out)
    }

    /// Run one plugin for one workspace, off the main thread; `done` gets (stdout, error, ms) on main.
    static func run(_ p: Plugin, cwd: String, env: [String: String], done: @escaping (String, String?, Int) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let t0 = Date()
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: p.shell ? "/bin/sh" : p.path)
            proc.arguments = p.shell ? [p.path] : []
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
            proc.environment = env
            let out = Pipe(), err = Pipe()
            proc.standardOutput = out; proc.standardError = err; proc.standardInput = FileHandle.nullDevice
            var timedOut = false
            do { try proc.run() } catch {
                return DispatchQueue.main.async { done("", "can't run: \(error.localizedDescription)", 0) }
            }
            let limit = Self.timeout
            let killer = DispatchWorkItem {
                guard proc.isRunning else { return }
                timedOut = true; proc.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if proc.isRunning { kill(proc.processIdentifier, SIGKILL) } }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
            // Both pipes are read as they fill, so a chatty plugin can't stall, and only what's used is kept.
            let lock = NSLock(), ended = DispatchSemaphore(value: 0) // not a DispatchGroup: letting one go before it empties crashes
            var data = Data(), edata = Data()
            func drain(_ pipe: Pipe, _ keep: @escaping (Data) -> Void) {
                pipe.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    guard !d.isEmpty else { h.readabilityHandler = nil; ended.signal(); return }
                    lock.lock(); keep(d); lock.unlock()
                }
            }
            drain(out) { if data.count < 65536 { data.append($0) } }
            drain(err) { edata = Data((edata + $0).suffix(2048)) }
            proc.waitUntilExit()
            killer.cancel()
            // Something it left running in the background can hold the pipes open for good: don't wait for that.
            let until = DispatchTime.now() + 0.5
            if ended.wait(timeout: until) == .timedOut || ended.wait(timeout: until) == .timedOut {
                out.fileHandleForReading.readabilityHandler = nil; err.fileHandleForReading.readabilityHandler = nil
            }
            lock.lock(); defer { lock.unlock() }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let text = String(decoding: data.prefix(65536), as: UTF8.self)
            var error: String?
            if timedOut { error = "timed out after \(Int(limit))s" }
            else if proc.terminationStatus != 0 {
                let last = String(decoding: edata.suffix(2048), as: UTF8.self).split(separator: "\n").last.map(String.init)
                error = last ?? "exited \(proc.terminationStatus)"
            }
            DispatchQueue.main.async { done(text, error, ms) }
        }
    }

    func waitFor(_ keys: Set<String>, _ done: @escaping () -> Void) {
        if keys.allSatisfy({ records[$0]?.running != true }) { return done() }
        waiters.append((keys, done))
    }

    func finished() {
        let ready = waiters.filter { w in w.0.allSatisfy { records[$0]?.running != true } }
        waiters.removeAll { w in w.0.allSatisfy { records[$0]?.running != true } }
        ready.forEach { $0.1() }
    }
}

extension AppState {
    func startPlugins() {
        _ = plugins.scan(force: true)
        pluginTimer?.invalidate()
        pluginTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.pluginTick() }
        pluginTick()
    }

    /// Once a second: pick up new or removed plugins, and run what's due.
    func pluginTick() {
        if plugins.scan() {
            let names = Set(plugins.plugins.map(\.name))
            for ws in workspaces where ws.plugins.contains(where: { !names.contains($0.plugin) }) {
                ws.plugins.removeAll { !names.contains($0.plugin) }
            }
        }
        let now = Date()
        for p in plugins.plugins {
            for ws in workspaces {
                let key = "\(p.name)|\(ws.id.uuidString)"
                let r = plugins.records[key] ?? .init()
                guard !r.running, now >= r.next else { continue }
                runPlugin(p, ws)
            }
        }
        // Closed workspaces' records go.
        let ids = Set(workspaces.map(\.id.uuidString))
        plugins.records = plugins.records.filter { k, v in v.running || ids.contains(String(k.split(separator: "|").last ?? "")) }
    }

    private func runPlugin(_ p: PluginHost.Plugin, _ ws: Workspace) {
        let key = "\(p.name)|\(ws.id.uuidString)"
        let cwd = ws.focused.cwd
        var isDir: ObjCBool = false
        // Only where the folder is on this Mac (not an ssh workspace's remote path).
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            plugins.records[key, default: .init()].next = Date().addingTimeInterval(p.every)
            return
        }
        plugins.records[key, default: .init()].running = true
        PluginHost.run(p, cwd: cwd, env: pluginEnv(ws)) { [weak self, weak ws] out, error, ms in
            guard let self else { return }
            var r = self.plugins.records[key] ?? .init()
            r.running = false; r.at = Date(); r.ms = ms; r.error = error; r.next = Date().addingTimeInterval(p.every)
            self.plugins.records[key] = r
            if let ws, self.plugins.plugins.contains(where: { $0.name == p.name }) {
                let badge = error == nil ? PluginHost.parse(out, plugin: p.name) : nil
                var list = ws.plugins.filter { $0.plugin != p.name }
                if let badge { list.append(badge) }
                list.sort { $0.plugin < $1.plugin }
                if list != ws.plugins { ws.plugins = list }
            }
            self.plugins.finished()
        }
    }

    func pluginEnv(_ ws: Workspace) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let bin = Bundle.main.resourceURL?.appendingPathComponent("bin").path ?? ""
        // Apps started from the Dock get a bare PATH; plugins want gh, git and friends.
        env["PATH"] = [bin, Home.path + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
        env["JMUX_CLI"] = bin + "/jmux"
        env["JMUX_SOCKET"] = socketPath
        env["JMUX_WORKSPACE_ID"] = ws.id.uuidString
        env["JMUX_WORKSPACE_NAME"] = ws.displayName
        env["JMUX_PANE_ID"] = ws.focused.id.uuidString
        env["JMUX_CWD"] = ws.focused.cwd
        env["JMUX_BRANCH"] = ws.branch ?? ""
        return env
    }

    /// Run again now (one plugin or all, one workspace or all); `done` once they've finished.
    func refreshPlugins(_ name: String?, ws: Workspace?, done: @escaping (Int) -> Void) {
        _ = plugins.scan(force: true)
        var keys = Set<String>()
        for p in plugins.plugins where name == nil || p.name == name {
            for w in workspaces where ws == nil || w === ws {
                let key = "\(p.name)|\(w.id.uuidString)"
                if plugins.records[key]?.running != true { runPlugin(p, w) }
                keys.insert(key)
            }
        }
        plugins.waitFor(keys) { done(keys.count) }
    }

    /// Do an action from a plugin's menu.
    @discardableResult
    func pluginAction(_ ws: Workspace, plugin: String, item: Int) -> String {
        guard let b = ws.plugins.first(where: { $0.plugin == plugin }) else { return "error: no \(plugin) badge here" }
        guard item >= 1, item <= b.items.count else { return "error: \(plugin) has \(b.items.count) actions" }
        guard let a = b.items[item - 1].action else { return "error: that line has no action" }
        switch a {
        case .send(let cmd):
            ws.focused.view.term.send(txt: cmd)
            ws.focused.view.term.send(txt: "\r")
        case .href(let url):
            guard let u = URL(string: url) else { return "error: bad link" }
            if AppState.qa { emit("plugin-open", workspace: ws, detail: url) } else { NSWorkspace.shared.open(u) }
        case .run(let cmd):
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", cmd]
            p.currentDirectoryURL = URL(fileURLWithPath: ws.focused.cwd)
            p.environment = pluginEnv(ws)
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = { [weak self, weak ws] _ in
                // What it did shows on the badge straight away.
                DispatchQueue.main.async { if let self, let ws { self.refreshPlugins(plugin, ws: ws) { _ in } } }
            }
            do { try p.run() } catch { return "error: \(error.localizedDescription)" }
        }
        return "ok"
    }

    /// A starter plugin, executable, that shows how the format works.
    func newPlugin(_ name: String) -> String {
        let clean = name.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !clean.isEmpty else { return "error: plugins new <name>" }
        let path = PluginHost.dir + "/\(clean).30s.sh"
        guard !FileManager.default.fileExists(atPath: path) else { return "error: \(path) exists" }
        try? FileManager.default.createDirectory(atPath: PluginHost.dir, withIntermediateDirectories: true)
        let body = """
        #!/bin/sh
        # A jmux plugin. It runs every 30 s (the .30s. in its name) once per workspace, in that workspace's folder,
        # with JMUX_WORKSPACE_NAME, JMUX_BRANCH, JMUX_CWD and JMUX_PANE_ID set.
        # Line 1 is the badge on the workspace's row (empty: no badge). Options after " | ": color=, help=.
        # Lines after --- are actions, in the row's right-click menu and the palette:
        #   run=<command> runs it here in the background, send=<command> types it into the pane, href=<url> opens it.
        git rev-parse --git-dir >/dev/null 2>&1 || exit 0
        n=$(git status --porcelain | wc -l | tr -d ' ')
        [ "$n" = 0 ] && exit 0
        echo "$n changed | color=orange help=Uncommitted files"
        echo "---"
        echo "Show the diff | send=git diff --stat"
        """
        FileManager.default.createFile(atPath: path, contents: Data((body + "\n").utf8), attributes: [.posixPermissions: 0o755])
        return path
    }
}

// MARK: - Sidebar badges

struct PluginBadges: View {
    let badges: [PluginBadge]
    let selected: Bool

    var body: some View {
        let shown = badges.filter { !$0.text.isEmpty }
        if !shown.isEmpty {
            HStack(spacing: 4) {
                ForEach(shown.prefix(4), id: \.plugin) { b in
                    Text(b.text)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.22) : Self.color(b.color).opacity(0.18)))
                        .foregroundStyle(selected ? Color.white : Self.color(b.color))
                        .help(b.help ?? b.plugin)
                }
            }
        }
    }

    static func color(_ name: String?) -> Color {
        switch name?.lowercased() {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        case "teal", "cyan": return .teal
        default: return .secondary
        }
    }
}

/// Right-click menu entries: one submenu per plugin with actions.
struct PluginMenus: View {
    let ws: Workspace
    let state: AppState

    var body: some View {
        let withItems = ws.plugins.filter { !$0.items.isEmpty }
        if !withItems.isEmpty {
            ForEach(withItems, id: \.plugin) { b in
                Menu(b.text.isEmpty ? b.plugin : b.text) {
                    ForEach(Array(b.items.enumerated()), id: \.offset) { i, it in
                        Button(it.title) { state.pluginAction(ws, plugin: b.plugin, item: i + 1) }.disabled(it.action == nil)
                    }
                }
            }
            Divider()
        }
    }
}

// MARK: - Settings

struct PluginsSection: View {
    @State private var list: [PluginHost.Plugin] = []
    let state: AppState

    var body: some View {
        Section {
            if list.isEmpty {
                Text("No plugins yet.").foregroundStyle(.secondary)
            }
            ForEach(list, id: \.path) { p in
                HStack {
                    Image(systemName: "puzzlepiece.extension")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name)
                        Text(status(p)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Open Folder") {
                    try? FileManager.default.createDirectory(atPath: PluginHost.dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: PluginHost.dir))
                }
                Button("New Plugin") {
                    var n = "changes", i = 2
                    while FileManager.default.fileExists(atPath: PluginHost.dir + "/\(n).30s.sh") { n = "changes\(i)"; i += 1 }
                    let path = state.newPlugin(n)
                    if !path.hasPrefix("error") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    refresh()
                }
            }
        } header: { Text("Plugins") } footer: {
            Text("Scripts in ~/.config/jmux/plugins. Each runs per workspace, as often as its name says (todo.30s.sh); its first line is a badge on the row, and lines after --- are actions.").font(.caption)
        }
        .onAppear(perform: refresh)
    }

    private func refresh() { _ = state.plugins.scan(force: true); list = state.plugins.plugins }

    private func status(_ p: PluginHost.Plugin) -> String {
        let every = p.every >= 3600 ? "\(Int(p.every / 3600)) h" : p.every >= 60 ? "\(Int(p.every / 60)) min" : "\(Int(p.every)) s"
        let errors = state.plugins.records.filter { $0.key.hasPrefix(p.name + "|") }.compactMap(\.value.error)
        return "Every \(every)" + (errors.first.map { " · \($0)" } ?? "")
    }
}

// MARK: - Socket

extension AppDelegate {
    /// plugins [list] | show [ws] | run [name] [ws] | do <plugin> <n> [ws] | new <name> | dir
    func pluginsCommand(_ f: [String], reply: @escaping (String) -> Void) {
        func a(_ i: Int) -> String { f.count > i ? f[i] : "" }
        func flat(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
        let host = state.plugins
        switch a(1) {
        case "", "list":
            _ = host.scan(force: true)
            reply(host.plugins.map { p in
                let errs = host.records.filter { $0.key.hasPrefix(p.name + "|") }.compactMap(\.value.error)
                return [p.name, String(Int(p.every)), p.path, flat(errs.first ?? "")].joined(separator: "\t")
            }.joined(separator: "\n"))
        case "show":
            guard let ws = targetPane(a(2))?.workspace else { return reply("error: no workspace") }
            reply(ws.plugins.flatMap { b -> [String] in
                [[b.plugin, flat(b.text), b.color ?? ""].joined(separator: "\t")] + b.items.enumerated().map { i, it in
                    let kind: String
                    switch it.action { case .run?: kind = "run"; case .send?: kind = "send"; case .href?: kind = "href"; case nil: kind = "-" }
                    return ["", String(i + 1), flat(it.title), kind].joined(separator: "\t")
                }
            }.joined(separator: "\n"))
        case "run":
            let ws = a(3).isEmpty ? nil : targetPane(a(3))?.workspace
            state.refreshPlugins(a(2).isEmpty ? nil : a(2), ws: ws) { n in reply("ok\t\(n)") }
        case "do":
            guard let ws = targetPane(a(4))?.workspace else { return reply("error: no workspace") }
            reply(state.pluginAction(ws, plugin: a(2), item: Int(a(3)) ?? 0))
        case "new": reply(state.newPlugin(a(2)))
        case "dir": reply(PluginHost.dir)
        default: reply("error: plugins [list|show|run|do|new|dir]")
        }
    }
}
