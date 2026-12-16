import SwiftUI
import VisionKit

// MARK: pairing

@MainActor
struct PairView: View {
    @EnvironmentObject var model: AppModel
    @State private var scanning = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            AppGlyph().frame(width: 88, height: 88)
            // fixedSize: when Paste Link's error appears, the spacers give way, never the title.
            Text("Your agents,\nin your pocket.")
                .font(.system(size: 34, weight: .bold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
            Text("See which agent needs you, answer it, and read any pane, from anywhere on your network.")
                .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12).padding(.horizontal, 32)
            Spacer(minLength: 16)
            VStack(alignment: .leading, spacing: 16) {
                Step(n: 1, text: "On your Mac, open Settings in jmux.")
                Step(n: 2, text: "Turn on **Allow the iPhone app**.")
                Step(n: 3, text: "Scan the code it shows.")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 24)
            Spacer(minLength: 32)
            VStack(spacing: 12) {
                Button { scanning = true } label: {
                    Label("Scan Code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).clipShape(Capsule())
                Button {
                    if let s = UIPasteboard.general.string, model.pair(s) { error = nil } else { error = "The clipboard doesn't hold a jmux pairing link." }
                } label: {
                    Text("Paste Link").frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered).controlSize(.large).clipShape(Capsule())
                if let error { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            }
            .padding(.horizontal, 24).padding(.bottom, 16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .sheet(isPresented: $scanning) {
            ScannerSheet { code in
                scanning = false
                if !model.pair(code) { error = "That code isn't from jmux." }
            }
        }
    }
}

private struct Step: View {
    let n: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Color.accentColor, in: Circle())
            Text(text).font(.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The jmux icon, as on the Mac.
struct AppGlyph: View {
    var body: some View {
        Image("Mark").resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }
}

@MainActor
struct ScannerSheet: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRScanner(found: found).ignoresSafeArea()
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "camera").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("The camera isn't available").font(.headline)
                        Text("Copy the link from jmux Settings instead, then tap Paste Link.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(32)
                }
            }
            .navigationTitle("Scan Code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        v.delegate = context.coordinator
        try? v.startScanning()
        return v
    }
    func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let b) in items {
                guard !done, let v = b.payloadStringValue, v.hasPrefix("jmux://") else { continue }
                done = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(v)
            }
        }
    }
}

// MARK: home

@MainActor
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var alerts = Alerts.shared
    @State private var replyTo: WaitingInfo?
    @State private var replyText = ""

    var body: some View {
        List {
            if !model.waiting.isEmpty {
                Section {
                    ForEach(model.waiting) { w in
                        WaitingCard(item: w, reply: { replyText = ""; replyTo = w })
                    }
                } header: {
                    Label("Waiting on you", systemImage: "hand.raised.fill").foregroundStyle(.orange)
                        .font(.subheadline.weight(.semibold)).textCase(nil)
                }
            }
            if model.link == .connected, !alerts.on, !alerts.offered { Section { AlertsOffer() } }
            Section {
                ForEach(model.workspaces) { ws in
                    NavigationLink(value: ws.id) { WorkspaceRow(ws: ws) }
                }
            } header: {
                if !model.workspaces.isEmpty { Text("Workspaces") }
            } footer: {
                if model.workspaces.isEmpty, model.link == .connected { Text("No workspaces open in jmux.") }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if model.workspaces.isEmpty, model.waiting.isEmpty {
                switch model.link {
                case .failed: ContentUnavailableLabel(title: "Not connected", symbol: "wifi.exclamationmark")
                case .connecting: ProgressView()
                default: EmptyView()
                }
            }
        }
        .navigationTitle("Agents")
        .navigationDestination(for: String.self) { id in WorkspaceScreen(workspaceID: id) }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBanner() }
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Section(model.macName.isEmpty ? (model.pairing?.name ?? "Mac") : model.macName) {
                        Toggle(isOn: Binding(get: { alerts.on }, set: { v in Task { if v { await alerts.turnOn() } else { await alerts.turnOff() } } })) {
                            Label("Alerts", systemImage: "bell")
                        }
                        Button { model.reconnect() } label: { Label("Reconnect", systemImage: "arrow.clockwise") }
                        Button(role: .destructive) { model.unpair() } label: { Label("Unpair", systemImage: "xmark.circle") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Reply to \(replyTo?.workspace ?? "")", isPresented: Binding(get: { replyTo != nil }, set: { if !$0 { replyTo = nil } })) {
            TextField("Message", text: $replyText)
            Button("Send") { if let r = replyTo { Task { await model.reply(r.id, replyText) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Typed at the agent's prompt, then Return.") }
        .alert("Alerts", isPresented: Binding(get: { alerts.problem != nil }, set: { if !$0 { alerts.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(alerts.problem ?? "") }
    }
}

/// Connection state, under the title, only when it's not plainly connected.
@MainActor
struct LinkBanner: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        switch model.link {
        case .connected, .unpaired: EmptyView()
        case .connecting:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Connecting to \(model.pairing?.name ?? "your Mac")…") }
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(.bar)
        case .failed(let why):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(why).frame(maxWidth: .infinity, alignment: .leading)
                Button("Retry") { model.reconnect() }.font(.footnote.weight(.semibold))
            }
            .font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
        }
    }
}

@MainActor
struct WaitingCard: View {
    @EnvironmentObject var model: AppModel
    let item: WaitingInfo
    let reply: () -> Void
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Color.orange).frame(width: 8, height: 8)
                Text(item.workspace).font(.headline)
            }
            if !item.why.isEmpty {
                Text(item.why).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing: 8) {
                Button { act { await model.allow(item.id) } } label: { Text("Allow").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.orange)
                Button { act { await model.deny(item.id) } } label: { Text("Deny").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                Button(action: reply) { Text("Reply").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
            .controlSize(.regular).disabled(busy)
        }
        .padding(.vertical, 6)
    }

    private func act(_ f: @escaping () async -> Void) {
        busy = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { await f(); busy = false }
    }
}

struct WorkspaceRow: View {
    let ws: WorkspaceInfo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(ws.index)")
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(ws.agent == "blocked" || ws.unread > 0 ? .white : .secondary)
                .frame(width: 26, height: 26)
                .background(ws.agent == "blocked" ? Color.orange : ws.unread > 0 ? Color.accentColor : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ws.name).font(.body.weight(.semibold)).lineLimit(1)
                    if ws.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                }
                if let b = ws.branch {
                    Label { Text(b + (ws.dirty ? "*" : "")).lineLimit(1) } icon: { Image(systemName: "arrow.triangle.branch") }
                        .font(.subheadline).foregroundStyle(.secondary).labelStyle(TightLabel())
                }
                if let line = statusLine {
                    HStack(spacing: 6) {
                        Circle().fill(Color.agent(ws.agent)).frame(width: 7, height: 7)
                        Text(line).lineLimit(2)
                    }
                    .font(.subheadline).foregroundStyle(ws.agent == "blocked" ? Color.orange : .secondary)
                }
            }
            Spacer(minLength: 0)
            if ws.terminals.count > 1 {
                Text("\(ws.terminals.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color(.tertiarySystemFill), in: Capsule())
            }
        }
        .padding(.vertical, 4)
    }

    private var statusLine: String? {
        let lead = ws.panes.first { $0.agent == ws.agent && ws.agent != nil }
        if ws.agent == "blocked" { return "Needs you" }
        if let label = agentLabel(ws.agent) { return label + (lead?.status.map { " · \($0)" } ?? "") }
        return ws.note
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.caption); configuration.title }
    }
}

