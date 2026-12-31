import Combine
import AppKit
import SwiftUI

struct PaletteItem: Identifiable {
    let id = UUID()
    let title: String
    var subtitle: String? = nil
    let symbol: String
    var shortcut: String? = nil
    let run: () -> Void
}

final class PaletteModel: ObservableObject {
    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
    var items: [PaletteItem] = []
    var onClose: () -> Void = {}
    /// Set for search mode (⌥⌘F): results come from this instead of fuzzy-matching `items`.
    var search: ((String) -> [PaletteItem])?
    var placeholder = "Search actions and workspaces"
    /// Set for a plain text prompt (rename): return hands over the text, and there is no list.
    var submit: ((String) -> Void)?

    var filtered: [PaletteItem] {
        if let search { return query.trimmingCharacters(in: .whitespaces).count < 2 ? [] : search(query) }
        let q = query.lowercased().filter { !$0.isWhitespace }
        guard !q.isEmpty else { return items }
        return items.compactMap { item -> (PaletteItem, Int)? in
            guard let s = Self.score(q, item.title.lowercased() + " " + (item.subtitle ?? "").lowercased()) else { return nil }
            return (item, s)
        }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
    }

    /// Subsequence match; rewards consecutive hits and word starts. nil = no match.
    static func score(_ q: String, _ text: String) -> Int? {
        let t = Array(text), qs = Array(q)
        var qi = 0, score = 0, run = 0, prev: Character = " "
        for c in t {
            if qi < qs.count, c == qs[qi] {
                run += 1
                score += 1 + run * 2 + (prev == " " || prev == "/" || prev == "-" ? 6 : 0)
                qi += 1
            } else { run = 0 }
            prev = c
        }
        return qi == qs.count ? score : nil
    }

    func move(_ d: Int) {
        let n = min(filtered.count, 60)
        guard n > 0 else { return }
        selection = (selection + d + n) % n
    }

    func runSelected() {
        if let submit { let text = query; onClose(); return submit(text) }
        let list = filtered
        guard list.indices.contains(selection) else { return }
        let item = list[selection]
        onClose()
        DispatchQueue.main.async { item.run() }
    }
}

@MainActor
struct PaletteView: View {
    @ObservedObject var model: PaletteModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: model.submit == nil ? "magnifyingglass" : "pencil").foregroundStyle(.secondary)
                TextField(model.placeholder, text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit { model.runSelected() }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            if model.submit == nil { results }
        }
        .frame(width: model.submit == nil ? 560 : 380)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: Theme.sidebar)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.09)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
        .onAppear {
            focused = true
            // The old name starts selected, so typing replaces it.
            if model.submit != nil { DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } }
        }
    }

    @ViewBuilder private var results: some View {
        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
        let list = Array(model.filtered.prefix(60).enumerated())
        if list.isEmpty {
            Text("No matches").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 18)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(list, id: \.element.id) { i, item in
                            row(item, selected: i == model.selection)
                                .id(i)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selection = i; model.runSelected() }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 340)
                .onChange(of: model.selection) { proxy.scrollTo($0) }
            }
        }
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 18)
                .foregroundStyle(selected ? Color.white : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                if let s = item.subtitle {
                    Text(s).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.white.opacity(0.75) : Color.secondary)
                }
            }
            Spacer()
            if let k = item.shortcut {
                Text(k).font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: item.subtitle == nil ? 32 : 40)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor : Color.clear))
    }
}

/// Full-window layer: dims the window, closes on outside click.
final class PaletteHost: NSView {
    var onOutsideClick: (() -> Void)?
    weak var panel: NSView?
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let panel, panel.frame.contains(p) { return }
        onOutsideClick?()
    }
}

