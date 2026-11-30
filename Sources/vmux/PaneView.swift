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

/// Container drawing the focus / attention ring around a terminal.
final class PaneView: NSView {
    unowned let pane: Pane
    let term: TermView
    private let ring = CALayer()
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
            term.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            term.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            term.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            term.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        ring.borderWidth = 0
        ring.cornerRadius = 6
        layer?.addSublayer(ring)
        Theme.apply(to: term)
        term.wantsLayer = true
        term.layer?.backgroundColor = Theme.background.cgColor
        term.subviews.compactMap { $0 as? NSScroller }.forEach { $0.scrollerStyle = .overlay; $0.alphaValue = 0.5 }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = bounds.insetBy(dx: 1.5, dy: 1.5)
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
        } else if focused && multi {
            ring.borderWidth = 1
            ring.borderColor = Theme.focusRing.cgColor
        } else {
            ring.borderWidth = 0
        }
        CATransaction.commit()
    }
}

enum Theme {
    static let background = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.098, alpha: 1)
    static let foreground = NSColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)
    static let accent = NSColor.controlAccentColor
    static let focusRing = NSColor(white: 1, alpha: 0.14)
    static var fontSize: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "fontSize"); return v > 0 ? v : 13
    }()

    static var font: NSFont {
        NSFont(name: "SF Mono", size: fontSize)
            ?? NSFont(name: "Menlo", size: fontSize)
            ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    static func apply(to t: TerminalView) {
        t.nativeBackgroundColor = background
        t.nativeForegroundColor = foreground
        t.caretColor = accent
        t.font = font
        t.optionAsMetaKey = true
        // Cool, legible 16-colour palette.
        let hex: [UInt32] = [0x1d2026, 0xe5636b, 0x7ec699, 0xe6c07b, 0x61a6f2, 0xc386e8, 0x56c1cf, 0xc8ccd4,
                             0x5c6370, 0xff7a82, 0x98dbb0, 0xf2d394, 0x82bcff, 0xd6a4f5, 0x7dd8e3, 0xffffff]
        t.installColors(hex.map { v in
            Color(red: UInt16((v >> 16) & 0xff) * 257, green: UInt16((v >> 8) & 0xff) * 257, blue: UInt16(v & 0xff) * 257)
        })
    }
}
