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

    var filtered: [PaletteItem] {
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
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search actions and workspaces", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit { model.runSelected() }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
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
        .frame(width: 560)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: Theme.sidebar)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
        .onAppear { focused = true }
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

    func open(items: [PaletteItem], query: String = "") {
        guard let parent, panel == nil else { return }
        let m = PaletteModel()
        m.items = items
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
    /// Everything the palette can do: actions first, then every workspace to jump to.
    func paletteItems() -> [PaletteItem] {
        var items: [PaletteItem] = [
            PaletteItem(title: "New Workspace", symbol: "plus", shortcut: "⌘N") { [weak self] in self?.state.newWorkspace() },
            PaletteItem(title: "New Tab", symbol: "plus.rectangle.on.rectangle", shortcut: "⌘T") { [weak self] in self?.state.newTab() },
            PaletteItem(title: "Split Right", symbol: "square.split.2x1", shortcut: "⌘D") { [weak self] in self?.state.split(vertical: false) },
            PaletteItem(title: "Split Down", symbol: "square.split.1x2", shortcut: "⇧⌘D") { [weak self] in self?.state.split(vertical: true) },
            PaletteItem(title: "Zoom Pane", symbol: "arrow.up.left.and.arrow.down.right", shortcut: "⇧⌘↩") { [weak self] in self?.state.toggleZoom() },
            PaletteItem(title: "Jump to Latest Unread", symbol: "bell.badge", shortcut: "⇧⌘U") { [weak self] in self?.state.jumpToLatestUnread() },
            PaletteItem(title: "Show Notifications", symbol: "bell", shortcut: "⇧⌘I") { [weak self] in self?.showNotes(nil) },
            PaletteItem(title: "Mark All Read", symbol: "checkmark.circle", shortcut: "⇧⌘K") { [weak self] in self?.state.clearNotes() },
            PaletteItem(title: "Rename Workspace…", symbol: "pencil", shortcut: "⇧⌘R") { [weak self] in self?.rename(nil) },
            PaletteItem(title: "Rename Tab…", symbol: "pencil", shortcut: "⇧⌘T") { [weak self] in self?.renameTab(nil) },
            PaletteItem(title: "Settings…", symbol: "gearshape", shortcut: "⌘,") { [weak self] in self?.showSettings(nil) },
            PaletteItem(title: "Toggle Sidebar", symbol: "sidebar.left", shortcut: "⌘B") { [weak self] in self?.window.toggleSidebar() },
            PaletteItem(title: "Find…", symbol: "magnifyingglass", shortcut: "⌘F") { [weak self] in
                let i = NSMenuItem(); i.tag = 1
                self?.state.selected?.focused.view.term.performFindPanelAction(i)
            },
            PaletteItem(title: "Bigger Text", symbol: "textformat.size.larger", shortcut: "⌘=") { [weak self] in self?.biggerFont(nil) },
            PaletteItem(title: "Smaller Text", symbol: "textformat.size.smaller", shortcut: "⌘-") { [weak self] in self?.smallerFont(nil) },
            PaletteItem(title: "Close Pane", symbol: "xmark", shortcut: "⌘W") { [weak self] in self?.closePane(nil) },
            PaletteItem(title: "Close Workspace", symbol: "xmark.square", shortcut: "⇧⌘W") { [weak self] in self?.closeWorkspace(nil) },
        ]
        for (i, ws) in state.workspaces.enumerated() {
            items.append(PaletteItem(title: ws.displayName, subtitle: ws.branch.map { "\($0) · \(ws.shortCwd)" } ?? ws.shortCwd,
                                     symbol: "rectangle.stack", shortcut: i < 9 ? "⌘\(i + 1)" : nil) { [weak self] in self?.state.select(ws) })
        }
        return items
    }
}
