import Foundation
import Security
import SwiftUI

struct PaneInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let name: String?
    let cwd: String
    let agent: String?
    let status: String?
    let progress: Double?
    let isBrowser: Bool
    let focused: Bool
    var label: String {
        if let n = name, !n.isEmpty { return n }
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
        return (cwd as NSString).lastPathComponent
    }
}

struct WorkspaceInfo: Identifiable, Equatable {
    let id: String
    let index: Int
    let name: String
    let branch: String?
    let dirty: Bool
    let unread: Int
    let note: String?
    let pinned: Bool
    let group: String?
    let panes: [PaneInfo]

    /// The most urgent agent here: blocked, then working, then idle.
    var agent: String? {
        let states = panes.compactMap(\.agent)
        return ["blocked", "working", "idle"].first { states.contains($0) }
    }
    var terminals: [PaneInfo] { panes.filter { !$0.isBrowser } }
    var mainPane: PaneInfo? { panes.first { $0.agent == agent && agent != nil } ?? terminals.first { $0.focused } ?? terminals.first }
}

struct WaitingInfo: Identifiable, Equatable {
    let id: String       // pane id
    let workspace: String
    let why: String
}

/// Keeps the pairing in the Keychain, this device only.
enum PairingStore {
    private static let account = "pairing"
    private static let service = "com.jaybulb.jmux.ios"

    static func load() -> Pairing? {
        var out: AnyObject?
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data {
            return try? JSONDecoder().decode(Pairing.self, from: d)
        }
        // Fallback for builds without a keychain entitlement (unsigned simulator builds).
        return UserDefaults.standard.data(forKey: "pairing.fallback").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
    }

    static func save(_ p: Pairing?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "pairing.fallback")
        guard let p, let d = try? JSONEncoder().encode(p) else { return }
        var add = base
        add[kSecValueData as String] = d
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess { UserDefaults.standard.set(d, forKey: "pairing.fallback") }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Link: Equatable { case unpaired, connecting, connected, failed(String) }

    @Published var pairing: Pairing?
    @Published var link: Link = .unpaired
    @Published var workspaces: [WorkspaceInfo] = []
    @Published var waiting: [WaitingInfo] = []
    @Published var macName = ""
    @Published var lastUpdate: Date?
    /// The navigation stack: workspace ids.
    @Published var path: [String] = []

    private var client: RemoteClient?
    var linkClient: RemoteClient? { client }
    private var poll: Task<Void, Never>?
    private let qaOut: URL? = ProcessInfo.processInfo.environment["JMUX_QA_OUT"].map { URL(fileURLWithPath: $0) }

