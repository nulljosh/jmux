import Foundation

/// Alerts on a paired iPhone when an agent needs you. A phone turns them on by handing over its Apple push token
/// through the paired link. The text is sealed here (Alert.swift) and goes through a small relay that holds the
/// Apple key, which is the only thing about this that isn't between your Mac and your phone.
final class PhoneAlerts {
    struct Phone: Codable, Equatable { var token: String; var env: String }

    private let file: URL
    private(set) var phones: [Phone]
    static let defaultRelay = "https://jmux.jaybulb.com/push"
    /// Seconds an agent waits before the phone hears about it: answering at the Mac first means no buzz.
    static var delay: Double { ConfigFile.value("phone-alert-after").flatMap(Double.init) ?? 8 }

    init(file: URL) {
        self.file = file
        phones = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Phone].self, from: $0) } ?? []
    }

    func add(token: String, env: String) -> String {
        guard (64...200).contains(token.count), token.allSatisfy(\.isHexDigit), env == "production" || env == "development" else { return "error: bad token" }
        phones.removeAll { $0.token == token }
        phones.append(Phone(token: token, env: env))
        if phones.count > 8 { phones.removeFirst(phones.count - 8) }
        save()
        return "ok"
    }

    func remove(token: String) { phones.removeAll { $0.token == token }; save() }
    func removeAll() { phones = []; save() }

    private func save() {
        guard !phones.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        let d = (try? JSONEncoder().encode(phones)) ?? Data()
        FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600])
    }

    func send(_ a: AgentAlert) {
        guard RemoteServer.enabled, !phones.isEmpty,
              let url = URL(string: ConfigFile.value("phone-alert-relay") ?? Self.defaultRelay),
              let sealed = try? a.sealed(with: RemoteServer.key) else { return }
        for p in phones {
            var r = URLRequest(url: url, timeoutInterval: 15)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["token": p.token, "env": p.env, "data": sealed, "id": a.pane])
            URLSession.shared.dataTask(with: r) { [weak self] _, resp, err in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                // 410: Apple says this phone turned alerts off or removed the app.
                if code == 410 { DispatchQueue.main.async { self?.remove(token: p.token) } }
                else if code != 200 { NSLog("jmux phone alert: \(err?.localizedDescription ?? "relay said \(code)")") }
            }.resume()
        }
    }
}

extension AppState {
    /// An agent just asked something. Tell the phone if it's still asking in a few seconds and you're not looking at it.
    func alertPhone(_ p: Pane) {
        guard let ask = p.ask, RemoteServer.enabled, !phoneAlerts.phones.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + PhoneAlerts.delay) { [weak self, weak p] in
            guard let self, let p, p.agent == .blocked, p.ask == ask, !self.isLooking(at: p), let ws = p.workspace else { return }
            let why = self.lastEvent(p)
            self.phoneAlerts.send(AgentAlert(title: ws.displayName, body: why.isEmpty ? "Needs you" : String(why.prefix(400)),
                                             pane: p.id.uuidString, workspace: ws.id.uuidString, ask: ask))
        }
    }
}
