import Foundation

enum NavigationDecision: Equatable {
    case allow
    case block
    case redirect(URL)
    case external
}

/// Rules for full page loads. Instagram's in-page (single-page-app) navigation is
/// guarded separately by FilterScript, because it never reaches WKNavigationDelegate.
enum NavigationPolicy {
    static let followingURL = URL(string: "https://www.instagram.com/?variant=following")!

    static func decide(_ url: URL, tab: AppTab) -> NavigationDecision {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "http", "https": break
        case "about", "blob", "data": return .allow
        case "instagram", "itms-apps", "itms-appss": return .block   // "Open in app" / App Store nags
        default: return .external                                   // mailto:, tel:, sms: ...
        }

        let host = url.host?.lowercased() ?? ""
        let isMeta = FilterRules.allowedHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
        guard isMeta else { return .external }

        let isMainSite = host == "instagram.com" || host == "www.instagram.com"
        guard isMainSite else { return .allow }   // l.instagram.com link redirects, login hosts, etc.

        let path = normalized(url.path)
        let segments = path.split(separator: "/").map(String.init)

        // instagram.com/reels/<code>/ is sometimes used for a single shared Reel: open it as /reel/<code>/
        if segments.count == 2, segments[0] == "reels" {
            return .redirect(URL(string: "https://www.instagram.com/reel/\(segments[1])/")!)
        }

        if isBlocked(path, tab: tab) { return .block }

        // The plain home feed is algorithmic. The Following tab gets the chronological feed;
        // every other tab stays on its own start page.
        if path == "/" {
            if tab.hidesHomePosts { return .allow }   // posts are hidden there; only the Stories row shows
            guard tab == .following else { return .redirect(tab.homeURL) }
            let variant = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "variant" })?.value
            if variant != "following" { return .redirect(followingURL) }
        }
        return .allow
    }

    static func isBlocked(_ rawPath: String, tab: AppTab) -> Bool {
        let path = normalized(rawPath)
        let under = { (rule: String) in path == rule || path.hasPrefix(rule + "/") }
        if FilterRules.allowedPaths.contains(where: under) { return false }
        return FilterRules.blockedPrefixes(for: tab).contains(where: under)
    }

    private static func normalized(_ path: String) -> String {
        var p = path.isEmpty ? "/" : path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
