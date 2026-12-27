import SwiftUI
import Combine
import CryptoKit

/// Filter updates without Xcode, like RetroArch updating its core files: the app stays the same,
/// and only the script that runs inside Instagram's pages (hiding, blocking, Reels, the bar) is
/// swapped. Then the pages reload. Login is kept.
///
/// Safety: that script runs inside your logged-in Instagram, so Kept only accepts updates signed
/// with the private key that stays on your Mac (Tools/kept-pack.swift). If anyone else changed
/// the files on GitHub, the signature wouldn't match and Kept would ignore them.
enum ScriptStore {
    /// Your public key, printed by `swift Tools/kept-pack.swift keygen`. Empty = filter updates off.
    static let publicKey = ""
    /// Where updates live: https://github.com/<your repo>/tree/<branch>/updates
    static let branch = "main"

    struct Pack {
        let version: Int
        let notes: String
        let minApp: String
        let script: String
        let rules: [String: Any]
    }

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("KeptFilters", isDirectory: true)
    }
    private static var packURL: URL { folder.appendingPathComponent("kept-pack.json") }
    private static var sigURL: URL { folder.appendingPathComponent("kept-pack.sig") }

    /// Checks the signature first; returns nil for anything that isn't a genuine, sensible update.
    static func parse(_ data: Data, signature sigFile: Data) -> Pack? {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sig = Data(base64Encoded: String(decoding: sigFile, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)),
              key.isValidSignature(sig, for: data),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["format"] as? Int == 1,
              let version = json["version"] as? Int,
              let script = json["script"] as? String,
              script.contains("__keptLoaded") else { return nil }
        return Pack(version: version,
                    notes: json["notes"] as? String ?? "",
                    minApp: json["minApp"] as? String ?? "1.0",
                    script: script,
                    rules: json["rules"] as? [String: Any] ?? [:])
    }

    /// The update saved on this iPhone (checked again every time it's read).
    static var installed: Pack? {
        guard let data = try? Data(contentsOf: packURL), let sig = try? Data(contentsOf: sigURL) else { return nil }
        return parse(data, signature: sig)
    }

    /// The update, if it's newer than the script built into the app and this app can run it.
    /// Installing a newer Kept from Xcode automatically goes back to the built-in script.
    static var active: Pack? {
        guard let p = installed, p.version > FilterScript.version,
              !AppInfo.isNewer(p.minApp, than: AppInfo.version) else { return nil }
        return p
    }

    static var activeSource: String { active?.script ?? FilterScript.source }
    static var activeVersion: Int { active?.version ?? FilterScript.version }
    static var ruleOverrides: [String: Any] { active?.rules ?? [:] }

    static func save(_ data: Data, signature: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: packURL, options: .atomic)
        try signature.write(to: sigURL, options: .atomic)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
final class ScriptUpdater: ObservableObject {
    static let shared = ScriptUpdater()

    enum Phase: Equatable { case idle, checking, upToDate, available, failed(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var available: ScriptStore.Pack?
    @Published private(set) var activeVersion = ScriptStore.activeVersion
    @Published private(set) var usingUpdate = ScriptStore.active != nil
    /// Set when an update was installed automatically: it's applied the next time you leave Kept,
    /// so a page never reloads while you're using it.
    @Published private(set) var waitingToApply = false

    private var downloaded: (data: Data, sig: Data)?

    private var repo: String? { AppInfo.cleanRepo(UserDefaults.standard.string(forKey: AppSettings.Key.githubRepo) ?? "") }
    var hasKey: Bool { !ScriptStore.publicKey.isEmpty }
    var isSetUp: Bool { hasKey && repo != nil }

    /// When Kept opens: checks at most every 3 hours, and installs if automatic installs are on.
    func checkIfDue() async {
        let d = UserDefaults.standard
        guard isSetUp, phase != .checking,
              d.bool(forKey: AppSettings.Key.autoCheckUpdates) || d.bool(forKey: AppSettings.Key.scriptAutoInstall) else { return }
        guard Date().timeIntervalSince1970 - d.double(forKey: AppSettings.Key.lastScriptCheck) > 3 * 3600 else { return }
        await check()
        if available != nil && d.bool(forKey: AppSettings.Key.scriptAutoInstall) {
            install(applyNow: false)
        }
    }

    func check() async {
        guard let repo, hasKey else {
            phase = .failed("Filter updates aren\u{2019}t set up yet (see the README).")
            return
        }
        phase = .checking
        let base = "https://raw.githubusercontent.com/\(repo)/\(ScriptStore.branch)/updates/"
        do {
            let data = try await fetch(base + "kept-pack.json")
            let sig = try await fetch(base + "kept-pack.sig")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppSettings.Key.lastScriptCheck)
            guard let pack = ScriptStore.parse(data, signature: sig) else {
                available = nil
                phase = .failed("The update on GitHub isn\u{2019}t signed with your key, so Kept ignored it.")
                return
            }
            if pack.version <= ScriptStore.activeVersion {
                available = nil
                phase = .upToDate
            } else if AppInfo.isNewer(pack.minApp, than: AppInfo.version) {
                available = nil
                phase = .failed("Filters \(pack.version) need Kept \(pack.minApp) or later. Install that from Xcode first.")
            } else {
                available = pack
                downloaded = (data, sig)
                phase = .available
            }
        } catch FetchError.notFound {
            phase = .failed("No updates folder found in \(repo) yet.")
        } catch {
            phase = .failed("Couldn\u{2019}t reach GitHub. Check your connection and try again.")
        }
    }

