import SwiftUI

@main
struct KeptApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var lock = AppLock.shared
    @AppStorage(AppSettings.Key.appearance) private var appearance = "auto"

    init() {
        AppSettings.registerDefaults()
        Notifier.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .overlay {
                    // Shown while locked, and whenever Kept isn't on screen (app switcher).
                    if lock.isEnabled && (lock.isLocked || phase != .active) {
                        LockScreen().transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: lock.isLocked)
                .onAppear { Appearance.apply() }
                // Changed in Settings: Kept's screens switch at once, Instagram's pages reload in the new colours.
                .onChange(of: appearance) { _, _ in Appearance.apply(reloadPages: true) }
                .task {
                    await Notifier.shared.askPermission()
                    lock.unlock()
                    await UpdateChecker.shared.checkIfDue()
                    await ScriptUpdater.shared.checkIfDue()
                }
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .background:
                Notifier.shared.scheduleRefresh()
                lock.lockIfEnabled()
                ScriptUpdater.shared.applyPending()   // a downloaded filter update starts now
            case .active:
                Appearance.apply()
                lock.unlock()
                Task {
                    await UpdateChecker.shared.checkIfDue()
                    await ScriptUpdater.shared.checkIfDue()
                }
            default: break
            }
        }
    }
}
