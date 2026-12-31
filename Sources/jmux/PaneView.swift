import AppKit
import SwiftTerm
import WebKit

/// The page in a browser pane. Reports focus like TermView does.
final class BrowserView: WKWebView, WKNavigationDelegate {
    var onFocus: (() -> Void)?
    var onTitle: ((String) -> Void)?
    /// Messages from jmux's own pages (the review pane) via window.webkit.messageHandlers.jmux.
    var onScript: (([String: Any]) -> Void)?
    private var titleObs: NSKeyValueObservation?

    /// Breaks the WKUserContentController → handler retain cycle.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var view: BrowserView?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            // Only jmux's own file pages may talk to it, never a dev server or the web.
            guard m.frameInfo.request.url?.isFileURL == true, let body = m.body as? [String: Any] else { return }
            // Which page is talking is ours to say, not the page's.
            view?.onScript?(body.merging(["from": m.frameInfo.request.url?.path ?? ""]) { _, real in real })
        }
    }

    init() {
        let cfg = WKWebViewConfiguration()
        let relay = Relay()
        cfg.userContentController.add(relay, name: "jmux")
        // Keep the page's console (and uncaught errors) for `jmux browser console`.
        cfg.userContentController.addUserScript(WKUserScript(source: """
            (() => { if (window.__jmuxConsole) return; const log = window.__jmuxConsole = [];
              const keep = (level, args) => { log.push({level, text: args.map(a => { try { return typeof a === 'string' ? a : JSON.stringify(a) } catch (e) { return String(a) } }).join(' ')}); if (log.length > 500) log.shift(); };
              for (const l of ['log', 'info', 'warn', 'error', 'debug']) { const o = console[l].bind(console); console[l] = (...a) => { keep(l, a); o(...a); }; }
              addEventListener('error', e => keep('error', [e.message + (e.filename ? ' (' + e.filename.split('/').pop() + ':' + e.lineno + ')' : '')]));
              addEventListener('unhandledrejection', e => keep('error', ['unhandled rejection: ' + (e.reason && e.reason.message || e.reason)]));
            })();
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: cfg)
        relay.view = self
        navigationDelegate = self
        titleObs = observe(\.title) { [weak self] v, _ in self?.onTitle?(v.title ?? "") }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    // ⌘R reloads, like Safari.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "r",
           window?.firstResponder === self {
            reload(); return true
        }
        return super.performKeyEquivalent(with: e)
    }

    /// The page this pane shows; a dev server that isn't up yet is retried quietly for a minute.
    var target: URL?
    private var retries = 0
    func open(_ u: URL) {
        target = u; retries = 0
        // A preview's images can live anywhere on disk.
        if u.isFileURL { loadFileURL(u, allowingReadAccessTo: URL(fileURLWithPath: "/")) } else { load(URLRequest(url: u)) }
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { retries = 0; loaded() }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError err: Error) { loaded() }

    /// Callbacks for when the page in flight finishes (or fails) loading.
    private var loadWaiters: [() -> Void] = []
    private func loaded() { let w = loadWaiters; loadWaiters = []; w.forEach { $0() } }
    func whenLoaded(timeout: Double, _ f: @escaping () -> Void) {
        var fired = false
        let once = { if !fired { fired = true; f() } }
        loadWaiters.append(once)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in if self?.isLoading == false { once() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { once() }
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError err: Error) {
        guard let u = target, retries < 30, (err as NSError).code != NSURLErrorCancelled else { return }
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.window != nil, self.target == u else { return }
            self.load(URLRequest(url: u))
        }
    }
}

/// Terminal subclass: catches bell, OSC 9/99/777 notifications and focus.
final class TermView: LocalProcessTerminalView {
    var onFocus: (() -> Void)?
    var onBell: (() -> Void)?
    var onNotify: ((String, String) -> Void)?
    var onOpenLink: ((String) -> Void)?
    var onProgress: ((Double?) -> Void)?
    var onShellPid: ((pid_t) -> Void)?
    /// What you typed (keys and pastes, not text jmux sends for you), for Broadcast Input.
    var onInput: ((ArraySlice<UInt8>) -> Void)?
    /// Everything the shell prints, for recordings.
    var onOutput: ((ArraySlice<UInt8>) -> Void)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?(slice)
        onActivity?(slice.count)
    }
    /// How much was just printed, for agents jmux watches by their output.
    var onActivity: ((Int) -> Void)?
    /// True while a key event is being handled (set by FocusWindow, and by QA's synthetic typing).
    static var typing = false

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        super.send(source: source, data: data)
        if Self.typing { onInput?(data) }
    }

    /// Straight to this pane's shell, not passed on to other panes.
    func sendQuiet(_ data: ArraySlice<UInt8>) { super.send(source: self, data: data) }

    // ⌘-click on a URL or a path: jmux decides where it opens (browser pane, editor, Finder).
    override func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let onOpenLink { onOpenLink(link) } else { super.requestOpenLink(source: source, link: link, params: params) }
    }

    // ⌘V with an image (a screenshot) or copied files on the clipboard pastes their paths, so agents can read them.
    override func paste(_ sender: Any) {
        Self.typing = true; defer { Self.typing = false }
        if let s = Self.pastePaths(from: .general) { send(txt: s); return }
        super.paste(sender)
    }

    /// Paths for what's on a pasteboard: copied files as they are, an image saved to a PNG in the caches folder.
    /// Nil when it holds plain text, so ordinary pastes are untouched.
    static func pastePaths(from pb: NSPasteboard) -> String? {
        func quote(_ p: String) -> String { p.replacingOccurrences(of: " ", with: "\\ ").replacingOccurrences(of: "'", with: "\\'") }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { quote($0.path) }.joined(separator: " ") + " "
        }
        guard pb.string(forType: .string) == nil, let img = NSImage(pasteboard: pb),
              let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("jmux/pastes")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = dir.appendingPathComponent("paste-\(f.string(from: Date())).png")
        guard (try? png.write(to: url)) != nil else { return nil }
        return quote(url.path) + " "
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func bell(source: Terminal) { onBell?() }

    // ⌘⌫ deletes to line start (^U), like Terminal and Ghostty. SwiftTerm drops it otherwise.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.keyCode == 51,
           window?.firstResponder === self { send([0x15]); return true }
        return super.performKeyEquivalent(with: e)
    }

    // Layout passes during a split can briefly propose a sliver (14×0). Resizing the pty to that makes
    // shells redraw their prompt for a one-column screen and wipe the lines above, so skip those sizes.
    override func setFrameSize(_ newSize: NSSize) {
        if window != nil, newSize.width < 80 || newSize.height < 40, frame.width >= 80 { return }
        super.setFrameSize(newSize)
    }

    func installOscHandlers() {
        let t = getTerminal()
        // OSC 9 ; body   (iTerm2 / Ghostty style). OSC 9;4 is progress: ignore.
        t.registerOscHandler(code: 9) { [weak self] data in
            let s = String(decoding: data, as: UTF8.self)
            if s.hasPrefix("4;") {  // OSC 9;4;state;percent: progress (0 clears, 1 sets, 2 error, 3 busy, 4 paused)
                let f = s.split(separator: ";").map(String.init)
                let st = f.count > 1 ? Int(f[1]) ?? 0 : 0
                let pct = f.count > 2 ? Double(f[2]) : nil
                DispatchQueue.main.async { self?.onProgress?(st == 0 ? nil : (pct ?? 0) / 100) }
                return
            }
            DispatchQueue.main.async { self?.onNotify?("", s) }
        }
        // OSC 7777 ; pid=N   from jmuxd's attach client: the real shell's pid, for port and process lookups.
        t.registerOscHandler(code: 7777) { [weak self] data in
            let s = String(decoding: data, as: UTF8.self)
            guard s.hasPrefix("pid="), let pid = Int32(s.dropFirst(4)) else { return }
            DispatchQueue.main.async { self?.onShellPid?(pid) }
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
    /// Present only in a browser pane; it covers the (never started) terminal.
    private(set) var browser: BrowserView?
    var focusTarget: NSView { browser ?? term }
    private let ring = CALayer()
    private var hint: NSTextField?
    /// The hint on screen right now (QA reads it).
    private(set) var flashText: String?

    /// A short hint over the top of the pane that fades out by itself.
    func flash(_ text: String) {
        hint?.removeFromSuperview()
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 12, weight: .medium)
        l.textColor = .white
        l.alignment = .center
        l.wantsLayer = true
        l.drawsBackground = true
        l.backgroundColor = NSColor.black.withAlphaComponent(0.78)
        l.layer?.cornerRadius = 8
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: centerXAnchor),
            l.topAnchor.constraint(equalTo: topAnchor, constant: 40),
            l.heightAnchor.constraint(equalToConstant: 28),
            l.widthAnchor.constraint(equalToConstant: l.intrinsicContentSize.width + 28),
        ])
        hint = l; flashText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak l] in
            guard let self, let l, self.hint === l else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; l.animator().alphaValue = 0 }) {
                l.removeFromSuperview(); if self.hint === l { self.hint = nil; self.flashText = nil }
            }
        }
    }
    private let dim = CALayer()
    private var started = false
    private let header = PaneHeader()
    private var termTop: NSLayoutConstraint!
    var onAction: ((PaneHeader.Action) -> Void)? {
        get { header.onAction } set { header.onAction = newValue }
    }

    init(pane: Pane) {
        self.pane = pane
        term = TermView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.background.cgColor
        term.translatesAutoresizingMaskIntoConstraints = false
        addSubview(term)
        header.translatesAutoresizingMaskIntoConstraints = false
        header.isHidden = true
        addSubview(header)
        termTop = term.topAnchor.constraint(equalTo: topAnchor, constant: 6)
        NSLayoutConstraint.activate([
            term.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            term.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            termTop,
            term.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor),
            header.heightAnchor.constraint(equalToConstant: PaneHeader.height),
        ])
        if pane.url != nil {
            let b = BrowserView()
            b.translatesAutoresizingMaskIntoConstraints = false
            addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                b.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                b.topAnchor.constraint(equalTo: term.topAnchor),
                b.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ])
            term.isHidden = true
            browser = b
        }
        Theme.apply(to: term)
        Render.apply(to: term)
        term.wantsLayer = true
        term.layer?.backgroundColor = Theme.background.cgColor
        dim.backgroundColor = Theme.background.withAlphaComponent(0.35).cgColor
        dim.isHidden = true
        layer?.addSublayer(dim)
        ring.cornerRadius = 8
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
        if let b = browser, let u = pane.url { b.open(u); return }
        term.installOscHandlers()
        var (exe, args, argv0) = Self.program(env: env)
        // With `detach = true` the shell lives in jmuxd and this pane runs a client that attaches to it,
        // so quitting or updating jmux leaves the shell (and any agent in it) running.
        if AppState.detach, let d = Self.jmuxd {
            args = ["attach", pane.sessionID, "--", argv0, exe] + args
            exe = d; argv0 = "jmuxd"
        }
        term.startProcess(executable: exe, args: args, environment: env, execName: argv0, currentDirectory: cwd)
    }

    /// The jmuxd binary next to jmux in the app bundle.
    static var jmuxd: String? {
        let p = (Bundle.main.executablePath.map { ($0 as NSString).deletingLastPathComponent } ?? "") + "/jmuxd"
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    /// What a pane runs: the config's `command`, else the login shell. (executable, args, argv[0])
    static func program(env: [String]) -> (String, [String], String) {
        if let cmd = Theme.command, !cmd.isEmpty {
            // A command line (like Ghostty's): let sh parse it.
            if cmd.contains(" ") { return ("/bin/sh", ["-c", cmd], "sh") }
            if let exe = resolve(cmd, env: env) { return (exe, [], "-" + (exe as NSString).lastPathComponent) }
        }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let name = (shell as NSString).lastPathComponent
        // bash ignores --init-file as a login shell, so it starts plain and the init file does the login part.
        if name == "bash", let initFile = env.first(where: { $0.hasPrefix("JMUX_BASH_INIT=") })?.dropFirst(15),
           FileManager.default.fileExists(atPath: String(initFile)) {
            return (shell, ["--init-file", String(initFile)], "bash")
        }
        return (shell, [], "-" + name)
    }

    /// Find a bare command name on the pane's PATH (plus ~/.local/bin, where user installs live).
    static func resolve(_ cmd: String, env: [String]) -> String? {
        if cmd.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: cmd) ? cmd : nil }
        let path = env.first { $0.hasPrefix("PATH=") }.map { String($0.dropFirst(5)) } ?? "/usr/bin:/bin"
        let dirs = path.split(separator: ":").map(String.init) + [Home.path + "/.local/bin"]
        return dirs.map { "\($0)/\(cmd)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func setRing(unread: Bool, focused: Bool, multi: Bool, dim dimmed: Bool? = nil, agent: AgentState? = nil, broadcast: Bool = false) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if broadcast {
            // Every pane that will receive what you type wears the same orange ring.
            ring.borderWidth = 2
            ring.borderColor = NSColor.systemOrange.cgColor
        } else if unread {
            ring.borderWidth = 2
            ring.borderColor = Theme.accent.cgColor
        } else {
            ring.borderWidth = 0
        }
        dim.backgroundColor = Theme.background.withAlphaComponent(0.35).cgColor
        dim.isHidden = !((dimmed ?? multi) && !focused)
        CATransaction.commit()
        // Split panes get a header naming what runs in each; a lone pane doesn't need one.
        header.isHidden = !multi
        termTop.constant = multi ? PaneHeader.height + 4 : 6
        if pane.url != nil {
            header.update(title: pane.webLabel, detail: pane.webTitle.isEmpty ? nil : pane.url?.host.map { $0 + (pane.url?.port.map { ":\($0)" } ?? "") },
                          focused: focused, unread: unread, web: true, symbol: pane.isSim ? "iphone" : nil)
            return
        }
        let t = pane.title.trimmingCharacters(in: .whitespaces)
        let dir = pane.cwd == Home.path ? "~" : (pane.cwd as NSString).lastPathComponent
        if let n = pane.name, !n.isEmpty {
            // A name given to the pane (Rename Tab, or a teammate's tmux title) leads; what runs there follows.
            header.update(title: n, detail: t.isEmpty ? dir : t, focused: focused, unread: unread, agent: agent)
            return
        }
        header.update(title: t.isEmpty ? dir : t, detail: t.isEmpty ? nil : dir, focused: focused, unread: unread, agent: agent)
    }
}

/// Slim bar on top of a split pane: what's running, an unread dot, split and close buttons.
final class PaneHeader: NSView {
    enum Action { case splitRight, splitDown, close, focus }
    static let height: CGFloat = 26
    var onAction: ((Action) -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let agentLabel = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebar.cgColor
        icon.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        icon.contentTintColor = .tertiaryLabelColor
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .tertiaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        agentLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        agentLabel.isHidden = true
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dot.layer?.cornerRadius = 3
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
        for (sym, tip, act) in [("square.split.2x1", "Split Right (⌘D)", Action.splitRight),
                                ("square.split.1x2", "Split Down (⇧⌘D)", Action.splitDown),
                                ("xmark", "Close Pane (⌘W)", Action.close)] {
            let b = NSButton(image: NSImage(systemSymbolName: sym, accessibilityDescription: tip)!
                                .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))!,
                             target: self, action: #selector(tap(_:)))
            b.isBordered = false
            b.contentTintColor = .tertiaryLabelColor
            b.toolTip = tip
            b.tag = [Action.splitRight, .splitDown, .close].firstIndex(of: act)!
            b.widthAnchor.constraint(equalToConstant: 22).isActive = true
            buttons.append(b)
        }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [icon, label, detail, agentLabel, dot, spacer] + buttons)
        row.spacing = 6
        row.setCustomSpacing(2, after: buttons[0])
        row.setCustomSpacing(2, after: buttons[1])
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 6)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private var iconName = "terminal"
    func update(title: String, detail d: String?, focused: Bool, unread: Bool, web: Bool = false, symbol: String? = nil, agent: AgentState? = nil) {
        let name = symbol ?? (web ? "globe" : "terminal")
        if name != iconName {
            iconName = name
            icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        }
        label.stringValue = title
        label.textColor = focused ? .labelColor : .secondaryLabelColor
        detail.stringValue = d ?? ""
        detail.isHidden = d == nil
        dot.isHidden = !unread
        agentLabel.isHidden = agent == nil
        if let agent {
            agentLabel.stringValue = agent.label
            agentLabel.textColor = agent.nsColor
            agentLabel.toolTip = "Agent: \(agent.rawValue)"
        }
        icon.contentTintColor = focused ? .controlAccentColor : .tertiaryLabelColor
    }

    @objc private func tap(_ b: NSButton) { onAction?([Action.splitRight, .splitDown, .close][b.tag]) }

    override func mouseDown(with event: NSEvent) { onAction?(.focus) }
}

extension AgentState {
    var nsColor: NSColor {
        switch self {
        case .blocked: return .systemOrange
        case .working: return .systemGreen
        case .idle: return .secondaryLabelColor
        }
    }
}

/// Colours and font. Defaults are jmux's own; a Ghostty config (and its `theme`) overrides them.
enum Theme {
    static var background = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.098, alpha: 1)
    static var foreground = NSColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)
    static var cursor: NSColor = .controlAccentColor
    static var selection = NSColor(srgbRed: 0.25, green: 0.42, blue: 0.75, alpha: 0.55)
    static var palette: [UInt32] = [0x1d2026, 0xe5636b, 0x7ec699, 0xe6c07b, 0x61a6f2, 0xc386e8, 0x56c1cf, 0xc8ccd4,
                                    0x5c6370, 0xff7a82, 0x98dbb0, 0xf2d394, 0x82bcff, 0xd6a4f5, 0x7dd8e3, 0xffffff]
    static var fontFamily: String?

    /// Back to jmux's own look before re-reading config.
    static func reset() {
        background = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.098, alpha: 1)
        foreground = NSColor(srgbRed: 0.86, green: 0.88, blue: 0.91, alpha: 1)
        cursor = .controlAccentColor
        selection = NSColor(srgbRed: 0.25, green: 0.42, blue: 0.75, alpha: 0.55)
        palette = [0x1d2026, 0xe5636b, 0x7ec699, 0xe6c07b, 0x61a6f2, 0xc386e8, 0x56c1cf, 0xc8ccd4,
                   0x5c6370, 0xff7a82, 0x98dbb0, 0xf2d394, 0x82bcff, 0xd6a4f5, 0x7dd8e3, 0xffffff]
        fontFamily = nil
        command = nil
        configSources = []
        themeName = ""
    }
    static var sidebar: NSColor {
        (isLight ? background.blended(withFraction: 0.035, of: .black) : background.blended(withFraction: 0.045, of: .white)) ?? background
    }
    /// Light themes get a light window (aqua); everything else stays dark.
    static var isLight: Bool { isLight(background) }
    static var appearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }
    /// The colour faint lines and highlights are mixed from: white on dark themes, black on light ones.
    static var ink: NSColor { isLight ? .black : .white }
    /// The theme in use, after picking the light or dark half of `theme = light:A,dark:B`.
    static var themeName = ""
    /// The Mac's own light or dark setting (JMUX_APPEARANCE overrides it for QA).
    static var systemIsDark: Bool {
        if let f = ProcessInfo.processInfo.environment["JMUX_APPEARANCE"] { return f != "light" }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
    static let accent = NSColor.controlAccentColor
    static var configSources: [String] = []
    /// Ghostty-style `command`: what each pane runs instead of the login shell.
    static var command: String?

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

    /// Ghostty's config first (font, colours, theme, `command`), then jmux's own file on top.
    static func loadConfig() {
        let home = Home.path
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? "\(home)/.config"
        let ghostty = ["\(xdg)/ghostty/config", "\(home)/Library/Application Support/com.mitchellh.ghostty/config"]
            .first { FileManager.default.fileExists(atPath: $0) }
        for path in [ghostty, "\(xdg)/jmux/config"].compactMap({ $0 }) {
            guard let text = try? String(contentsOfFile: path) else { continue }
            let pairs = parse(text)
            if let theme = pairs.last(where: { $0.0 == "theme" })?.1 { applyTheme(theme, xdg: xdg, home: home) }
            apply(pairs)
            configSources.append(path)
        }
    }

    private static func themeDirs() -> [String] {
        let home = Home.path
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? "\(home)/.config"
        return ["\(xdg)/ghostty/themes", "\(xdg)/jmux/themes", "/Applications/Ghostty.app/Contents/Resources/ghostty/themes",
                "\(home)/Applications/Ghostty.app/Contents/Resources/ghostty/themes", Bundle.main.resourceURL?.appendingPathComponent("themes").path ?? ""] + Pack.folders("themes")
    }

    /// A theme's background, foreground and palette, for the gallery's swatches.
    static func preview(_ name: String) -> (bg: NSColor, fg: NSColor, palette: [NSColor])? {
        guard let path = themeDirs().map({ "\($0)/\(name)" }).first(where: { FileManager.default.fileExists(atPath: $0) }),
              let text = try? String(contentsOfFile: path) else { return nil }
        var bg = NSColor.black, fg = NSColor.white
        var pal = [NSColor](repeating: .gray, count: 16)
        for (k, v) in parse(text) {
            switch k {
            case "background": if let c = color(v) { bg = c }
            case "foreground": if let c = color(v) { fg = c }
            case "palette":
                let parts = v.split(separator: "=", maxSplits: 1)
                if parts.count == 2, let i = Int(parts[0].trimmingCharacters(in: .whitespaces)), (0..<16).contains(i), let c = color(String(parts[1])) { pal[i] = c }
            default: break
            }
        }
        return (bg, fg, pal)
    }

    static func isLight(_ c: NSColor) -> Bool {
        guard let c = c.usingColorSpace(.sRGB) else { return false }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.5
    }

    private static func applyTheme(_ theme: String, xdg: String, home: String) {
        // "theme = light:X,dark:Y" follows the Mac's light or dark setting.
        var name = theme
        if theme.contains(":") {
            let parts = theme.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let want = systemIsDark ? "dark:" : "light:"
            let pick = parts.first(where: { $0.hasPrefix(want) }) ?? parts.first ?? ""
            name = pick.firstIndex(of: ":").map { String(pick[pick.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? pick
        }
        themeName = name
        if let tp = themeDirs().map({ "\($0)/\(name)" }).first(where: { FileManager.default.fileExists(atPath: $0) }),
           let tt = try? String(contentsOfFile: tp) {
            apply(parse(tt))
        }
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
            case "command": command = v.isEmpty ? nil : v
            case "notify-after": if let n = Int(v), n > 0 { AppState.longRun = n }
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