    /// Saves the update. applyNow: reload Instagram's pages straight away (the "reboot").
    func install(applyNow: Bool) {
        guard let file = downloaded else { return }
        do {
            try ScriptStore.save(file.data, signature: file.sig)
        } catch {
            phase = .failed("Couldn\u{2019}t save the update.")
            return
        }
        downloaded = nil
        available = nil
        phase = .upToDate
        refresh()
        if applyNow { reloadPages() } else { waitingToApply = true }
    }

    /// Called when you leave Kept.
    func applyPending() {
        guard waitingToApply else { return }
        reloadPages()
    }

    /// Removes the downloaded update and goes back to the script built into the app.
    func useBuiltIn() {
        ScriptStore.remove()
        refresh()
        reloadPages()
    }

    private func refresh() {
        activeVersion = ScriptStore.activeVersion
        usingUpdate = ScriptStore.active != nil
    }

    private func reloadPages() {
        waitingToApply = false
        BarTransition.reset()
        WebViewStore.shared.rebuild()   // every tab reloads with the new script; you stay logged in
    }

    private enum FetchError: Error { case notFound, failed }

    private func fetch(_ address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw FetchError.failed }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw FetchError.notFound }
        guard code == 200 else { throw FetchError.failed }
        return data
    }
}

/// Settings > Updates > Filters and scripts.
struct ScriptUpdateSection: View {
    @ObservedObject private var updater = ScriptUpdater.shared
    @AppStorage(AppSettings.Key.scriptAutoInstall) private var autoInstall = true
    @State private var confirmReset = false

    var body: some View {
        Section {
            LabeledContent("Filters in use",
                           value: updater.usingUpdate ? "Update \(updater.activeVersion)" : "Built-in \(updater.activeVersion)")
            if updater.isSetUp {
                Toggle("Install automatically", isOn: $autoInstall).tint(.green)
                Button {
                    Task { await updater.check() }
                } label: {
                    HStack {
                        Text("Check for filter updates")
                        Spacer()
                        if updater.phase == .checking { ProgressView() }
                    }
                }
                .disabled(updater.phase == .checking)
                status
            }
            if updater.usingUpdate {
                Button("Go back to built-in filters", role: .destructive) { confirmReset = true }
            }
        } header: {
            Text("Filters and scripts")
        } footer: {
            Text(footer)
        }
        .confirmationDialog("Go back to the filters built into Kept?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Go back and reload", role: .destructive) { updater.useBuiltIn() }
        }
    }

    @ViewBuilder private var status: some View {
        if updater.waitingToApply {
            Label("Installed. It starts the next time you leave Kept.", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        }
        switch updater.phase {
        case .upToDate where !updater.waitingToApply:
            Label("Filters are up to date", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .available:
            if let pack = updater.available {
                if !pack.notes.isEmpty { Text(pack.notes).font(.subheadline) }
                Button("Install filters \(pack.version) and reload") { updater.install(applyNow: true) }
                    .bold()
            }
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    private var footer: String {
        guard updater.hasKey else {
            return "Not set up yet. Add your public key to ScriptUpdater.swift and your repository below (see the README)."
        }
        guard updater.isSetUp else { return "Add your GitHub repository below to turn on filter updates." }
        return "Updates what Kept hides and blocks, and how Reels behave, without Xcode. Only updates signed on your Mac are accepted. Automatic installs start the next time you leave Kept, so nothing reloads while you\u{2019}re using it."
    }
}
