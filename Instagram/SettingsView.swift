import SwiftUI
import Combine

/// The Settings tab: Instagram's settings, people you follow, and sign out.
/// Kept's own filters use fixed defaults (see AppSettings.swift). Kept's own options: appearance, Face ID, updates.
struct MoreView: View {
    @State private var sheet: MorePage?
    @State private var confirmSignOut = false
    @ObservedObject private var lock = AppLock.shared
    @State private var faceIDOn = AppLock.shared.isEnabled
    @AppStorage(AppSettings.Key.appearance) private var appearance = "auto"
    @ObservedObject private var updater = UpdateChecker.shared
    @ObservedObject private var scripts = ScriptUpdater.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Profile", "person.crop.circle", .settings(FilterRules.Pages.settings))
                    row("Following", "person.2", .people)
                    row("Notifications", "bell", .settings(FilterRules.Pages.notificationSettings))
                    row("Password and security", "key", .settings(FilterRules.Pages.accountsCenter))
                    row("Privacy", "lock", .settings(FilterRules.Pages.privacySettings))
                    row("All settings", "gearshape", .allSettings)
                } header: {
                    Text("Instagram settings")
                } footer: {
                    Text("Notification choices control the alerts from the official Instagram app. \u{201C}All settings\u{201D} opens your profile; tap the menu icon in its top corner for Instagram\u{2019}s full list.")
                }

                Section {
                    Picker("Appearance", selection: $appearance) {
                        Text("Auto").tag("auto")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Auto follows your iPhone. Applies to Kept and to Instagram\u{2019}s pages.")
                }

                Section {
                    Toggle(isOn: $faceIDOn) {
                        Label("Require \(AppLock.biometryName)", systemImage: "faceid")
                    }
                    .tint(.green)
                    .onChange(of: faceIDOn) { _, wanted in
                        guard wanted != lock.isEnabled else { return }
                        Task {
                            let ok = await lock.setEnabled(wanted)
                            if !ok { faceIDOn = lock.isEnabled }   // cancelled: put the switch back
                        }
                    }
                } header: {
                    Text("Kept")
                } footer: {
                    Text(lock.lastError ?? "Asks for \(AppLock.biometryName) each time you open Kept. If it fails, you can use your iPhone passcode.")
                }

                Section {
                    NavigationLink {
                        UpdatesView()
                    } label: {
                        HStack {
                            Label("Updates", systemImage: "arrow.down.circle")
                            Spacer()
                            if updater.available != nil || scripts.available != nil {
                                Text("New").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .safeAreaInset(edge: .bottom) {
                Button("Sign out", role: .destructive) { confirmSignOut = true }
                    .font(.footnote)
                    .padding(.bottom, 12)
            }
            .sheet(item: $sheet) { page in WebSheet(page: page) }
            .onReceive(WebViewStore.shared.$settingsHomeTap.dropFirst()) { _ in sheet = nil }
            .confirmationDialog("Sign out and delete all stored data?",
                                isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task { await WebViewStore.shared.clearAllData() }
                }
            }
        }
    }

    private func row(_ title: String, _ icon: String, _ page: MorePage) -> some View {
        Button { sheet = page } label: { Label(title, systemImage: icon) }
            .foregroundStyle(.primary)
    }
}

/// The pages the More tab opens, each in its own sheet.
enum MorePage: Identifiable, Hashable {
    case search, people, create, allSettings
    case settings(String)   // an Instagram settings page (path or full address)

    var id: String {
        switch self {
        case .search: return "search"
        case .people: return "people"
        case .create: return "create"
        case .allSettings: return "allSettings"
        case .settings(let path): return "settings:" + path
        }
    }

    var tab: AppTab {
        switch self {
        case .search:   return .search
        case .people:   return .people
        case .create:   return .create
        case .settings, .allSettings: return .settings
        }
    }

    var title: String {
        switch self {
        case .search: return "Search"
        case .people: return "Following"
        case .create: return "New post"
        case .allSettings: return "Instagram settings"
        case .settings(let path):
            if path == FilterRules.Pages.notificationSettings { return "Notifications" }
            if path == FilterRules.Pages.privacySettings { return "Privacy" }
            if path == FilterRules.Pages.accountsCenter { return "Password and security" }
            return "Profile"
        }
    }

    /// The page to load each time the sheet opens. nil = keep where you were (Search).
    var startPath: String? {
        switch self {
        case .search: return nil
        case .people: return FilterRules.Pages.followingList(AppSettings.myUsername)
        case .create: return "/"
        case .allSettings: return FilterRules.Pages.profile(AppSettings.myUsername)
        case .settings(let path): return path
        }
    }

    /// Needs your username to work.
    var needsUsername: Bool { self == .people || self == .allSettings }

    var hint: String? {
        self == .create ? "Tap Instagram\u{2019}s + button to choose a photo or video." : nil
    }
}

/// An Instagram page in a sheet with a Done button.
struct WebSheet: View {
    let page: MorePage
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.Key.myUsername) private var myUsername = ""
    @State private var typed = ""

    private var hasUsername: Bool { !AppSettings.cleanUsername(myUsername).isEmpty }

    var body: some View {
        NavigationStack {
            Group {
                if page.needsUsername && !hasUsername {
                    usernameForm
                } else {
                    // Covered by a loading circle until the new page is ready,
                    // so the previous page never flashes.
                    WebPage(tab: page.tab)
                        .ignoresSafeArea(edges: .bottom)
                        .onAppear {
                            if let path = page.startPath { WebViewStore.shared.open(path, in: page.tab) }
                        }
                }
            }
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if let hint = page.hint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
        }
    }

    /// Shown only if Kept couldn't find your username by itself.
    private var usernameForm: some View {
        Form {
            Section {
                TextField("Your username", text: $typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(save)
                Button("Continue", action: save)
                    .disabled(AppSettings.cleanUsername(typed).isEmpty)
            } footer: {
                Text("Kept normally finds this by itself after you log in. It\u{2019}s stored only on this iPhone.")
            }
        }
    }

    private func save() {
        let name = AppSettings.cleanUsername(typed)
        if !name.isEmpty { myUsername = name }
    }
}
