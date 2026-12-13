import Foundation
import Network

/// `jmux sim net`: a small HTTP server on this Mac that the simulator's app talks to (the simulator shares the
/// Mac's localhost). Every request is logged for a pane to show; mocked routes answer from a file, and the rest
/// go on to the real API when there's an upstream. Apps launched with `jmux sim run` get its address as JMUX_API.
final class MockServer {
    static let shared = MockServer()
    struct Mock { let method: String; let path: String; let body: String; let status: Int }

    private let q = DispatchQueue(label: "jmux.mockserver")
    private var listener: NWListener?
    private var mocks: [Mock] = []
    private var upstream: URL?
    private(set) var port: UInt16 = 0
    var logPath = NSTemporaryDirectory() + "jmux-net.log"   // set to the support folder before start
    var url: String? { q.sync { listener != nil && port != 0 ? "http://127.0.0.1:\(port)" : nil } }

    /// Starts (or restarts with new settings) and replies with the address once it's listening.
    func start(port want: UInt16, upstream up: URL?, reply: @escaping (Result<String, SimError>) -> Void) {
        q.async {
            if self.listener != nil, want == 0 || want == self.port {
                if let up { self.upstream = up }
                return reply(.success("http://127.0.0.1:\(self.port)"))
            }
            self.listener?.cancel(); self.listener = nil
            self.upstream = up
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: want) ?? .any)
            guard let l = try? NWListener(using: params) else { return reply(.failure(SimError("couldn't listen on port \(want)"))) }
            var replied = false
            l.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    self.port = l.port?.rawValue ?? want
                    if !replied { replied = true; reply(.success("http://127.0.0.1:\(self.port)")) }
                case .failed(let e):
                    l.cancel(); if self.listener === l { self.listener = nil }
                    if !replied { replied = true; reply(.failure(SimError("couldn't listen on port \(want) (\(e.localizedDescription)); is something else using it? try --port"))) }
                default: break
                }
            }
            l.newConnectionHandler = { c in self.listener === l ? self.serve(c) : c.cancel() }   // none after a stop
            self.listener = l
            FileManager.default.createFile(atPath: self.logPath, contents: nil)
            l.start(queue: self.q)
        }
    }

    func stop() {
        q.sync { listener?.newConnectionHandler = { $0.cancel() }; listener?.cancel(); listener = nil; port = 0; mocks = []; upstream = nil }
    }

    /// A route answered from a file (or inline JSON). The same method and path replaces the last one.
    func mock(_ m: Mock) { q.sync { mocks.removeAll { $0.method == m.method && $0.path == m.path }; mocks.append(m) } }
    func clearMocks() { q.sync { mocks = [] } }
    var list: [Mock] { q.sync { mocks } }
    var upstreamURL: URL? { q.sync { upstream } }

    // MARK: - HTTP/1.1, one request per connection

    private func serve(_ c: NWConnection) {
        c.start(queue: q)
        var buf = Data()
        func read() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, err in
                if let data { buf.append(data) }
                if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                    let lines = head.components(separatedBy: "\r\n")
                    var headers: [(String, String)] = []
                    for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { headers.append((String(l[..<i]), l[l.index(after: i)...].trimmingCharacters(in: .whitespaces))) } }
                    let len = Int(headers.first { $0.0.lowercased() == "content-length" }?.1 ?? "") ?? 0
                    let body = buf[end.upperBound...]
                    if body.count >= len {
                        return self.handle(c, line: lines.first ?? "", headers: headers, body: Data(body.prefix(len)))
                    }
                }
                if done || err != nil || buf.count > 32 << 20 { return c.cancel() }
                read()
            }
        }
        read()
    }

    private func handle(_ c: NWConnection, line: String, headers: [(String, String)], body: Data) {
        let parts = line.split(separator: " ")
        let method = parts.first.map(String.init) ?? "GET", target = parts.count > 1 ? String(parts[1]) : "/"
        let path = String(target.split(separator: "?", maxSplits: 1).first ?? "/")
        let t0 = Date()
        func send(_ status: Int, _ type: String, _ data: Data, _ how: String) {
            var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status).capitalized)\r\n"
            head += "Content-Type: \(type)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in c.cancel() })
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            let entry = "\(df.string(from: Date()))  \(method) \(target)  \(status)  \(how)  \(ms)ms\n"
            if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write(Data(entry.utf8)); try? h.close() }
        }
        if let m = mocks.last(where: { ($0.method == "*" || $0.method == method) && ($0.path.hasSuffix("*") ? path.hasPrefix(String($0.path.dropLast())) : $0.path == path) }) {
            let isFile = FileManager.default.fileExists(atPath: m.body)
            guard isFile || m.body.hasPrefix("{") || m.body.hasPrefix("[") else {
                return send(500, "text/plain", Data("jmux: the mock file \(m.body) is gone\n".utf8), "mock, file missing")
            }
            let data = isFile ? ((try? Data(contentsOf: URL(fileURLWithPath: m.body))) ?? Data()) : Data(m.body.utf8)
            let ext = isFile ? (m.body as NSString).pathExtension.lowercased() : "json"
            let type = ["json": "application/json", "html": "text/html", "txt": "text/plain", "png": "image/png", "jpg": "image/jpeg", "xml": "application/xml"][ext] ?? "application/octet-stream"
            return send(m.status, type, data, "mock" + (isFile ? " " + (m.body as NSString).lastPathComponent : ""))
        }
        guard let up = upstream, let url = URL(string: up.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + target) else {
            return send(404, "text/plain", Data("jmux: no mock for \(method) \(path)\n".utf8), "no mock")
        }
        var req = URLRequest(url: url); req.httpMethod = method
        for (k, v) in headers where !["host", "connection", "content-length", "accept-encoding"].contains(k.lowercased()) { req.addValue(v, forHTTPHeaderField: k) }
        if !body.isEmpty { req.httpBody = body }
        URLSession.shared.dataTask(with: req) { data, res, err in
            self.q.async {
                guard let h = res as? HTTPURLResponse else {
                    return send(502, "text/plain", Data("jmux: \(up.host ?? "the upstream") didn't answer (\(err?.localizedDescription ?? "no response"))\n".utf8), "upstream failed")
                }
                send(h.statusCode, h.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream", data ?? Data(), "→ \(up.host ?? "upstream")")
            }
        }.resume()
    }
}
