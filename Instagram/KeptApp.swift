import SwiftUI

@main
struct KeptApp: App {
    @Environment(\.scenePhase) private var phase

    init() {
        AppSettings.registerDefaults()
        Notifier.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { await Notifier.shared.askPermission() }
        }
        .onChange(of: phase) { _, now in
            if now == .background { Notifier.shared.scheduleRefresh() }
        }
    }
}
