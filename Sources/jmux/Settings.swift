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
                              Home.path + "/.config/ghostty/themes", (path as NSString).deletingLastPathComponent + "/themes"] + Pack.folders("themes")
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
    @State private var hold = PlanMeter.holdAt.map { String(Int($0)) } ?? "off"

    private func tab(_ name: String, _ icon: String, @ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content).formStyle(.grouped).tabItem { Label(name, systemImage: icon) }
    }

    var body: some View {
        TabView {
          tab("Appearance", "paintpalette") {
            Section {
                Picker("Font", selection: $font) {
                    ForEach(Array(Set(ConfigFile.monoFonts + [font])).sorted(), id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: font) { ConfigFile.set("font-family", $0); apply() }
                Stepper(value: $size, in: 9...28, step: 1) { Text("Size \(Int(size))") }
                    .onChange(of: size) { ConfigFile.set("font-size", String(Int($0))); apply() }
                ThemeGallery(theme: $theme)
                    .onChange(of: theme) { ConfigFile.set("theme", $0.isEmpty ? nil : $0); apply() }
                if !theme.contains(":") {
                    Picker("Theme", selection: $theme) {
                        Text("jmux default").tag("")
                        ForEach(ConfigFile.themes, id: \.self) { Text($0).tag($0) }
                    }
                }
            } header: { Text("Appearance") }
          }
          tab("Terminal", "terminal") {
            Section {
                TextField("Command", text: $command, prompt: Text("Login shell"))
                    .onSubmit { ConfigFile.set("command", command.isEmpty ? nil : command); apply() }
                Text("What new panes run, like `fish`. Press Return to save; open panes keep their shell.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Draw panes on the GPU (Metal)", isOn: Binding(
                    get: { Render.wantsMetal },
                    set: { ConfigFile.set("renderer", $0 ? "metal" : nil); apply() }))
                Toggle("Quick terminal on ⌃` from any app", isOn: Binding(
                    get: { (ConfigFile.value("quick-terminal") ?? "off") != "off" },
                    set: { ConfigFile.set("quick-terminal", $0 ? "ctrl+grave" : nil); apply() }))
                Stepper(value: $notifyAfter, in: 5...600, step: 5) { Text("Ring when a command runs \(Int(notifyAfter)) s or longer") }
                    .onChange(of: notifyAfter) { ConfigFile.set("notify-after", String(Int($0))); apply() }
            } header: { Text("Panes") }
          }
          tab("Agents", "sparkles") {
            HooksSection()
            Section {
                Picker("Hold new prompts at", selection: $hold) {
                    ForEach(["80", "85", "90", "95"], id: \.self) { Text("\($0)% of the plan").tag($0) }
                    Text("Never").tag("off")
                }
                .onChange(of: hold) { ConfigFile.set("usage-hold", $0 == "95" ? nil : $0); apply() }
            } header: { Text("Claude plan") } footer: {
                Text("The sidebar shows how much of the 5-hour and weekly limits is used. Past the line, new prompts wait and go by themselves after the reset; send one twice to go now.").font(.caption)
            }
            if let s = (NSApp.delegate as? AppDelegate)?.state { PluginsSection(state: s) }
          }
          tab("Devices", "iphone") {
            RemoteSection()
            if let f = (NSApp.delegate as? AppDelegate)?.state.fleet { FleetSection(fleet: f) }
          }
          tab("General", "gearshape") {
            UpdateSection()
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
          }
        }
        // A fixed height that fits a small screen; a long tab scrolls.
        .frame(width: 520, height: 620)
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

/// Twelve themes as swatches, and a switch to follow the Mac's light and dark mode (`theme = light:A,dark:B`).
struct ThemeGallery: View {
    @Binding var theme: String
    static let featured = ["jmux", "jmux Light", "Catppuccin Mocha", "Catppuccin Latte", "Tokyo Night", "Tokyo Night Day",
                           "GitHub Dark", "GitHub Light", "Dracula", "Nord", "One Dark", "Gruvbox Dark"]

    private var auto: Bool { theme.contains(":") }
    private func half(_ side: String) -> String? {
        theme.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix(side + ":") }.map { String($0.dropFirst(side.count + 1)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                ForEach(Self.featured, id: \.self) { name in
                    if let p = Theme.preview(name) { tile(name, p) }
                }
            }
            Toggle("Match the Mac's light and dark mode", isOn: Binding(
                get: { auto },
                set: { on in
                    if on {
                        let current = theme.isEmpty ? "jmux" : theme
                        let light = Theme.preview(current).map { Theme.isLight($0.bg) } == true
                        theme = light ? "light:\(current),dark:jmux" : "light:jmux Light,dark:\(current)"
                    } else {
                        theme = (Theme.systemIsDark ? half("dark") : half("light")) ?? ""
                    }
                }))
            if auto {
                Text("Light: \(half("light") ?? "jmux Light")   Dark: \(half("dark") ?? "jmux"). Pick a light theme or a dark one above to change either.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func selected(_ name: String) -> Bool {
        auto ? (half("light") == name || half("dark") == name) : (theme == name || (theme.isEmpty && name == "jmux"))
    }

    private func choose(_ name: String, light: Bool) {
        guard auto else { theme = name == "jmux" ? "" : name; return }
        let l = light ? name : (half("light") ?? "jmux Light")
        let d = light ? (half("dark") ?? "jmux") : name
        theme = "light:\(l),dark:\(d)"
    }

    private func tile(_ name: String, _ p: (bg: NSColor, fg: NSColor, palette: [NSColor])) -> some View {
        Button { choose(name, light: Theme.isLight(p.bg)) } label: {
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(1..<7, id: \.self) { i in Circle().fill(Color(nsColor: p.palette[i])).frame(width: 7, height: 7) }
                    }
                    Text("~ % jmux").font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(nsColor: p.fg))
                }
                .padding(9)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: p.bg)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected(name) ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected(name) ? 2 : 1))
                Text(name).font(.caption).foregroundStyle(selected(name) ? .primary : .secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
    }
}
