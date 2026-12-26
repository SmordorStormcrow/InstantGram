import Foundation

/// EVERYTHING YOU'LL NEED TO TWEAK WHEN INSTAGRAM CHANGES ITS SITE LIVES HERE.
/// Use Safari's Web Inspector (see README) to find new selectors.
enum FilterRules {

    /// Paths that are never allowed to load. Matches the path itself and anything below it.
    /// "/reels" blocks the endless Reels feed. Single shared Reels use "/reel/<code>" and stay allowed.
    static func blockedPrefixes(for tab: AppTab) -> [String] {
        var rules = ["/explore", "/reels"]
        // The settings sheet must be able to reach notification settings, so it skips this rule.
        if AppSettings.blockActivity && tab != .settings {
            rules += ["/accounts/activity", "/notifications"]   // likes/follows activity page
        }
        return rules
    }

    /// Exceptions to the blocked paths above. "/explore/search" is the people search page
    /// (hashtag and place pages under /explore stay blocked).
    static let allowedPaths = ["/explore/search"]

    /// CSS selectors hidden on every page. Link-based selectors (href) survive redesigns best.
    static let hiddenSelectors: [String] = [
        "a[href=\"/explore/\"]",
        "a[href=\"/reels/\"]",
        "a[href=\"/accounts/activity/\"]",
        "a[href=\"/notifications/\"]",
        // "Open in app" / App Store links
        "a[href^=\"instagram://\"]",
        "a[href*=\"apps.apple.com\"]",
        "a[href*=\"itunes.apple.com\"]",
    ]

    /// Headings that mark suggestion blocks. The block containing one of these gets hidden.
    /// English only; add your language's wording if your Instagram is in another language.
    static let suggestionPhrases: [String] = [
        "Suggested for you",
        "Suggested posts",
        "Suggested reels",
        "Suggestions for you",
        "You might like",
        "Discover more",
    ]

    /// Accessibility labels of Instagram's "+" (new post) button. Hidden everywhere
    /// except the New post screen in the More tab.
    static let createButtonLabels = ["New post", "New Post", "Create"]

    /// Accessibility labels of Instagram's back arrow. Hidden on each tab's start page.
    static let backButtonLabels = ["Back"]

    // MARK: "Open in the app" prompts
    /// Pop-ups containing any of these phrases get dismissed ("Not now") or hidden.
    static let appPromptPhrases = [
        "open app", "open the app", "open instagram", "use the app", "get the app",
        "open in app", "open in the app", "better in the app", "in the app",
        "download the app", "switch to the app",
    ]
    /// Buttons/links with exactly this text are hidden (e.g. the "Open app" button in the header).
    static let appPromptButtons = [
        "open app", "open the app", "open instagram", "use the app", "use app",
        "get the app", "get app", "open in app", "switch to the app",
    ]
    /// Buttons Kept presses to close those pop-ups.
    static let dismissWords = ["not now", "cancel", "close", "no thanks", "continue on web", "stay on web", "dismiss"]

    /// Hosts the app will load itself. Everything else opens in Safari.
    static let allowedHostSuffixes = ["instagram.com", "facebook.com", "meta.com"]

    // MARK: Instagram pages Kept links to
    enum Pages {
        static let search = "/explore/search/"
        static let settings = "/accounts/edit/"
        /// Instagram settings pages listed in More > Instagram settings.
        /// If Instagram moves one, change its address here.
        static let notificationSettings = "/push/web/settings/"
        static let privacySettings = "/accounts/privacy_and_security/"
        static let accountsCenter = "https://accountscenter.instagram.com/"
        static func profile(_ user: String) -> String { "/\(user)/" }
        static func story(_ user: String) -> String { "/stories/\(user)/" }
        static func followingList(_ user: String) -> String { "/\(user)/following/" }

        /// First path segments that are Instagram pages, not usernames.
        static let reserved: Set<String> = [
            "direct", "explore", "reel", "reels", "p", "tv", "accounts", "stories", "about", "legal",
            "developer", "challenge", "emails", "web", "api", "graphql", "ajax", "session", "oauth",
            "privacy", "press", "help", "directory", "notifications", "login", "signup", "your_activity",
        ]

        /// The username if `url` is a profile page (instagram.com/<name>/...), otherwise nil.
        static func username(from url: URL?) -> String? {
            guard let url, url.host?.hasSuffix("instagram.com") == true else { return nil }
            let parts = url.path.split(separator: "/").map(String.init)
            guard let first = parts.first, !reserved.contains(first.lowercased()) else { return nil }
            if parts.count > 1, !["tagged", "reels", "following", "followers", "saved"].contains(parts[1]) { return nil }
            let name = AppSettings.cleanUsername(first)
            return name.isEmpty ? nil : name
        }
    }
}
