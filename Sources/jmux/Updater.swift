import AppKit
import SwiftUI

/// Checks GitHub for a newer jmux release, downloads it, swaps the bundle in place and relaunches.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    nonisolated static let repo = "nulljosh/jmux"

    enum Status: Equatable {
        case idle, checking, upToDate, available(String), installing, failed(String)
    }

    @Published var status: Status = .idle
    /// The release an update would install, and the notes What's New shows.
    @Published private(set) var next: Release?
    @Published private(set) var notes: [Release] = []

    nonisolated static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "4.10.0" > "4.9.2"
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let p = { (s: String) in s.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").map { Int($0) ?? 0 } }
        let x = p(a), y = p(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Looks for a newer release. When there is one, What's New opens with everything since this version.
    func check() {
        status = .checking
        Task {
            do {
                let all = try await Release.fetch()
                if let r = all.first(where: { $0.zip != nil }), Self.isNewer(r.version, than: Self.current) {
                    next = r
                    notes = Release.between(all, after: Self.current, upTo: r.version)
                    status = .available(r.version)
                    (NSApp.delegate as? AppDelegate)?.openWhatsNew(key: true)
                } else {
                    next = nil
                    status = .upToDate
                }
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    /// The notes of the version that's running, and of the ones skipped since `after`.
    func loadNotes(after: String?, then: (@MainActor () -> Void)? = nil) {
        notes = []
        status = .checking
        Task {
            do {
                let all = try await Release.fetch()
                guard next == nil else { return }   // a check found an update meanwhile; its notes stay
                notes = after.map { Release.between(all, after: $0, upTo: Self.current) } ?? all.filter { $0.version == Self.current }
                status = .idle
                then?()
            } catch {
                // At launch nobody asked, so a missing network isn't an error to show in Settings.
                status = then == nil ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    func install() {
        guard let url = next?.zip else { return }
        status = .installing
        Task {
            do {
                let (tmpZip, _) = try await URLSession.shared.download(from: url)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jmux-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try run("/usr/bin/ditto", ["-x", "-k", tmpZip.path, dir.path])
                let newApp = dir.appendingPathComponent("jmux.app")
                guard let b = Bundle(url: newApp), let archs = b.executableArchitectures?.map({ $0.intValue }) else {
                    throw Fail("Download has no jmux.app")
                }
                #if arch(x86_64)
                let need = NSBundleExecutableArchitectureX86_64
                #else
                let need = NSBundleExecutableArchitectureARM64
                #endif
                guard archs.contains(need) else { throw Fail("This release doesn't run on this Mac's chip") }
                try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
                relaunch(replacingWith: newApp)
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    /// A detached shell waits for this process to exit, swaps the bundle, and opens it again.
    private func relaunch(replacingWith newApp: URL) {
        let old = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf "$1" && /usr/bin/ditto "$2" "$1" && /usr/bin/open "$1"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", old, newApp.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw Fail("\((tool as NSString).lastPathComponent) failed") }
    }

    struct Fail: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
}

@MainActor
struct UpdateSection: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        Section {
            HStack {
                Text("jmux \(Updater.current)")
                Spacer()
                Button("What's New") { NSApp.sendAction(#selector(AppDelegate.showWhatsNew(_:)), to: nil, from: nil) }
                switch updater.status {
                case .idle, .upToDate, .failed:
                    Button("Check for Updates") { updater.check() }
                case .checking, .installing:
                    ProgressView().controlSize(.small)
                case .available(let v):
                    Button("Install \(v) & Relaunch") { updater.install() }
                }
            }
            switch updater.status {
            case .upToDate: Text("You're on the latest version.").font(.caption).foregroundStyle(.secondary)
            case .available: Text("Relaunching closes open panes; your workspaces come back.").font(.caption).foregroundStyle(.secondary)
            case .installing: Text("Downloading…").font(.caption).foregroundStyle(.secondary)
            case .failed(let e): Text(e).font(.caption).foregroundStyle(.red)
            default: EmptyView()
            }
        } header: { Text("Updates") }
    }
}