/// Borderless key-capable panel that floats over the main window.
final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PaletteController: NSObject, NSWindowDelegate {
    private(set) var model: PaletteModel?
    private var panel: PalettePanel?
    private var monitor: Any?
    private var sizeWatch: Any?
    weak var parent: NSWindow?
    var onClosed: () -> Void = {}

    var isOpen: Bool { panel != nil }

    func open(items: [PaletteItem], query: String = "", search: ((String) -> [PaletteItem])? = nil, placeholder: String? = nil, submit: ((String) -> Void)? = nil) {
        guard let parent, panel == nil else { return }
        let m = PaletteModel()
        m.items = items
        m.search = search
        m.submit = submit
        if let placeholder { m.placeholder = placeholder }
        m.query = query
        m.onClose = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: PaletteView(model: m).padding(40))  // room for the shadow
        let p = PalettePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.contentView = host
        p.delegate = self
        panel = p
        model = m
        fit()
        parent.addChildWindow(p, ordered: .above)
        p.makeKey()
        sizeWatch = m.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.fit() } }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let m = self.model else { return e }
            switch e.keyCode {
            case 125: m.move(1); return nil          // ↓
            case 126: m.move(-1); return nil         // ↑
            case 53: self.close(); return nil        // esc
            case 36, 76: m.runSelected(); return nil // return
            default: return e
            }
        }
    }

    /// Keep the panel hugging its content, pinned under the top of the main window.
    private func fit() {
        guard let p = panel, let parent, let v = p.contentView else { return }
        let size = v.fittingSize
        let f = parent.frame
        p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - 60 - size.height, width: size.width, height: size.height), display: true)
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        sizeWatch = nil
        if let p = panel { parent?.removeChildWindow(p); p.orderOut(nil) }
        panel = nil
        model = nil
        onClosed()
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking anywhere else dismisses it, like Spotlight.
        DispatchQueue.main.async { [weak self] in if self?.panel?.isKeyWindow == false { self?.close() } }
    }

    var windowNumber: Int? { panel?.windowNumber }
}

extension AppDelegate {
    /// ⌥⌘F: every pane's text, scrollback included, searched as you type. Newest matches first.
    func openSearch(query: String = "") {
        if palette.isOpen { palette.close() }
        let snapshot: [(Pane, [String])] = state.workspaces.flatMap { $0.panes }.compactMap { p in
            guard p.url == nil else { return nil }
            let t = p.view.term.getTerminal()
            // A row that fills the full width wrapped onto the next one: join them so a long line matches whole.
            var lines: [String] = []
            var full = false
            for row in String(decoding: t.getBufferAsData(), as: UTF8.self).components(separatedBy: "\n") {
                if full, !lines.isEmpty { lines[lines.count - 1] += row } else { lines.append(row) }
                full = row.count >= t.cols
            }
            return (p, lines)
        }
        palette.open(items: [], query: query, search: { [weak self] q in
            let needle = q.lowercased()
            var hits: [PaletteItem] = []
            for (p, lines) in snapshot {
                for (i, line) in lines.enumerated().reversed() where line.lowercased().contains(needle) {
                    let text = line.trimmingCharacters(in: .whitespaces)
                    let ws = p.workspace?.displayName ?? ""
                    hits.append(PaletteItem(title: String(text.prefix(140)), subtitle: ws, symbol: "text.magnifyingglass", shortcut: nil) { [weak self, weak p] in
                        guard let self, let p else { return }
                        self.state.reveal(p)
                        DispatchQueue.main.async { p.view.term.scrollTo(row: max(0, i - 3)) }
                    })
                    if hits.count >= 200 { break }
                }
            }
            return hits
        }, placeholder: "Search every pane")
    }

