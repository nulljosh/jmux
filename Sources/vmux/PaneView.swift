import AppKit
import SwiftTerm

/// Terminal subclass: catches bell, OSC 9/99/777 notifications and focus.
final class TermView: LocalProcessTerminalView {
    var onFocus: (() -> Void)?
    var onBell: (() -> Void)?
    var onNotify: ((String, String) -> Void)?

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func bell(source: Terminal) { onBell?() }

    func installOscHandlers() {
        let t = getTerminal()
        // OSC 9 ; body   (iTerm2 / Ghostty style). OSC 9;4 is progress: ignore.
        t.registerOscHandler(code: 9) { [weak self] data in
            let s = String(decoding: data, as: UTF8.self)
            if s.hasPrefix("4;") { return }
            DispatchQueue.main.async { self?.onNotify?("", s) }
        }
        // OSC 777 ; notify ; title ; body   (rxvt / Ghostty)
        t.registerOscHandler(code: 777) { [weak self] data in
            let parts = String(decoding: data, as: UTF8.self).split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.first == "notify" else { return }
            let title = parts.count > 1 ? parts[1] : ""
            let body = parts.count > 2 ? parts[2] : ""
            DispatchQueue.main.async { self?.onNotify?(title, body) }
        }
        // OSC 99 ; metadata ; payload   (kitty). Treat payload as body.
        t.registerOscHandler(code: 99) { [weak self] data in
            let parts = String(decoding: data, as: UTF8.self).split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let body = parts.count > 1 ? parts[1] : parts.first ?? ""
            DispatchQueue.main.async { self?.onNotify?("", body) }
        }
    }
}

/// Container drawing the focus / attention ring around a terminal and dimming it when unfocused.
final class PaneView: NSView {
    unowned let pane: Pane
    let term: TermView
    private let ring = CALayer()
    private let dim = CALayer()
    private var started = false

    init(pane: Pane) {
        self.pane = pane
        term = TermView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        term.translatesAutoresizingMaskIntoConstraints = false
        addSubview(term)
        NSLayoutConstraint.activate([
            term.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            term.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            term.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            term.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        Theme.apply(to: term)
        term.wantsLayer = true
        term.layer?.backgroundColor = Theme.background.cgColor
        dim.backgroundColor = Theme.background.withAlphaComponent(0.35).cgColor
        dim.isHidden = true
        layer?.addSublayer(dim)
        ring.cornerRadius = 7
        layer?.addSublayer(ring)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // The scrollbar track draws as a grey strip with "always show scroll bars"; wheel scrolling still works.
        term.subviews.forEach { if $0 is NSScroller { $0.isHidden = true } }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = bounds.insetBy(dx: 2, dy: 2)
        dim.frame = bounds
        dim.zPosition = 10
        ring.zPosition = 11
        CATransaction.commit()
    }

    func start(env: [String], cwd: String) {
        guard !started else { return }
        started = true
        term.installOscHandlers()
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let login = "-" + (shell as NSString).lastPathComponent
        term.startProcess(executable: shell, args: [], environment: env, execName: login, currentDirectory: cwd)
    }

    func setRing(unread: Bool, focused: Bool, multi: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if unread {
            ring.borderWidth = 2
            ring.borderColor = Theme.accent.cgColor
        } else {
            ring.borderWidth = 0
        }
        dim.isHidden = !(multi && !focused)
        CATransaction.commit()
    }
}

/// Colours and font. Defaults are vmux's own; a Ghostty config (and its `theme`) overrides them.
enum Theme {
    static var background = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.098, alpha: 1)
    static var foreground = NSColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)
    static var cursor: NSColor = .controlAccentColor
    static var selection = NSColor(srgbRed: 0.25, green: 0.42, blue: 0.75, alpha: 0.55)
    static var palette: [UInt32] = [0x1d2026, 0xe5636b, 0x7ec699, 0xe6c07b, 0x61a6f2, 0xc386e8, 0x56c1cf, 0xc8ccd4,
                                    0x5c6370, 0xff7a82, 0x98dbb0, 0xf2d394, 0x82bcff, 0xd6a4f5, 0x7dd8e3, 0xffffff]
    static var fontFamily: String?
    static var sidebar: NSColor { background.blended(withFraction: 0.045, of: .white) ?? background }
    static let accent = NSColor.controlAccentColor
    static var configSource: String?

