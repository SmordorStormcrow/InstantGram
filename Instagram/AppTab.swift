import Foundation

enum AppTab: Hashable {
    case messages, following, more
    /// Screens opened from the More tab (not tabs themselves).
    case search, create, people
    /// The Stories row above the Following feed, and the full-screen story viewer it opens.
    case stories, storyViewer
    /// Used by the Instagram settings sheet (not a real tab).
    case settings

    var homePath: String {
        switch self {
        case .messages:  return "/direct/inbox/"
        case .following: return "/?variant=following"
        case .more:      return "/direct/inbox/"   // More is a native screen; never loaded
        case .search:    return FilterRules.Pages.search
        case .create:    return "/"                  // home page with every post hidden; tap Instagram's +
        case .people:    return FilterRules.Pages.followingList(AppSettings.myUsername)
        case .stories:   return "/"
        case .storyViewer: return "/"
        case .settings:  return FilterRules.Pages.settings
        }
    }

    var homeURL: URL { URL(string: "https://www.instagram.com" + homePath) ?? URL(string: "https://www.instagram.com/")! }

    /// Remove Instagram's back arrow (and the swipe-back gesture) on this tab's start page.
    var hidesBackAtHome: Bool { self != .settings && self != .create }

    /// Pages that show Instagram's home page with all posts hidden.
    var hidesHomePosts: Bool { self == .stories || self == .create || self == .storyViewer }

    /// True when `url` is this tab's start page.
    func isHome(_ url: URL?) -> Bool {
        guard let url,
              let home = URLComponents(url: homeURL, resolvingAgainstBaseURL: false),
              let now = URLComponents(url: url, resolvingAgainstBaseURL: false),
              Self.trim(now.path) == Self.trim(home.path) else { return false }
        let want = home.queryItems?.first(where: { $0.name == "variant" })?.value
        let have = now.queryItems?.first(where: { $0.name == "variant" })?.value
        return want == nil || want == have
    }

    static func trim(_ path: String) -> String {
        var p = path.isEmpty ? "/" : path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
