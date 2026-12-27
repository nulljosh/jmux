import AppKit
import SwiftUI

/// A published release, as GitHub lists it.
struct Release: Equatable {
    let version: String
    let notes: String
    let zip: URL?

    /// Every full release in GitHub's list, newest first.
    static func parse(_ data: Data) throws -> [Release] {
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw Updater.Fail("No release found") }
        return list.compactMap { r in
            guard let tag = r["tag_name"] as? String, r["draft"] as? Bool != true, r["prerelease"] as? Bool != true else { return nil }
            let zip = (r["assets"] as? [[String: Any]])?.first { $0["name"] as? String == "jmux.zip" }?["browser_download_url"] as? String
            return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "v")), notes: r["body"] as? String ?? "", zip: zip.flatMap { URL(string: $0) })
        }.sorted { Updater.isNewer($0.version, than: $1.version) }
    }

    // ponytail: the newest 30; page it if anyone updates across more than that
    static func fetch() async throws -> [Release] {
        let url = (AppState.qa ? ProcessInfo.processInfo.environment["JMUX_RELEASES"] : nil) ?? "https://api.github.com/repos/\(Updater.repo)/releases?per_page=30"
        guard let u = URL(string: url) else { throw Updater.Fail("No release found") }
        var req = URLRequest(url: u)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return try parse(try await URLSession.shared.data(for: req).0)
    }

    /// The releases someone going from one version to another hasn't seen.
    static func between(_ all: [Release], after: String, upTo: String) -> [Release] {
        all.filter { Updater.isNewer($0.version, than: after) && !Updater.isNewer($0.version, than: upTo) }
    }

    /// The notes line by line. Release notes are paragraphs, bullets and headings, so that is all this reads.
    enum Line: Equatable { case heading(String), bullet(String), text(String) }
    var lines: [Line] {
        notes.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
            .components(separatedBy: .newlines).compactMap { raw in
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { return nil }
                if t.hasPrefix("- ") || t.hasPrefix("* ") { return .bullet(String(t.dropFirst(2))) }
                let h = t.drop { $0 == "#" }
                if h.count < t.count, h.hasPrefix(" ") { return .heading(h.trimmingCharacters(in: .whitespaces)) }
                return .text(t)
            }
    }
}

/// Before an update: what you'd get, and the button for it. After one: what you got.
@MainActor
struct WhatsNewView: View {
    @ObservedObject var updater = Updater.shared
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(updater.next.map { "jmux \($0.version) is available" } ?? "What's New in jmux").font(.title2.weight(.semibold))
                    Text(updater.next == nil ? "Version \(Updater.current)" : "You have \(Updater.current)").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(updater.notes, id: \.version) { r in
                        VStack(alignment: .leading, spacing: 9) {
                            if updater.notes.count > 1 { Text(r.version).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader) }
                            if r.lines.isEmpty { Text("No notes for this version.").foregroundStyle(.secondary) }
                            ForEach(Array(r.lines.enumerated()), id: \.offset) { _, l in line(l) }
                        }
                    }
                    if updater.notes.isEmpty { empty }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(minWidth: 460, minHeight: 360)
    }

    @ViewBuilder private var empty: some View {
        switch updater.status {
        case .checking: ProgressView().frame(maxWidth: .infinity)
        case .failed: Text("Couldn't get the release notes.").foregroundStyle(.secondary)
        default: Text("No notes for this version.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func line(_ l: Release.Line) -> some View {
        switch l {
        case .heading(let s): Text(inline(s)).font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
        case .text(let s): Text(inline(s)).fixedSize(horizontal: false, vertical: true)
        case .bullet(let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(inline(s)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if case .failed(let e) = updater.status {
                Text(e).font(.caption).foregroundStyle(.red).lineLimit(2)
            } else if updater.next != nil {
                Text(updater.status == .installing ? "Downloading…" : "Relaunching closes open panes; your workspaces come back.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if updater.next == nil {
                Button("Continue", action: close).keyboardShortcut(.defaultAction)
            } else if updater.status == .installing {
                ProgressView().controlSize(.small)
            } else {
                Button("Later", action: close).keyboardShortcut(.cancelAction)
                Button("Install & Relaunch") { updater.install() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

@MainActor
extension AppDelegate {
    /// jmux → What's New: the update that's waiting, or else the version you have.
    @objc func showWhatsNew(_ sender: Any?) {
        if Updater.shared.next == nil { Updater.shared.loadNotes(after: nil) }
        openWhatsNew(key: true)
    }

    /// Once after each update. A first install has nothing new to say, and without a network it asks again next launch.
    func whatsNewAfterUpdate(returning: Bool) {
        if AppState.qa, ProcessInfo.processInfo.environment["JMUX_RELEASES"] == nil { return }
        let file = state.supportDir.appendingPathComponent("seen-version"), now = Updater.current
        let seen = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = { try? now.write(to: file, atomically: true, encoding: .utf8) }
        guard returning, seen.map({ Updater.isNewer(now, than: $0) }) ?? true else { _ = mark(); return }
        Updater.shared.loadNotes(after: seen) { [weak self] in
            _ = mark()
            // Behind the keyboard: whatever is being typed stays in the terminal.
            if !Updater.shared.notes.isEmpty { self?.openWhatsNew(key: false) }
        }
    }

    func openWhatsNew(key: Bool) {
        if whatsNewWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 520), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "What's New"
            w.appearance = Theme.appearance
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: WhatsNewView { [weak w] in w?.close() })
            w.setContentSize(NSSize(width: 540, height: 520))
            w.center()
            whatsNewWindow = w
        }
        if AppState.qa { whatsNewWindow?.setFrameOrigin(NSPoint(x: -9000, y: -6000)); whatsNewWindow?.orderBack(nil) }
        else if key { whatsNewWindow?.makeKeyAndOrderFront(nil) }
        else { whatsNewWindow?.orderFront(nil) }
    }

    /// QA: whatsnew [check|show|close]. The window's state, what it offers, and the versions in it.
    func whatsNewCommand(_ what: String) -> String {
        switch what {
        case "check": Updater.shared.check()
        case "show": showWhatsNew(nil)
        case "close": whatsNewWindow?.close()
        default: break
        }
        let u = Updater.shared
        return "\(whatsNewWindow?.isVisible == true ? "open" : "closed")\t\(u.next?.version ?? "-")\t\(u.notes.map { "\($0.version):\($0.lines.count)" }.joined(separator: ","))"
    }
}
