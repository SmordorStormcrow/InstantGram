import SwiftUI
import LocalAuthentication
import Combine

/// Optional Face ID lock. Works entirely on the phone: Kept only learns
/// "success" or "failed" from iOS and never sees your face data.
@MainActor
final class AppLock: ObservableObject {
    static let shared = AppLock()

    @Published private(set) var isLocked: Bool
    @Published private(set) var lastError: String?
    private var isAuthenticating = false

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: AppSettings.Key.faceIDLock) }

    private init() {
        isLocked = UserDefaults.standard.bool(forKey: AppSettings.Key.faceIDLock)
    }

    /// "Face ID", "Touch ID" or "Passcode", for labels.
    static var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    /// Called when Kept goes to the background.
    func lockIfEnabled() {
        if isEnabled { isLocked = true }
    }

    /// Asks for Face ID, falling back to the phone passcode if Face ID fails.
    func unlock() {
        guard isLocked, !isAuthenticating else { return }
        Task {
            if await authenticate(reason: "Unlock Kept") { isLocked = false }
        }
    }

    /// Used by the Settings switch: confirms Face ID works before turning the lock on.
    func setEnabled(_ on: Bool) async -> Bool {
        if on {
            guard await authenticate(reason: "Turn on Face ID for Kept") else { return false }
        }
        UserDefaults.standard.set(on, forKey: AppSettings.Key.faceIDLock)
        objectWillChange.send()
        return true
    }

    private func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // No passcode set on the phone: a lock isn't possible, so don't trap the user.
            lastError = "Set a passcode on your iPhone to use this."
            isLocked = false
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            lastError = nil
            return ok
        } catch {
            lastError = nil   // cancelled or failed; the lock screen offers "Unlock" again
            return false
        }
    }
}

/// Covers the app while locked, and in the app switcher so chats aren't visible there.
struct LockScreen: View {
    @ObservedObject var lock = AppLock.shared

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("Kept is locked").font(.headline)
                if lock.isLocked {
                    Button("Unlock with \(AppLock.biometryName)") { lock.unlock() }
                        .buttonStyle(.borderedProminent)
                        .tint(.primary)
                }
            }
        }
    }
}
