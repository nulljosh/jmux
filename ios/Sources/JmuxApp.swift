import SwiftUI

@main
struct JmuxApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        let model = app.model
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onOpenURL { model.pair($0.absoluteString) }
                .onChange(of: phase) { p in
                    // Only talk to the Mac while the app is on screen.
                    if p == .active { model.start() } else if p == .background { model.stop() }
                }
                .onAppear { model.start() }
        }
    }
}

@MainActor
struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.pairing == nil {
            PairView()
        } else {
            NavigationStack(path: $model.path) { HomeView() }
        }
    }
}
