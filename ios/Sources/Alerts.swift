import SwiftUI
import UserNotifications

/// Alerts when an agent needs you: off until you turn them on. The Mac sends them sealed (Shared/Alert.swift),
/// and Allow, Deny and Reply on the lock screen go straight to the Mac over the paired link.
@MainActor
final class Alerts: NSObject, ObservableObject {
    static let shared = Alerts()
    weak var model: AppModel?

    @Published private(set) var on = UserDefaults.standard.bool(forKey: "alerts")
    /// The offer on the home screen, until it's taken or put away.
    @Published var offered = UserDefaults.standard.bool(forKey: "alerts.offered") {
        didSet { UserDefaults.standard.set(offered, forKey: "alerts.offered") }
    }
    @Published var problem: String?
    private var token: String? = UserDefaults.standard.string(forKey: "alerts.token")
    /// What the Mac was last told on this connection, so it's told once.
    private var told: String?

    #if DEBUG
    static let env = "development"
    #else
    static let env = "production"
    #endif

    func setUp(_ m: AppModel) {
        model = m
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let auth: UNNotificationActionOptions = [.authenticationRequired]
        c.setNotificationCategories([UNNotificationCategory(identifier: "ASK", actions: [
            UNNotificationAction(identifier: "allow", title: "Allow", options: auth),
            UNNotificationAction(identifier: "deny", title: "Deny", options: auth),
            UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: auth, textInputButtonTitle: "Send", textInputPlaceholder: "Tell it what to do"),
        ], intentIdentifiers: [])])
        if on { UIApplication.shared.registerForRemoteNotifications() }
    }

    func turnOn() async {
        offered = true
        problem = nil
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else { problem = "Notifications are off for jmux. Turn them on in the Settings app, then try again."; return }
        guard let key = model?.pairing?.key, AlertKey.save(key) else { problem = "This build of jmux can't open alerts."; return }
        set(true)
        UIApplication.shared.registerForRemoteNotifications()
        await sync()
    }

    func turnOff() async { await turnOff(over: model?.link == .connected ? model?.linkClient : nil) }

    /// `over` is the link to the Mac, if there is one. Without it the Mac finds out from Apple's next refusal.
    func turnOff(over c: RemoteClient?) async {
        set(false)
        AlertKey.save(nil)
        told = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        if let token { _ = try? await c?.call(["alerts-off", token]) }
    }

    private func set(_ v: Bool) { on = v; UserDefaults.standard.set(v, forKey: "alerts") }

    func gotToken(_ d: Data) {
        token = d.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: "alerts.token")
        Task { await sync() }
    }

    /// A new connection (maybe a new Mac, or one that forgot this phone): say it again.
    func linked() {
        told = nil
        if on, let key = model?.pairing?.key { AlertKey.save(key) }
        Task { await sync() }
    }

    private func sync() async {
        guard on, let token, told != token, let r = await model?.ask(["alerts-on", token, Self.env]) else { return }
        if r == "ok" { told = token; return }
        if r.hasPrefix("error: not allowed") { problem = "Update jmux on your Mac to get alerts from it." }
    }

    /// Answer one question from a notification, without the app on screen.
    func answer(_ a: AgentAlert, _ how: String, text: String = "") async {
        var said = "error: not paired"
        if let p = model?.pairing ?? PairingStore.load() {
            let c = RemoteClient(pairing: p)
            do {
                do { try await c.connect(.bonjour) } catch { try await c.connect(.direct) }
                said = try await c.call(["decide", how, a.pane, text, a.ask])
            } catch { said = "unreachable" }
            c.close()
        }
        guard said != "ok" else { return }
        let n = UNMutableNotificationContent()
        n.title = a.title
        switch said {
        case "error: already answered", "error: not waiting": n.body = "That question was already answered."
        case "error: no pane": n.body = "That pane is closed."
        case "unreachable": n.body = "Your answer didn't reach \(model?.pairing?.name ?? "your Mac"). Join its network, then open jmux."
        default: n.body = "Your answer didn't go through. Open jmux to try again."
        }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.pane, content: n, trigger: nil))
    }
}

extension Alerts: UNUserNotificationCenterDelegate {
    /// On screen, the Waiting on you card already says it.
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        n.request.trigger is UNPushNotificationTrigger ? [] : [.banner]
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard let e = r.notification.request.content.userInfo["e"] as? String, let key = AlertKey.load(), let a = AgentAlert(sealed: e, with: key) else { return }
        switch r.actionIdentifier {
        case "allow", "deny": await answer(a, r.actionIdentifier)
        case "reply": await answer(a, "reply", text: (r as? UNTextInputNotificationResponse)?.userText ?? "")
        case UNNotificationDefaultActionIdentifier: await MainActor.run { model?.path = [a.workspace] }
        default: break
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Alerts.shared.setUp(model)
        WatchRelay.shared.start()
        return true
    }
    func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken d: Data) { Alerts.shared.gotToken(d) }
    func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError e: Error) {
        if Alerts.shared.on { Alerts.shared.problem = "Apple didn't set up alerts: \(e.localizedDescription)" }
    }
}

/// The offer, once, under the link banner's place in the list.
@MainActor
struct AlertsOffer: View {
    @ObservedObject private var alerts = Alerts.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Get a buzz when an agent needs you", systemImage: "bell.badge").font(.headline)
            Text("Allow or deny from the lock screen. Only your Mac and this iPhone can read the alerts.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { Task { await alerts.turnOn() } } label: { Text("Turn On").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                Button { alerts.offered = true } label: { Text("Not Now").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 6)
    }
}
