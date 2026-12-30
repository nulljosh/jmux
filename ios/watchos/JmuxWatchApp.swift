import SwiftUI
import WatchConnectivity

@main
struct JmuxWatchApp: App {
    var body: some Scene {
        WindowGroup { WaitingView() }
    }
}

/// One agent waiting on you.
struct Ask: Identifiable, Hashable {
    let pane, workspace, why: String
    var id: String { pane }
}

/// Asks the iPhone, which asks your Mac.
@MainActor
final class Phone: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var waiting: [Ask] = []
    @Published private(set) var problem: String?
    @Published private(set) var busy = false

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func refresh() { send(["cmd": "waiting"]) }

    func answer(_ ask: Ask, _ how: String, text: String = "") {
        send(["cmd": how, "pane": ask.pane, "why": ask.why, "text": text])
    }

    private func send(_ message: [String: Any]) {
        guard WCSession.default.activationState == .activated else { return }
        busy = true
        WCSession.default.sendMessage(message, replyHandler: { reply in
            let rows = (reply["waiting"] as? [[String: String]])?.map {
                Ask(pane: $0["pane"] ?? "", workspace: $0["workspace"] ?? "", why: $0["why"] ?? "")
            }
            let problem = reply["error"] as? String
            Task { @MainActor in
                self.busy = false
                self.problem = problem
                if let rows { self.waiting = rows }
            }
        }, errorHandler: { _ in
            Task { @MainActor in
                self.busy = false
                self.problem = "Keep your iPhone close and try again."
            }
        })
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refresh() }
    }
}

struct WaitingView: View {
    @StateObject private var phone = Phone()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                if let problem = phone.problem {
                    Text(problem).font(.footnote).foregroundStyle(.orange).listRowBackground(Color.clear)
                }
                ForEach(phone.waiting) { ask in
                    NavigationLink(value: ask) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ask.workspace).font(.headline).foregroundStyle(.orange).lineLimit(1)
                            Text(ask.why).font(.caption2).lineLimit(3)
                        }
                    }
                }
                if phone.waiting.isEmpty && phone.problem == nil {
                    Text(phone.busy ? "Asking your Mac" : "Nothing is waiting on you.").foregroundStyle(.secondary)
                }
                Button { phone.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(phone.busy)
            }
            .navigationTitle("jmux")
            .navigationDestination(for: Ask.self) { AskView(ask: $0, phone: phone) }
        }
        .onChange(of: phase) { if phase == .active { phone.refresh() } }
    }
}

private struct AskView: View {
    let ask: Ask
    @ObservedObject var phone: Phone
    @Environment(\.dismiss) private var dismiss
    @State private var reply = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(ask.why).frame(maxWidth: .infinity, alignment: .leading)
                Button("Allow") { answer("allow") }.tint(.green)
                Button("Deny", role: .destructive) { answer("deny") }
                TextField("Reply", text: $reply).onSubmit { if !reply.isEmpty { answer("reply") } }
            }
        }
        .navigationTitle(ask.workspace)
    }

    private func answer(_ how: String) {
        phone.answer(ask, how, text: reply)
        dismiss()
    }
}