    /// Everything the palette can do: actions first, then every workspace to jump to.
    func paletteItems() -> [PaletteItem] {
        // Built from the menu, so every action is here with its current shortcut (keybinds included).
        let skip: Set<String> = ["about-jmux", "hide-jmux", "hide-others", "quit-jmux", "copy", "paste", "select-all",
                                 "minimize", "zoom", "command-palette", "enter-full-screen", "use-selection-for-find"]
        let symbols: [String: String] = [
            "new-workspace": "plus", "new-tab": "plus.rectangle.on.rectangle", "split-right": "square.split.2x1",
            "split-down": "square.split.1x2", "zoom-pane": "arrow.up.left.and.arrow.down.right", "close-pane": "xmark",
            "close-workspace": "xmark.square", "reopen-closed-pane": "arrow.uturn.backward", "jump-to-latest-unread": "bell.badge",
            "show-notifications": "bell", "mark-all-read": "checkmark.circle", "rename-workspace": "pencil", "rename-tab": "pencil",
            "settings": "gearshape", "toggle-sidebar": "sidebar.left", "find": "magnifyingglass", "find-next": "magnifyingglass",
            "find-previous": "magnifyingglass", "bigger": "textformat.size.larger", "smaller": "textformat.size.smaller",
            "last-workspace": "arrow.left.arrow.right", "previous-prompt": "chevron.up", "next-prompt": "chevron.down",
            "clear-scrollback": "eraser",
        ]
        var items: [PaletteItem] = Keybinds.items(NSApp.mainMenu).compactMap { mi in
            let name = Keybinds.actionName(mi.title)
            guard !skip.contains(name), !name.hasPrefix("workspace-") else { return nil }
            let title = mi.title == "Bigger" ? "Bigger Text" : mi.title == "Smaller" ? "Smaller Text" : mi.title
            let sym = symbols[name] ?? (name.hasPrefix("focus-pane") ? "rectangle.split.2x2" : "command")
            return PaletteItem(title: title, symbol: sym, shortcut: Keybinds.display(mi)) { [weak self] in
                if mi.action == NSSelectorFromString("performFindPanelAction:") {
                    self?.state.selected?.focused.view.term.performFindPanelAction(mi)
                } else {
                    NSApp.sendAction(mi.action!, to: mi.target, from: mi)
                }
            }
        }
        if let ws = state.selected {
            for b in ws.plugins {
                for (i, it) in b.items.enumerated() where it.action != nil {
                    items.append(PaletteItem(title: it.title, subtitle: b.text.isEmpty ? b.plugin : "\(b.plugin) · \(b.text)", symbol: "puzzlepiece.extension") { [weak self] in
                        self?.state.pluginAction(ws, plugin: b.plugin, item: i + 1)
                    })
                }
            }
        }
        if let plan = state.taskPlan, plan.state == .ready {
            items.append(PaletteItem(title: "Start Tasks: \(plan.goal)", subtitle: "\(plan.count) tasks", symbol: "checklist") { [weak self] in
                _ = self?.state.startPlan()
            })
        }
        for it in state.taskRun?.items ?? [] where it.state == .done {
            items.append(PaletteItem(title: "Merge Task: \(it.text)", subtitle: it.branch, symbol: "arrow.triangle.merge", shortcut: nil) { [weak self] in
                _ = self?.state.mergeTask(it.n)
            })
        }
        let held = state.heldPanes.count
        if held > 0 {
            items.append(PaletteItem(title: "Send Held Prompts Now", subtitle: "\(held) held for the plan's limit", symbol: "play.circle", shortcut: nil) { [weak self] in
                self?.state.releaseHeld(force: true)
            })
        }
        items.append(PaletteItem(title: "Set Up Agent Hooks", symbol: "link", shortcut: nil) { [weak self] in
            _ = try? Hooks.setupClaude(); _ = try? Hooks.setupCodex(); self?.showSettings(nil)
        })
        for h in state.sshHosts() {
            items.append(PaletteItem(title: "SSH to \(h)", subtitle: "a workspace on \(h)", symbol: "network", shortcut: nil) { [weak self] in
                self?.state.openSSH(host: h)
            })
        }
        if let pc = state.projectCommands(from: state.selected?.focused.cwd) {
            for c in pc.commands {
                items.append(PaletteItem(title: "Run \(c.name)", subtitle: c.command, symbol: "play", shortcut: nil) { [weak self] in
                    self?.state.runProjectCommand(c.name)
                })
            }
        }
        for (i, ws) in state.workspaces.enumerated() {
            items.append(PaletteItem(title: ws.displayName, subtitle: ws.branch.map { "\($0) · \(ws.shortCwd)" } ?? ws.shortCwd,
                                     symbol: "rectangle.stack", shortcut: i < 9 ? "⌘\(i + 1)" : nil) { [weak self] in self?.state.select(ws) })
        }
        return items
    }
}
