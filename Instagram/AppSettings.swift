import Foundation

/// User-adjustable settings. Keys are shared with @AppStorage in the views.
enum AppSettings {
    enum Key {
        static let feedCap = "feedCap"
        static let hideSuggestions = "hideSuggestions"
        static let blockActivity = "blockActivity"
        static let hideSiteTabBar = "hideSiteTabBar"
        static let blockAppPrompts = "blockAppPrompts"
        static let myUsername = "myUsername"
        static let people = "people"
        static let faceIDLock = "faceIDLock"
        static let appearance = "appearance"
        static let autoCheckUpdates = "autoCheckUpdates"
        static let githubRepo = "githubRepo"
        static let lastUpdateCheck = "lastUpdateCheck"
        static let notifiedVersion = "notifiedVersion"
        static let scriptAutoInstall = "scriptAutoInstall"
        static let lastScriptCheck = "lastScriptCheck"
    }

    enum Defaults {
        static let feedCap = 30
        static let hideSuggestions = true
        static let blockActivity = true
        static let hideSiteTabBar = true
        static let blockAppPrompts = true
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.feedCap: Defaults.feedCap,
            Key.hideSuggestions: Defaults.hideSuggestions,
            Key.blockActivity: Defaults.blockActivity,
            Key.hideSiteTabBar: Defaults.hideSiteTabBar,
            Key.blockAppPrompts: Defaults.blockAppPrompts,
            Key.faceIDLock: false,
            Key.appearance: "auto",
            Key.autoCheckUpdates: true,
            Key.scriptAutoInstall: true,
        ])
    }

    static var feedCap: Int { UserDefaults.standard.integer(forKey: Key.feedCap) }
    static var hideSuggestions: Bool { UserDefaults.standard.bool(forKey: Key.hideSuggestions) }
    static var blockActivity: Bool { UserDefaults.standard.bool(forKey: Key.blockActivity) }
    static var hideSiteTabBar: Bool { UserDefaults.standard.bool(forKey: Key.hideSiteTabBar) }
    static var blockAppPrompts: Bool { UserDefaults.standard.bool(forKey: Key.blockAppPrompts) }
    /// Your username (found automatically after login, or typed in). "" if unknown.
    static var myUsername: String { cleanUsername(UserDefaults.standard.string(forKey: Key.myUsername) ?? "") }

    // MARK: Saved people (stored as one username per line)
    static func parsePeople(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }
    static func serializePeople(_ list: [String]) -> String { list.joined(separator: "\n") }

    /// Turns "@Name", "name " or "instagram.com/name/" into "name". Returns "" if it isn't a valid username.
    static func cleanUsername(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "instagram.com/") { s = String(s[r.upperBound...]) }
        s = String(s.split(separator: "/").first ?? "")
        s = String(s.split(separator: "?").first ?? "")
        if s.hasPrefix("@") { s.removeFirst() }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._")
        guard !s.isEmpty, s.count <= 30, s.allSatisfy({ allowed.contains($0) }) else { return "" }
        return s
    }
}
