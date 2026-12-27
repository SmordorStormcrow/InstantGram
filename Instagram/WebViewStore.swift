import SwiftUI
import WebKit
import Combine

/// Keeps one long-lived web view per tab so switching tabs doesn't reload anything.
@MainActor
final class WebViewStore: ObservableObject {
    static let shared = WebViewStore()

    /// Bumped by rebuild(); ContentView uses it as an identity to recreate the tabs.
    @Published private(set) var generation = 0

    private var webViews: [AppTab: WKWebView] = [:]
    private var delegates: [AppTab: WebDelegate] = [:]

    func webView(for tab: AppTab) -> WKWebView {
        if let existing = webViews[tab] { return existing }
        let delegate = WebDelegate(tab: tab)
        let webView = WebViewFactory.make(for: tab, delegate: delegate)
        webView.load(URLRequest(url: tab.homeURL))
        webViews[tab] = webView
        delegates[tab] = delegate
        return webView
    }

    /// Load an Instagram page (e.g. "/someone/") in a tab's web view.
    func open(_ path: String, in tab: AppTab) {
        let full = path.hasPrefix("http") ? path : "https://www.instagram.com" + path
        guard let url = URL(string: full) else { return }
        if tab == .stories { StoryStripState.shared.ready = false }
        LoadState.shared.start(tab)
        webView(for: tab).load(URLRequest(url: url))
    }

    /// Fresh Stories row (after a refresh or after watching a story).
    /// Tapping the tab you're already on: back to that tab's start page,
    /// or to the top if you're already there (like the real app).
    func goHome(_ tab: AppTab) {
        guard let view = webViews[tab] else { return }
        if tab.isHome(view.url) {
            view.evaluateJavaScript("window.scrollTo({top: 0, behavior: 'smooth'})")
            view.scrollView.setContentOffset(CGPoint(x: 0, y: -view.scrollView.adjustedContentInset.top), animated: true)
        } else {
            open(tab.homeURL.absoluteString, in: tab)
        }
    }

    /// Bumped when the Settings tab is tapped again, so it closes any open page.
    @Published var settingsHomeTap = 0

    /// True while a Reel or story is open in Messages or Following: Kept's tab bar steps aside
    /// so it fills the screen like the real app (a shorter screen is what caused the black bars).
    @Published var fullScreen = false

    /// Reloads every page (used when switching light/dark, so Instagram redraws in the new colours).
    func applyAppearance(_ style: UIUserInterfaceStyle, reload: Bool) {
        for view in webViews.values {
            view.overrideUserInterfaceStyle = style
            if reload { view.reload() }
        }
    }

    func reloadStrip() {
        guard let strip = webViews[.stories] else { return }
        StoryStripState.shared.ready = false
        StoryStripState.shared.failed = false
        strip.load(URLRequest(url: AppTab.stories.homeURL))
    }

    /// Hand a photo or video to Instagram's own upload box in the Following tab, which starts
    /// Instagram's normal posting screens. Calls back false if that didn't work.
    func attachToNewPost(_ media: PickedMedia, done: @escaping (Bool) -> Void) {
        guard let feed = webViews[.following], media.data.count < 100_000_000 else { done(false); return }
        feed.callAsyncJavaScript(
            "return await (window.__keptAttach ? window.__keptAttach(name, type, b64) : false);",
            arguments: ["name": media.name, "type": media.mime, "b64": media.data.base64EncodedString()],
            in: nil, in: .page
        ) { result in
            if case .success(let value) = result { done((value as? Bool) == true) } else { done(false) }
        }
    }

    /// Recreate all web views (picks up new settings). Login is kept.
    func rebuild() {
        for webView in webViews.values {
            webView.stopLoading()
            webView.configuration.userContentController
                .removeScriptMessageHandler(forName: WebViewFactory.messageHandlerName)
        }
        webViews.removeAll()
        delegates.removeAll()
        generation += 1
    }

    func clearAllData() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                               modifiedSince: .distantPast)
        rebuild()
    }
}

/// The Stories row above the Following feed. Until it's ready, Kept shows grey placeholder
/// circles, so Instagram's logo, bottom bar and feed never flash.
@MainActor
final class StoryStripState: ObservableObject {
    static let shared = StoryStripState()
    @Published var ready = false
    /// Height of Instagram's Stories row, measured on the page.
    @Published var height: CGFloat = 108
    /// True if Kept couldn't find the Stories row; the strip is then hidden.
    @Published var failed = false
}

/// A story opened from the Stories row, shown full screen.
struct StoryLink: Identifiable, Equatable {
    let url: URL
    var id: String { url.absoluteString }
}

@MainActor
final class StoryViewerState: ObservableObject {
    static let shared = StoryViewerState()
    @Published var link: StoryLink?
    /// True once the viewer has actually shown a story (so its blank start page doesn't close it).
    var sawStory = false

    func show(_ url: URL) {
        sawStory = false
        link = StoryLink(url: url)
    }

    /// Called when Instagram leaves the story. Closing the sheet then refreshes the Stories row.
    func close() {
        guard link != nil, sawStory else { return }
        link = nil
    }

    /// Called when the sheet has closed, however it was closed.
    func didClose() {
        sawStory = false
        WebViewStore.shared.reloadStrip()   // updates the rings you've watched
    }
}

/// The Following tab's header: the Stories row shows only at the top of your feed.
@MainActor
final class FollowingChrome: ObservableObject {
    static let shared = FollowingChrome()
    @Published var atHome = true
    @Published var atTop = true
}

/// Which pages are ready to show. Until a page is ready, Kept covers it with a loading circle,
/// so Instagram's logo screen, bottom bar and half-built pages never flash.
@MainActor
final class LoadState: ObservableObject {
    static let shared = LoadState()
    @Published private(set) var shown: Set<AppTab> = []
    @Published private(set) var failed: Set<AppTab> = []
    private var attempt: [AppTab: Int] = [:]

    /// True while the loading circle should cover this page.
    func isCovered(_ tab: AppTab) -> Bool { !shown.contains(tab) && !failed.contains(tab) }

    /// A new page started loading.
    func start(_ tab: AppTab, maxWait: Double = 10) {
        shown.remove(tab)
        failed.remove(tab)
        attempt[tab, default: 0] += 1
        let mine = attempt[tab]!
        // Never cover a page for longer than maxWait.
        reveal(tab, after: maxWait, ifAttempt: mine)
    }

    /// Kept's script says the page has real content and Instagram's extras are hidden.
    func painted(_ tab: AppTab) {
        guard !shown.contains(tab) else { return }
        shown.insert(tab)   // straight away: the cover never holds back a ready page
    }

    /// The page finished loading. If the script hasn't said it's ready yet, show it shortly anyway.
    func finished(_ tab: AppTab) { reveal(tab, after: 1.5, ifAttempt: attempt[tab, default: 0]) }

    /// The page couldn't load (e.g. no connection).
    func fail(_ tab: AppTab) { failed.insert(tab) }

    private func reveal(_ tab: AppTab, after seconds: Double, ifAttempt mine: Int) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard attempt[tab, default: 0] == mine, !shown.contains(tab) else { return }
            shown.insert(tab)
        }
    }
}