// MARK: workspace and pane

@MainActor
struct WorkspaceScreen: View {
    @EnvironmentObject var model: AppModel
    let workspaceID: String
    @State private var paneID: String?

    var ws: WorkspaceInfo? { model.workspaces.first { $0.id == workspaceID } }

    var body: some View {
        Group {
            if let ws, let pane = ws.terminals.first(where: { $0.id == paneID }) ?? ws.mainPane {
                PaneScreen(ws: ws, pane: pane)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if ws.terminals.count > 1 {
                            Picker("Pane", selection: Binding(get: { pane.id }, set: { paneID = $0 })) {
                                ForEach(ws.terminals) { Text($0.label).tag($0.id) }
                            }
                            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
                        }
                    }
            } else {
                ContentUnavailableLabel(title: "Workspace closed", symbol: "rectangle.dashed")
            }
        }
        .navigationTitle(ws?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ContentUnavailableLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.headline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
struct PaneScreen: View {
    @EnvironmentObject var model: AppModel
    let ws: WorkspaceInfo
    let pane: PaneInfo
    @State private var text = ""
    @State private var draft = ""
    @State private var toast: String?
    @FocusState private var typing: Bool

    private static let keys: [(String, String)] = [("return", "\\r"), ("esc", "\\e"), ("⌃C", "\\003"), ("1", "1"), ("2", "2"), ("3", "3"),
                                                     ("↑", "\\e[A"), ("↓", "\\e[B"), ("tab", "\\t")]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? " " : text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color(white: 0.88))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                Color.clear.frame(height: 1).id("end")
            }
            .background(Color(red: 0.07, green: 0.075, blue: 0.10))
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: text) { _ in proxy.scrollTo("end", anchor: .bottom) }
            .task(id: pane.id) {
                while !Task.isCancelled {
                    let t = await model.read(pane.id)
                    // The screen's empty rows sit under the output; drop them so the view ends on the last line written.
                    let t2 = t.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
                    if !t.hasPrefix("error:"), t2 != text { text = t2 }
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if pane.agent == "blocked" {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Needs you").font(.subheadline.weight(.semibold))
                        if let why = model.waiting.first(where: { $0.id == pane.id })?.why, !why.isEmpty {
                            Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Deny") { Task { await model.deny(pane.id) } }.buttonStyle(.bordered)
                    Button("Allow") { Task { await model.allow(pane.id) } }.buttonStyle(.borderedProminent).tint(.orange)
                }
                .controlSize(.small).padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(ws.name).font(.headline).lineLimit(1)
                    if let l = agentLabel(pane.agent) {
                        HStack(spacing: 4) { Circle().fill(Color.agent(pane.agent)).frame(width: 6, height: 6); Text(l) }
                            .font(.caption).foregroundStyle(pane.agent == "blocked" ? Color.orange : .secondary)
                    } else {
                        Text(pane.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.keys, id: \.0) { k in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { await model.type(k.1, into: pane.id) }
                        } label: {
                            Text(k.0).font(.system(size: 13, weight: .medium, design: .rounded))
                                .frame(minWidth: 36, minHeight: 30).padding(.horizontal, 6)
                        }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                    }
                }
                .padding(.horizontal, 16)
            }
            HStack(spacing: 8) {
                TextField(pane.agent != nil ? "Message the agent" : "Type a command", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).symbolRenderingMode(.hierarchical)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func send() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        Task {
            if pane.agent != nil {
                // An agent gets a message: typed now if it's idle, handed over when it finishes if it's busy.
                let r = await model.message(t, to: pane.id)
                show(r == "queued" ? "Queued for when it finishes" : "Sent")
            } else {
                await model.type(t + "\\r", into: pane.id)
            }
        }
    }

    private func show(_ s: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { toast = s }
        Task { try? await Task.sleep(nanoseconds: 1_800_000_000); withAnimation { toast = nil } }
    }
}