    init() {
        let env = ProcessInfo.processInfo.environment
        if let l = env["JMUX_PAIR"], var p = Pairing(link: l) {
            if let h = env["JMUX_QA_HOST"] { p.host = h }
            pairing = p
        } else {
            pairing = PairingStore.load()
        }
        link = pairing == nil ? .unpaired : .connecting
        // QA: tell the test the first frame is up.
        if qaOut != nil { Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 1_200_000_000); self?.writeQA() } }
    }

    /// From a scanned code, a pasted link or a jmux:// URL opened on the phone.
    @discardableResult
    func pair(_ text: String) -> Bool {
        guard let p = Pairing(link: text) else { return false }
        PairingStore.save(p)
        pairing = p
        reconnect()
        return true
    }

    func unpair() {
        // Tell the Mac to stop alerting this phone while there's still a link to say it on.
        if Alerts.shared.on, let c = client {
            client = nil
            Task { await Alerts.shared.turnOff(over: c); c.close() }
        } else { Task { await Alerts.shared.turnOff(over: nil) } }
        stop()
        PairingStore.save(nil)
        pairing = nil
        workspaces = []; waiting = []
        link = .unpaired
    }

    func start() { if poll == nil, pairing != nil { reconnect() } }

    func stop() {
        poll?.cancel(); poll = nil
        client?.close(); client = nil
    }

    func reconnect() {
        stop()
        guard let p = pairing else { return }
        link = .connecting
        poll = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.client == nil {
                    let c = RemoteClient(pairing: p)
                    do {
                        // Bonjour finds the Mac on this network even if its address changed; the address in the
                        // code covers other networks (Tailscale, a VPN).
                        let qa = ProcessInfo.processInfo.environment["JMUX_QA_HOST"] != nil
                        do { if qa { throw RemoteError.timeout }; try await c.connect(.bonjour) } catch { try await c.connect(.direct) }
                        c.onClose = { [weak self] why in Task { @MainActor in self?.dropped(why) } }
                        self.client = c
                        let hello = try await c.call(["hello"])
                        self.macName = qa ? p.name : hello.split(separator: "\t").last.map(String.init) ?? p.name
                        self.link = .connected
                        Alerts.shared.linked()
                    } catch {
                        self.link = .failed(error.localizedDescription)
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        continue
                    }
                }
                await self.refresh()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func dropped(_ why: String) {
        client = nil
        if pairing != nil, poll != nil { link = .connecting }
    }

    func refresh() async {
        guard let c = client else { return }
        do {
            let json = try await c.call(["list-json"])
            let w = try await c.call(["waiting"])
            workspaces = Self.parse(json)
            waiting = w.split(separator: "\n").compactMap { line in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                return f.count >= 2 ? WaitingInfo(id: f[0], workspace: f[1], why: f.count > 2 ? f[2] : "") : nil
            }
            lastUpdate = Date()
            writeQA()
            // QA: open a workspace by name, as a tap would.
            if let want = ProcessInfo.processInfo.environment["JMUX_QA_OPEN"], !qaOpened, let ws = workspaces.first(where: { $0.name == want }) {
                qaOpened = true
                path = [ws.id]
            }
        } catch {
            client?.close(); client = nil
            link = .connecting
        }
    }

    // MARK: actions

    @discardableResult
    func run(_ args: [String]) async -> String {
        guard let c = client else { return "error: not connected" }
        let r = (try? await c.call(args)) ?? "error: no answer"
        await refresh()
        return r
    }

    /// Like run, without reading everything back after.
    func ask(_ args: [String]) async -> String? { try? await client?.call(args) }

    func allow(_ pane: String) async { await run(["decide", "allow", pane]) }
    func deny(_ pane: String) async { await run(["decide", "deny", pane]) }
    func reply(_ pane: String, _ text: String) async { await run(["decide", "reply", pane, text]) }

    /// Type into a pane. "\r" is Return; the Mac side turns \r, \n, \e and \003 escapes into keys.
    func type(_ text: String, into pane: String) async { await run(["send", text, pane]) }

    /// A message for the agent: typed now if it's idle, else handed over when it finishes its turn.
    func message(_ text: String, to pane: String) async -> String { await run(["msg", text, pane]) }

    func read(_ pane: String, lines: Int = 300) async -> String {
        guard let c = client else { return "" }
        return (try? await c.call(["read", pane, String(lines)])) ?? ""
    }

    // MARK: parsing

    static func parse(_ json: String) -> [WorkspaceInfo] {
        guard let arr = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        return arr.map { w in
            let panes = (w["panes"] as? [[String: Any]] ?? []).map { p in
                PaneInfo(id: p["id"] as? String ?? "", title: p["title"] as? String ?? "", name: p["name"] as? String,
                         cwd: p["cwd"] as? String ?? "", agent: p["agent"] as? String, status: p["status"] as? String,
                         progress: p["progress"] as? Double, isBrowser: p["url"] != nil, focused: p["focused"] as? Bool ?? false)
            }
            return WorkspaceInfo(id: w["id"] as? String ?? "", index: w["index"] as? Int ?? 0, name: w["name"] as? String ?? "",
                                 branch: w["branch"] as? String, dirty: w["dirty"] as? Bool ?? false, unread: w["unread"] as? Int ?? 0,
                                 note: w["note"] as? String, pinned: w["pinned"] as? Bool ?? false, group: w["group"] as? String,
                                 panes: panes)
        }
    }

    // MARK: QA

    /// Under QA, what the app shows, as JSON the test reads from outside.
    private func writeQA() {
        guard let qaOut else { return }
        let o: [String: Any] = ["link": link == .connected ? "connected" : "other", "mac": macName,
                                "workspaces": workspaces.map(\.name), "waiting": waiting.map(\.workspace),
                                "blocked": workspaces.filter { $0.agent == "blocked" }.map(\.name),
                                "open": workspaces.first { $0.id == path.first }?.name ?? ""]
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) { try? d.write(to: qaOut) }
        // QA: answer the first waiting agent once, as a tap on Allow would.
        if ProcessInfo.processInfo.environment["JMUX_QA_ALLOW"] == "1", !qaAllowed, let first = waiting.first {
            qaAllowed = true
            Task { await allow(first.id) }
        }
    }
    private var qaAllowed = false
    private var qaOpened = false
}

extension Color {
    static func agent(_ s: String?) -> Color {
        switch s {
        case "blocked": return .orange
        case "working": return .green
        default: return .secondary
        }
    }
}

func agentLabel(_ s: String?) -> String? {
    switch s {
    case "blocked": return "Needs you"
    case "working": return "Working"
    case "idle": return "Idle"
    default: return nil
    }
}
