import Foundation
import Network

/// What the QR code in jmux Settings → iPhone holds: jmux://pair?k=<key>&n=<name>&h=<host>&p=<port>.
struct Pairing: Codable, Equatable {
    var key: Data
    var name: String
    var host: String
    var port: UInt16

    init?(link: String) {
        guard let c = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "jmux", c.host == "pair" else { return nil }
        func q(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        var k = (q("k") ?? "").replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while k.count % 4 != 0 { k += "=" }
        guard let key = Data(base64Encoded: k), key.count == 32 else { return nil }
        self.key = key
        name = q("n") ?? "Mac"
        host = q("h") ?? ""
        port = q("p").flatMap(UInt16.init) ?? 7377
    }
}

enum RemoteError: LocalizedError {
    case closed, timeout, refused(String)
    var errorDescription: String? {
        switch self {
        case .closed: return "The connection closed."
        case .timeout: return "Your Mac didn't answer."
        case .refused(let s): return s
        }
    }
}

/// TLS with the pairing key as a pre-shared key: without the key the handshake can't finish.
enum RemoteTLS {
    static let serviceType = "_jmux._tcp"

    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let psk = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("jmux".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.connectionTimeout = 6
        let p = NWParameters(tls: tls, tcp: tcp)
        p.includePeerToPeer = true
        return p
    }
}

/// One connection to jmux on a Mac. Requests are JSON lines; replies come back with the same id.
final class RemoteClient {
    enum Route { case bonjour, direct }

    let pairing: Pairing
    var onClose: ((String) -> Void)?
    private var conn: NWConnection?
    private var nextID = 1
    private var pending: [Int: (Result<String, Error>) -> Void] = [:]
    private var buffer = Data()
    private let queue = DispatchQueue(label: "jmux.remote.client")

    init(pairing: Pairing) { self.pairing = pairing }

    /// Connect by Bonjour name (follows the Mac when its address changes), or straight to host:port
    /// (another network, Tailscale). Throws if it isn't ready within a few seconds.
    func connect(_ route: Route) async throws {
        let endpoint: NWEndpoint = route == .bonjour
            ? .service(name: pairing.name, type: RemoteTLS.serviceType, domain: "local.", interface: nil)
            : .hostPort(host: NWEndpoint.Host(pairing.host), port: NWEndpoint.Port(rawValue: pairing.port) ?? 7377)
        let c = NWConnection(to: endpoint, using: RemoteTLS.parameters(key: pairing.key))
        conn = c
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { r in
                guard !resumed else { return }
                resumed = true
                k.resume(with: r)
            }
            c.stateUpdateHandler = { [weak self] s in
                switch s {
                case .ready: finish(.success(()))
                case .waiting(let e), .failed(let e):
                    finish(.failure(Self.explain(e)))
                    if case .failed = s { self?.closed(Self.explain(e).localizedDescription) }
                case .cancelled: finish(.failure(RemoteError.closed)); self?.closed("closed")
                default: break
                }
            }
            c.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 6) { finish(.failure(RemoteError.timeout)) }
        }
        receive()
    }

    func close() { conn?.cancel(); conn = nil }

    /// A jmux command, like ["list-json"] or ["decide", "allow", paneID].
    func call(_ args: [String], timeout: Double = 10) async throws -> String {
        try await withCheckedThrowingContinuation { k in
            queue.async { [self] in
                guard let c = conn else { return k.resume(throwing: RemoteError.closed) }
                let id = nextID; nextID += 1
                pending[id] = { k.resume(with: $0) }
                let line = (try? JSONSerialization.data(withJSONObject: ["id": id, "args": args])) ?? Data()
                c.send(content: line + Data([10]), completion: .contentProcessed { [weak self] e in
                    if let e { self?.queue.async { self?.pending.removeValue(forKey: id)?(.failure(e)) } }
                })
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.pending.removeValue(forKey: id)?(.failure(RemoteError.timeout))
                }
            }
        }
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            while let nl = self.buffer.firstIndex(of: 10) {
                let line = self.buffer[self.buffer.startIndex..<nl]
                self.buffer = Data(self.buffer[self.buffer.index(after: nl)...])
                if let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                   let id = o["id"] as? Int, let reply = o["reply"] as? String {
                    self.pending.removeValue(forKey: id)?(.success(reply))
                }
            }
            if done || err != nil { self.closed(err?.localizedDescription ?? "closed"); return }
            self.receive()
        }
    }

    private func closed(_ why: String) {
        let p = pending; pending = [:]
        p.values.forEach { $0(.failure(RemoteError.closed)) }
        onClose?(why)
    }

    static func explain(_ e: NWError) -> Error {
        if case .tls = e { return RemoteError.refused("This phone's code doesn't match that Mac. Scan the code in jmux Settings again.") }
        if case .posix(let c) = e, c == .ECONNREFUSED { return RemoteError.refused("jmux isn't listening. Turn on the iPhone setting in jmux.") }
        return RemoteError.refused(e.localizedDescription)
    }
}
