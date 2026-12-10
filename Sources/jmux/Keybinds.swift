import AppKit

/// `keybind = cmd+shift+d=split-down` lines in the jmux config rebind menu shortcuts.
/// An action is its menu title in kebab case (Split Down → split-down). `=none` frees a shortcut.
/// Ghostty spellings work too: super for cmd, alt for opt, ctrl or control.
enum Keybinds {
    private static var defaults: [ObjectIdentifier: (String, NSEvent.ModifierFlags)] = [:]

    static func actionName(_ title: String) -> String {
        title.replacingOccurrences(of: "…", with: "").lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }

    /// Every menu item that does something, depth first.
    static func items(_ menu: NSMenu?) -> [NSMenuItem] {
        (menu?.items ?? []).flatMap { i -> [NSMenuItem] in
            if let s = i.submenu { return items(s) }
            return i.isSeparatorItem || i.action == nil ? [] : [i]
        }
    }

    private static let names: [String: String] = [
        "left": String(UnicodeScalar(NSLeftArrowFunctionKey)!), "right": String(UnicodeScalar(NSRightArrowFunctionKey)!),
        "up": String(UnicodeScalar(NSUpArrowFunctionKey)!), "down": String(UnicodeScalar(NSDownArrowFunctionKey)!),
        "enter": "\r", "return": "\r", "tab": "\t", "space": " ", "comma": ",", "period": ".", "plus": "+",
        "minus": "-", "equal": "=", "slash": "/", "backslash": "\\", "bracket_left": "[", "bracket_right": "]",
    ]

    /// "cmd+shift+d" → ("D", [.command]): a shifted letter becomes its capital, as the menu writes it.
    static func parse(_ spec: String) -> (String, NSEvent.ModifierFlags)? {
        var mods: NSEvent.ModifierFlags = []
        var key: String?
        for part in spec.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "super": mods.insert(.command)
            case "shift": mods.insert(.shift)
            case "opt", "option", "alt": mods.insert(.option)
            case "ctrl", "control": mods.insert(.control)
            default: key = names[part] ?? (part.count == 1 ? part : nil)
            }
        }
        guard var k = key, !k.isEmpty else { return nil }
        if mods.contains(.shift), k.lowercased() != k.uppercased() { k = k.uppercased(); mods.remove(.shift) }
        return (k, mods)
    }

    /// Reset every item to its built-in shortcut, then apply the config's keybind lines in order.
    /// Returns the lines that didn't apply, for QA and the log.
    @discardableResult
    static func apply(to menu: NSMenu?) -> [String] {
        let all = items(menu)
        for i in all {
            let id = ObjectIdentifier(i)
            if let d = defaults[id] { i.keyEquivalent = d.0; i.keyEquivalentModifierMask = d.1 }
            else { defaults[id] = (i.keyEquivalent, i.keyEquivalentModifierMask) }
        }
        var bad: [String] = []
        for line in ConfigFile.values("keybind") {
            guard let eq = line.lastIndex(of: "=") else { bad.append(line); continue }
            let spec = String(line[..<eq]), action = actionName(String(line[line.index(after: eq)...]))
            guard let (k, m) = parse(spec) else { bad.append(line); continue }
            // Whatever held this shortcut lets go of it.
            for i in all where i.keyEquivalent == k && i.keyEquivalentModifierMask == m { i.keyEquivalent = "" }
            if action == "none" || action == "unbind" { continue }
            guard let target = all.first(where: { actionName($0.title) == action }) else { bad.append(line); continue }
            target.keyEquivalent = k
            target.keyEquivalentModifierMask = m
        }
        return bad
    }

    /// "⇧⌘D" for a menu item's current shortcut, or nil.
    static func display(_ i: NSMenuItem) -> String? {
        let k = i.keyEquivalent
        guard !k.isEmpty else { return nil }
        var m = i.keyEquivalentModifierMask
        if k.lowercased() != k.uppercased(), k == k.uppercased() { m.insert(.shift) }
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        let glyph: [String: String] = [
            String(UnicodeScalar(NSLeftArrowFunctionKey)!): "←", String(UnicodeScalar(NSRightArrowFunctionKey)!): "→",
            String(UnicodeScalar(NSUpArrowFunctionKey)!): "↑", String(UnicodeScalar(NSDownArrowFunctionKey)!): "↓",
            "\r": "↩", "\t": "⇥", " ": "Space",
        ]
        return s + (glyph[k] ?? k.uppercased())
    }
}
