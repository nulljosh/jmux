import AppKit
import Carbon.HIToolbox

/// A global hotkey (Carbon's RegisterEventHotKey: no Accessibility permission needed).
final class HotKey {
    static let shared = HotKey()
    var action: (() -> Void)?
    private(set) var registered = ""
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// "ctrl+grave", "cmd+opt+space"… nil or "off" turns it off.
    func set(_ spec: String?) {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        registered = ""
        guard let spec, spec != "off", let (code, mods) = Self.parse(spec) else { return }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.action?() }
                return noErr
            }, 1, &type, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x6A6D7578), id: 1)  // 'jmux'
        if RegisterEventHotKey(UInt32(code), mods, id, GetApplicationEventTarget(), 0, &ref) == noErr { registered = spec }
    }

    static func parse(_ s: String) -> (Int, UInt32)? {
        var mods: UInt32 = 0
        var key: String?
        for part in s.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "super": mods |= UInt32(cmdKey)
            case "ctrl", "control": mods |= UInt32(controlKey)
            case "opt", "option", "alt": mods |= UInt32(optionKey)
            case "shift": mods |= UInt32(shiftKey)
            default: key = part
            }
        }
        guard let key, mods != 0, let code = keyCodes[key] else { return nil }
        return (code, mods)
    }

    static let keyCodes: [String: Int] = {
        var m: [String: Int] = ["grave": kVK_ANSI_Grave, "`": kVK_ANSI_Grave, "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return,
                                "tab": kVK_Tab, "escape": kVK_Escape, "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket,
                                "]": kVK_ANSI_RightBracket, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma,
                                ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash]
        let letters: [(String, Int)] = [("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E),
            ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K),
            ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q),
            ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T), ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W),
            ("x", kVK_ANSI_X), ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z), ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2),
            ("3", kVK_ANSI_3), ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9)]
        for (k, v) in letters { m[k] = v }
        return m
    }()
}

extension AppState {
    /// `quick-terminal = ctrl+grave` in the config: that key shows and hides the quick terminal from any app.
    func applyQuickHotKey() {
        HotKey.shared.action = { [weak self] in _ = self?.toggleQuick() }
        HotKey.shared.set(ConfigFile.value("quick-terminal"))
    }

    var quickWorkspace: Workspace? { workspaces.first { $0.quick } }

    /// The quick terminal: a workspace in a panel across the top of the screen, over other apps and Spaces.
    func toggleQuick() -> String {
        if let ws = quickWorkspace, let w = windows[ObjectIdentifier(ws)]?.window {
            if w.isVisible && (w.isKeyWindow || AppState.qa) {
                w.orderOut(nil)
                // Back to a workspace in the main window, so nothing brings the panel back by itself.
                if selected === ws { select(previous.flatMap { hasWindow($0) ? nil : $0 } ?? workspaces.first { !hasWindow($0) }) }
                return "hidden"
            }
            showQuick(ws, w)
            return "shown"
        }
        let ws = newWorkspace(cwd: Home.path, name: "Quick", select: false)
        ws.quick = true
        _ = moveToWindow(ws, quick: true)
        if let w = windows[ObjectIdentifier(ws)]?.window { showQuick(ws, w) }
        return "shown"
    }

    private func showQuick(_ ws: Workspace, _ w: NSWindow) {
        if AppState.qa { w.orderBack(nil) } else {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
        select(ws)
        focus(ws.focused)
    }
}
