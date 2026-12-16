import CryptoKit
import Foundation

/// What an iPhone alert says. The Mac seals it with a key made from the pairing code, so the relay and
/// Apple carry it without being able to read it; the phone opens it just before showing it.
struct AgentAlert: Codable, Equatable {
    var title: String
    var body: String
    var pane: String
    var workspace: String
    /// Which question this is. An answer from the lock screen names it, so a late tap never answers a newer one.
    var ask: String

    private static func sealKey(_ pairing: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: pairing), info: Data("jmux alert v1".utf8), outputByteCount: 32)
    }

    func sealed(with pairing: Data) throws -> String {
        try ChaChaPoly.seal(JSONEncoder().encode(self), using: Self.sealKey(pairing)).combined.base64EncodedString()
    }

    /// Nil when the key isn't the one it was sealed with, or anything in it was changed.
    init?(sealed: String, with pairing: Data) {
        guard let d = Data(base64Encoded: sealed), let box = try? ChaChaPoly.SealedBox(combined: d),
              let plain = try? ChaChaPoly.open(box, using: Self.sealKey(pairing)),
              let a = try? JSONDecoder().decode(AgentAlert.self, from: plain) else { return nil }
        self = a
    }

    init(title: String, body: String, pane: String, workspace: String, ask: String) {
        self.title = title; self.body = body; self.pane = pane; self.workspace = workspace; self.ask = ask
    }
}
