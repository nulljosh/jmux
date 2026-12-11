import AppKit

/// 10.0: the GPU renderer, and not drawing what nobody can see.
enum Render {
    /// `renderer = metal` draws panes on the GPU (SwiftTerm's Metal renderer: a glyph atlas and quads).
    /// Anything else, or a Mac where Metal can't start, keeps the CoreText renderer.
    static var wantsMetal: Bool { (ConfigFile.value("renderer") ?? "").lowercased() == "metal" }

    static func apply(to t: TermView) {
        do { try t.setUseMetal(wantsMetal) } catch { NSLog("jmux: Metal renderer unavailable, using CoreText: \(error)") }
    }

    /// A window covered by others or minimized stops drawing its panes until it shows again.
    /// Panes in background workspaces, hidden tabs and behind a zoomed pane are out of the window, so they never draw.
    static func setOnScreen(_ visible: Bool, content: NSView) {
        guard content.isHidden == visible else { return }
        content.isHidden = !visible
        if visible {
            func dirty(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(dirty) }
            dirty(content)
        }
    }
}
