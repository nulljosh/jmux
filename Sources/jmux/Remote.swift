import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Network
import SwiftUI

/// jmux on your iPhone. With `remote = true`, jmux listens on the local network for the jmux iPhone app.
/// The link is TLS with a pre-shared key: the 32 random bytes in the pairing QR code. Without the key a
/// phone can't even finish the handshake. Only the commands a phone needs get through.
final class RemoteServer {
    static let serviceType = "_jmux._tcp"
    static let defaultPort: UInt16 = 7377
    /// What a paired phone may do: look, read, answer and type. Nothing that changes jmux itself.
    static let allowed: Set<String> = ["ping", "list-json", "read", "waiting", "decide", "msg", "send", "select", "inbox", "hello",
                                       "alerts-on", "alerts-off"]

    static let shared = RemoteServer()
    var handler: (([String], @escaping (String) -> Void) -> Void)?
    /// Called when the key changes: the old phones' alerts stop too.
    var onReset: (() -> Void)?
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "jmux.remote")
    private(set) var port: UInt16 = 0

    static var enabled: Bool { ConfigFile.value("remote") == "true" }

    // MARK: pairing key

    var supportDir: URL?
    static var keyURL: URL {
        (shared.supportDir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("jmux"))
            .appendingPathComponent("remote.key")
    }

    /// The pairing key, made on first use and kept readable by you alone.
    static var key: Data {
        if let s = try? String(contentsOf: keyURL).trimmingCharacters(in: .whitespacesAndNewlines),
           let d = Data(base64Encoded: s), d.count == 32 { return d }
        return newKey()
    }

    static func randomKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    @discardableResult
    static func newKey() -> Data {
        let d = randomKey()
        try? FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: keyURL.path, contents: Data(d.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600])
        return d
    }

    static var serviceName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }

    /// jmux://pair?k=<key>&n=<bonjour name>&h=<host>&p=<port>: what the QR code holds.
    var pairingLink: String {
        Self.link(key: Self.key, name: Self.serviceName, host: ProcessInfo.processInfo.hostName, port: port == 0 ? Self.configuredPort : port)
    }

    static func link(key: Data, name: String, host: String, port: UInt16) -> String {
        var c = URLComponents()
        c.scheme = "jmux"; c.host = "pair"
        let k = key.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        c.queryItems = [.init(name: "k", value: k), .init(name: "n", value: name), .init(name: "h", value: host), .init(name: "p", value: String(port))]
        return c.string ?? ""
    }

    static var configuredPort: UInt16 { ConfigFile.value("remote-port").flatMap(UInt16.init) ?? defaultPort }

    // MARK: TLS with a pre-shared key (Network.framework, as in Apple's peer-to-peer sample)

    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let psk = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("jmux".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        let p = NWParameters(tls: tls, tcp: tcp)
        p.includePeerToPeer = true
        p.allowLocalEndpointReuse = true
        return p
    }

    // MARK: listening

    /// Start or stop to match the config. Safe to call on every reload.
    func apply() {
        if Self.enabled { if listener == nil { start() } } else { stop() }
    }

    private func start(attempt: Int = 0) {
        let params = Self.parameters(key: Self.key)
        let l: NWListener
        if let p = NWEndpoint.Port(rawValue: Self.configuredPort), let tried = try? NWListener(using: params, on: p) { l = tried }
        else if let any = try? NWListener(using: params) { l = any }
        else { NSLog("jmux remote: can't listen"); return }
        if !AppState.qa { l.service = NWListener.Service(name: Self.serviceName, type: Self.serviceType) }
        l.stateUpdateHandler = { [weak self] s in
            if case .ready = s {
                Self.sealSockets(port: l.port?.rawValue ?? 0)
                DispatchQueue.main.async { self?.port = l.port?.rawValue ?? 0 }
            }
            if case .failed(let e) = s {
                NSLog("jmux remote: \(e)")
                DispatchQueue.main.async {
                    guard let self, self.listener === l else { return }
                    self.stop()
                    // Right after a restart the port can still be held by closing connections; try again shortly.
                    if case .posix(.EADDRINUSE) = e, attempt < 20 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.listener == nil, Self.enabled { self.start(attempt: attempt + 1) } }
                    }
                }
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        listener = l
    }

    func stop() {
        listener?.cancel(); listener = nil; port = 0
        connections.values.forEach { $0.cancel() }; connections = [:]
    }

    /// Network.framework's sockets aren't close-on-exec, so every shell jmux starts would inherit the listener and the
    /// phones' connections, and keep the port open after jmux lets go of it. Find ours by local port and mark them.
    static func sealSockets(port: UInt16) {
        guard port != 0 else { return }
        for fd in 3..<min(getdtablesize(), 4096) {
            var ss = sockaddr_storage()
            var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let ok = withUnsafeMutablePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
            guard ok == 0 else { continue }
            var p: UInt16 = 0
            if ss.ss_family == sa_family_t(AF_INET) {
                p = withUnsafePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) } }
            } else if ss.ss_family == sa_family_t(AF_INET6) {
                p = withUnsafePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) } }
            }
            if p == port { _ = fcntl(fd, F_SETFD, fcntl(fd, F_GETFD) | FD_CLOEXEC) }
        }
    }

    /// Drop everyone and make a new key: phones paired before must scan again.
    func resetPairing() {
        Self.newKey()
        onReset?()
        guard let old = listener else { return }
        // The port is only free once the old listener has finished cancelling; listen again then.
        old.stateUpdateHandler = { [weak self] s in
            if case .cancelled = s { DispatchQueue.main.async { if self?.listener == nil, Self.enabled { self?.start() } } }
        }
        stop()
    }

    private func accept(_ c: NWConnection) {
        connections[ObjectIdentifier(c)] = c
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let c else { return }
            switch s {
            case .ready: Self.sealSockets(port: self?.port ?? 0)
            case .failed, .cancelled: self?.connections[ObjectIdentifier(c)] = nil
            default: break
            }
        }
        c.start(queue: queue)
        Self.lines(on: c) { [weak self] args, send in self?.handle(args, send) }
    }

    /// One JSON object per line each way: {"id": 1, "args": ["list-json"]} → {"id": 1, "reply": "…"}.
    static func lines(on c: NWConnection, buffer: Data = Data(), answer: @escaping ([String], @escaping (String) -> Void) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, err in
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 1_000_000 { c.cancel(); return }
            while let nl = buf.firstIndex(of: 10) {
                let line = buf[buf.startIndex..<nl]
                buf = Data(buf[buf.index(after: nl)...])
                guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let args = o["args"] as? [String], !args.isEmpty else { continue }
                let id = o["id"] ?? 0
                answer(args) { reply in
                    let out = (try? JSONSerialization.data(withJSONObject: ["id": id, "reply": reply], options: [.sortedKeys])) ?? Data()
                    c.send(content: out + Data([10]), completion: .contentProcessed { _ in })
                }
            }
            if done || err != nil { c.cancel(); return }
            lines(on: c, buffer: buf, answer: answer)
        }
    }

    private func handle(_ args: [String], _ send: @escaping (String) -> Void) {
        let cmd = args[0]
        guard Self.allowed.contains(cmd) else { return send("error: not allowed from a phone: \(cmd)") }
        if cmd == "hello" { return send("jmux \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")\t\(Self.serviceName)") }
        DispatchQueue.main.async { [weak self] in
            guard let h = self?.handler else { return send("error: not ready") }
            h(args, send)
        }
    }

    // MARK: QR

    static func qrImage(_ text: String, size: CGFloat = 220) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let ci = f.outputImage else { return nil }
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: size / ci.extent.width, y: size / ci.extent.height))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

