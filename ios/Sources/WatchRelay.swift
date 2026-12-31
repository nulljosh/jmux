import Foundation
import WatchConnectivity

/// Answers the watch. A watch can't open jmux's connection itself, so the iPhone does it, even from the background.
final class WatchRelay: NSObject, WCSessionDelegate {
    static let shared = WatchRelay()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let cmd = message["cmd"] as? String ?? "", pane = message["pane"] as? String ?? ""
        let why = message["why"] as? String ?? "", text = message["text"] as? String ?? ""
        Task { replyHandler(await Self.answer(cmd, pane: pane, why: why, text: text)) }
    }

    private static func answer(_ cmd: String, pane: String, why: String, text: String) async -> [String: Any] {
        guard let pairing = PairingStore.load() else { return ["error": "Pair your Mac in jmux on your iPhone."] }
        let client = RemoteClient(pairing: pairing)
        defer { client.close() }
        do {
            do { try await client.connect(.bonjour) } catch { try await client.connect(.direct) }
            let rows = try await waiting(client)
            guard ["allow", "deny", "reply"].contains(cmd) else { return ["waiting": rows] }
            // never answer a question the watch hasn't shown
            guard rows.contains(where: { $0["pane"] == pane && $0["why"] == why }) else {
                return ["waiting": rows, "error": "That question changed or was already answered."]
            }
            let said = try await client.call(["decide", cmd, pane, text])
            let left = try await waiting(client)
            return said == "ok" ? ["waiting": left] : ["waiting": left, "error": said.replacingOccurrences(of: "error: ", with: "")]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    private static func waiting(_ client: RemoteClient) async throws -> [[String: String]] {
        try await client.call(["waiting"]).split(separator: "\n").prefix(20).compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count >= 2 ? ["pane": f[0], "workspace": f[1], "why": f.count > 2 ? String(f[2].prefix(600)) : ""] : nil
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
