import AppKit
import SwiftUI

/// Reads and writes ~/.config/jmux/config, keeping comments, order and any symlink (dotfiles) intact.
enum ConfigFile {
    static var path: String {
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? Home.path + "/.config"
        return xdg + "/jmux/config"
    }

    /// Every value of a key that may repeat (like `keybind`), in file order.
    static func values(_ key: String) -> [String] {
        guard let text = try? String(contentsOfFile: path) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "="), l[..<eq].trimmingCharacters(in: .whitespaces) == key else { return nil }
            return l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
    }

    static func value(_ key: String) -> String? {
        guard let text = try? String(contentsOfFile: path) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).reversed() {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            if l[..<eq].trimmingCharacters(in: .whitespaces) == key {
                return l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Replace the last `key = …` line, or append one. nil removes the key.
    static func set(_ key: String, _ value: String?) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var lines = ((try? String(contentsOfFile: path)) ?? "# jmux config: same syntax as Ghostty. Written by Settings too.\n")
            .components(separatedBy: "\n")
        let idx = lines.lastIndex { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { return false }
            return l[..<eq].trimmingCharacters(in: .whitespaces) == key
        }
        if let i = idx {
            if let v = value { lines[i] = "\(key) = \(v)" } else { lines.remove(at: i) }
        } else if let v = value {
            if lines.last == "" { lines.insert("\(key) = \(v)", at: lines.count - 1) } else { lines.append("\(key) = \(v)") }
        }
        // Not atomic: an atomic write replaces a dotfiles symlink with a plain file.
        try? lines.joined(separator: "\n").write(toFile: path, atomically: false, encoding: .utf8)
    }

    static var themes: [String] {
        let bundled: String = Bundle.main.resourceURL?.appendingPathComponent("themes").path ?? ""
        let dirs: [String] = [bundled, "/Applications/Ghostty.app/Contents/Resources/ghostty/themes",
                              Home.path + "/Applications/Ghostty.app/Contents/Resources/ghostty/themes",
                              Home.path + "/.config/ghostty/themes"]
        var names = Set<String>()
        for d in dirs where !d.isEmpty {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where !f.hasPrefix(".") { names.insert(f) }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static let monoFonts: [String] = NSFontManager.shared.availableFontFamilies.filter { fam in
        NSFontManager.shared.font(withFamily: fam, traits: [], weight: 5, size: 13)?.isFixedPitch == true
    }
}

@MainActor
struct SettingsView: View {
    let apply: () -> Void
    @State private var font = ConfigFile.value("font-family") ?? Theme.fontFamily ?? "SF Mono"
    @State private var size = Double(ConfigFile.value("font-size") ?? "") ?? Double(Theme.fontSize)
    @State private var theme = ConfigFile.value("theme") ?? ""
    @State private var command = ConfigFile.value("command") ?? ""
    @State private var notifyAfter = Double(ConfigFile.value("notify-after") ?? "") ?? Double(AppState.longRun)

    var body: some View {
        Form {
            Section {
                Picker("Font", selection: $font) {
                    ForEach(Array(Set(ConfigFile.monoFonts + [font])).sorted(), id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: font) { ConfigFile.set("font-family", $0); apply() }
                Stepper(value: $size, in: 9...28, step: 1) { Text("Size \(Int(size))") }
                    .onChange(of: size) { ConfigFile.set("font-size", String(Int($0))); apply() }
                Picker("Theme", selection: $theme) {
                    Text("jmux default").tag("")
                    ForEach(ConfigFile.themes, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: theme) { ConfigFile.set("theme", $0.isEmpty ? nil : $0); apply() }
            } header: { Text("Appearance") }
            Section {
                TextField("Command", text: $command, prompt: Text("Login shell"))
                    .onSubmit { ConfigFile.set("command", command.isEmpty ? nil : command); apply() }
                Text("What new panes run, like `fish`. Press Return to save; open panes keep their shell.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper(value: $notifyAfter, in: 5...600, step: 5) { Text("Ring when a command runs \(Int(notifyAfter)) s or longer") }
                    .onChange(of: notifyAfter) { ConfigFile.set("notify-after", String(Int($0))); apply() }
            } header: { Text("Panes") }
            Section {
                HStack {
                    Text(ConfigFile.path.replacingOccurrences(of: Home.path, with: "~"))
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open") {
                        if !FileManager.default.fileExists(atPath: ConfigFile.path) { ConfigFile.set("font-size", String(Int(size))) }
                        NSWorkspace.shared.open(URL(fileURLWithPath: ConfigFile.path))
                    }
                    Button("Reload") { apply() }
                }
            } header: { Text("Config file") } footer: {
                Text("jmux reads ~/.config/ghostty/config first, then this file. Settings writes here.").font(.caption)
            }
            HooksSection()
            RemoteSection()
            UpdateSection()
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

final class SettingsWindowController: NSWindowController {
    convenience init(apply: @escaping () -> Void) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "jmux Settings"
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: SettingsView(apply: apply))
        w.center()
        self.init(window: w)
    }
}