/// Settings → iPhone: turn it on, scan the code with the jmux iPhone app.
struct RemoteSection: View {
    @State private var on = RemoteServer.enabled
    @State private var link = ""
    @State private var copied = false

    var body: some View {
        Section {
            Toggle(isOn: $on) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow the iPhone app")
                    Text(on ? "Listening on the local network" : "Off").font(.caption).foregroundStyle(.secondary)
                }
            }
            .onChange(of: on) { v in
                ConfigFile.set("remote", v ? "true" : nil)
                RemoteServer.shared.apply()
                refresh()
            }
            if on {
                HStack(alignment: .top, spacing: 16) {
                    if let img = RemoteServer.qrImage(link) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 132, height: 132)
                            .padding(8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with the jmux iPhone app, or send yourself the link.").font(.callout)
                        Button(copied ? "Copied" : "Copy Link") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string)
                            copied = true
                        }
                        Button("New Code") { RemoteServer.shared.resetPairing(); refresh() }
                            .help("Unpairs every phone; scan again on the ones you keep.")
                    }
                }
                .padding(.vertical, 4)
            }
        } header: { Text("iPhone") } footer: {
            Text("The phone sees your agents and can answer them, read panes and type. The code is the key: anyone with it can do the same, so keep it to yourself.").font(.caption)
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        copied = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { link = RemoteServer.shared.pairingLink }
    }
}