    static var fontSize: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "fontSize"); return v > 0 ? v : 13
    }()

    static var font: NSFont {
        if let f = fontFamily, let font = NSFontManager.shared.font(withFamily: f, traits: [], weight: 5, size: fontSize) ?? NSFont(name: f, size: fontSize) {
            return font
        }
        return NSFont(name: "SF Mono", size: fontSize)
            ?? NSFont(name: "Menlo", size: fontSize)
            ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    static func apply(to t: TerminalView) {
        t.nativeBackgroundColor = background
        t.nativeForegroundColor = foreground
        t.caretColor = cursor
        t.selectedTextBackgroundColor = selection
        t.font = font
        t.optionAsMetaKey = true
        t.installColors(palette.map { v in
            Color(red: UInt16((v >> 16) & 0xff) * 257, green: UInt16((v >> 8) & 0xff) * 257, blue: UInt16(v & 0xff) * 257)
        })
    }

    // MARK: Ghostty config

    static func loadGhostty() {
        let home = NSHomeDirectory()
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? "\(home)/.config"
        let paths = ["\(xdg)/ghostty/config", "\(home)/Library/Application Support/com.mitchellh.ghostty/config"]
        guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let text = try? String(contentsOfFile: path) else { return }
        let pairs = parse(text)
        if let theme = pairs.last(where: { $0.0 == "theme" })?.1 {
            // "theme = dark:X,light:Y" → use the dark one (vmux is a dark app).
            var name = theme
            if theme.contains(":") {
                name = theme.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    .first(where: { $0.hasPrefix("dark:") }).map { String($0.dropFirst(5)) } ?? name
            }
            let dirs = ["\(xdg)/ghostty/themes", "/Applications/Ghostty.app/Contents/Resources/ghostty/themes",
                        "\(home)/Applications/Ghostty.app/Contents/Resources/ghostty/themes"]
            if let tp = dirs.map({ "\($0)/\(name)" }).first(where: { FileManager.default.fileExists(atPath: $0) }),
               let tt = try? String(contentsOfFile: tp) {
                apply(parse(tt))
            }
        }
        apply(pairs)
        configSource = path
    }

    private static func parse(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { return nil }
            let k = l[..<eq].trimmingCharacters(in: .whitespaces)
            var v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            return (k, v)
        }
    }

    private static func apply(_ pairs: [(String, String)]) {
        for (k, v) in pairs {
            switch k {
            case "background": if let c = color(v) { background = c }
            case "foreground": if let c = color(v) { foreground = c }
            case "cursor-color": if let c = color(v) { cursor = c }
            case "selection-background": if let c = color(v) { selection = c.withAlphaComponent(0.6) }
            case "font-family": if !v.isEmpty { fontFamily = v }
            case "font-size":
                if let s = Double(v), UserDefaults.standard.double(forKey: "fontSize") == 0 { fontSize = CGFloat(s) }
            case "palette":
                let parts = v.split(separator: "=", maxSplits: 1)
                if parts.count == 2, let i = Int(parts[0].trimmingCharacters(in: .whitespaces)), (0..<16).contains(i),
                   let h = hex(String(parts[1])) { palette[i] = h }
            default: break
            }
        }
    }

    private static func hex(_ s: String) -> UInt32? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6 else { return nil }
        return UInt32(t, radix: 16)
    }

    private static func color(_ s: String) -> NSColor? {
        guard let v = hex(s) else { return nil }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}
