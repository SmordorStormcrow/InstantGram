import SwiftUI
import UserNotifications
import Combine

/// Kept's version. When you publish an update, raise this number and make a GitHub release
/// with the same number as its tag (for example 1.1 and v1.1).
enum AppInfo {
    static let version = "1.0"

    /// "v1.2.0" -> "1.2.0"
    static func clean(_ tag: String) -> String {
        var s = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
        return s
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let y = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Accepts "name/repo", "github.com/name/repo" or the full link. nil if it isn't valid.
    static func cleanRepo(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www.", "github.com/"] where s.lowercased().hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        if s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(separator: "/")
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { allowed.contains($0) } }) else { return nil }
        return parts.joined(separator: "/")
    }
}

/// Checks your GitHub repository for a newer release. It only reads public release info
/// (version number and notes). Nothing is downloaded into the app and nothing is sent.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let notes: String
        let url: URL
    }

    enum Status: Equatable {
        case idle, checking, upToDate
        case available(Release)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    var available: Release? {
        if case .available(let r) = status { return r }
        return nil
    }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let body: String?
        let html_url: String
    }

    /// Automatic check: at most every 6 hours, when Kept is opened.
    func checkIfDue() async {
        guard UserDefaults.standard.bool(forKey: AppSettings.Key.autoCheckUpdates) else { return }
        guard AppInfo.cleanRepo(UserDefaults.standard.string(forKey: AppSettings.Key.githubRepo) ?? "") != nil else { return }
        let last = UserDefaults.standard.double(forKey: AppSettings.Key.lastUpdateCheck)
        guard Date().timeIntervalSince1970 - last > 6 * 3600 else { return }
        await check(notify: true)
    }

    func check(notify: Bool = false) async {
        guard let repo = AppInfo.cleanRepo(UserDefaults.standard.string(forKey: AppSettings.Key.githubRepo) ?? ""),
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            status = .failed("Enter your GitHub repository below first.")
            return
        }
        status = .checking
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Kept/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 {
                status = .failed("No release found. Check the repository name, that it\u{2019}s public, and that it has at least one release.")
                return
            }
            guard code == 200 else {
                status = .failed("GitHub didn\u{2019}t answer properly (error \(code)). Try again later.")
                return
            }
            let info = try JSONDecoder().decode(GitHubRelease.self, from: data)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppSettings.Key.lastUpdateCheck)
            let version = AppInfo.clean(info.tag_name)
            let release = Release(version: version,
                                  notes: (info.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                  url: URL(string: info.html_url) ?? URL(string: "https://github.com/\(repo)")!)
            if AppInfo.isNewer(version, than: AppInfo.version) {
                status = .available(release)
                if notify { notifyOnce(release) }
            } else {
                status = .upToDate
            }
        } catch {
            status = .failed("Couldn\u{2019}t reach GitHub. Check your connection and try again.")
        }
    }

    /// One notification per new version.
    private func notifyOnce(_ release: Release) {
        let key = AppSettings.Key.notifiedVersion
        guard UserDefaults.standard.string(forKey: key) != release.version else { return }
        UserDefaults.standard.set(release.version, forKey: key)
        let content = UNMutableNotificationContent()
        content.title = "Kept \(release.version) is available"
        content.body = "Open Settings \u{2192} Updates in Kept to see what\u{2019}s new."
        let request = UNNotificationRequest(identifier: "kept-update-\(release.version)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// Settings -> Updates.
struct UpdatesView: View {
    @ObservedObject private var checker = UpdateChecker.shared
    @AppStorage(AppSettings.Key.autoCheckUpdates) private var autoCheck = true
    @AppStorage(AppSettings.Key.githubRepo) private var repo = ""
    @State private var showInstall = false

    private var repoValid: Bool { AppInfo.cleanRepo(repo) != nil }

    var body: some View {
        Form {
            ScriptUpdateSection()

            Section {
                LabeledContent("App version", value: AppInfo.version)
                statusRow
                Button("Check for app updates") { Task { await checker.check() } }
                    .disabled(!repoValid || checker.status == .checking)
            }

            if let release = checker.available {
                Section {
                    Text(release.notes.isEmpty ? "No notes for this version." : release.notes)
                        .font(.subheadline)
                    Button("Update to \(release.version)") { showInstall = true }
                        .bold()
                    Link("View on GitHub", destination: release.url)
                } header: {
                    Text("What\u{2019}s new in \(release.version)")
                }
            }

            Section {
                Toggle("Check automatically", isOn: $autoCheck)
            } footer: {
                Text("When you open Kept, it checks GitHub at most every 6 hours and sends a notification when a new version comes out.")
            }

            Section {
                TextField("username/repository", text: $repo)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("GitHub repository")
            } footer: {
                Text(repo.isEmpty || repoValid
                     ? "The public repository that holds Kept\u{2019}s code, for example simeonb/kept. Kept only reads its release list."
                     : "That doesn\u{2019}t look like a repository. Use the form username/repository.")
            }
        }
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInstall) {
            if let release = checker.available { InstallUpdateSheet(release: release) }
        }
    }

    @ViewBuilder private var statusRow: some View {
        switch checker.status {
        case .idle:
            Text(repoValid ? "Not checked yet" : "Add your GitHub repository below")
                .foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 8) { ProgressView(); Text("Checking\u{2026}").foregroundStyle(.secondary) }
        case .upToDate:
            Label("Kept is up to date", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .available(let r):
            Label("Version \(r.version) is available", systemImage: "arrow.down.circle.fill")
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// iPhone apps can't replace themselves (only the App Store and TestFlight can do that),
/// so a new version is installed from your Mac with Xcode.
struct InstallUpdateSheet: View {
    let release: UpdateChecker.Release
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("iOS only lets the App Store and TestFlight replace apps, so Kept\u{2019}s updates are installed from your Mac. Your login and settings stay.")
                } header: { Text("How updates install") }

                Section {
                    Text("1. On your Mac, open the release on GitHub and download its .zip.")
                    Text("2. In Xcode, replace the .swift files with the new ones.")
                    Text("3. Plug in your iPhone and press \u{2318}R.")
                } header: { Text("Install \(release.version)") } footer: {
                    Text("Pressing \u{2318}R also renews Kept for another 7 days.")
                }

                Section { Link("Open the release on GitHub", destination: release.url) }
            }
            .navigationTitle("Update to \(release.version)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}
