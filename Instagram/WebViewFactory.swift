import UIKit
import WebKit

enum WebViewFactory {
    static let messageHandlerName = "kept"

    static func make(for tab: AppTab, delegate: WebDelegate) -> WKWebView {
        let config = WKWebViewConfiguration()

        // Shared, persistent login stored on this iPhone only (same store for both tabs).
        config.websiteDataStore = .default()

        // No autoplay: every video (muted or not) waits for a tap.
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all

        // Present as regular mobile Safari so Instagram serves its normal mobile site.
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"

        let ucc = config.userContentController
        ucc.addUserScript(WKUserScript(source: FilterScript.configScript(for: tab),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: ScriptStore.activeSource,
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(delegate, name: messageHandlerName)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
        webView.allowsBackForwardNavigationGestures = true
        // Plain background while pages load, instead of a black flash.
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.overrideUserInterfaceStyle = Appearance.current.style   // Light/Dark setting
        delegate.webView = webView
        delegate.reelLock = ReelLock(webView: webView)
        KeyboardBar.hide(in: webView)
        // Like an app: pages never zoom (double-tapping a post likes it instead).
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.maximumZoomScale = 1
        webView.scrollView.bouncesZoom = false

        // No swipe-back on the tab's start page (there is nothing of yours to go back to).
        delegate.urlObservation = webView.observe(\.url, options: [.initial, .new]) { view, _ in
            Task { @MainActor in
                view.allowsBackForwardNavigationGestures = !(tab.hidesBackAtHome && tab.isHome(view.url))
                // Reel pages: no bounce, so no black edges when you try to swipe.
                view.scrollView.bounces = !(view.url?.path.hasPrefix("/reel/") ?? false)
                if tab == .following {
                    let home = tab.isHome(view.url)
                    if FollowingChrome.shared.atHome != home { FollowingChrome.shared.atHome = home }
                }
                // Story viewer: when Instagram closes the story (leaves /stories/), close the viewer.
                if tab == .storyViewer, let url = view.url, url.host?.hasSuffix("instagram.com") == true {
                    if url.path.hasPrefix("/stories/") { StoryViewerState.shared.sawStory = true }
                    else { StoryViewerState.shared.close() }
                }
            }
        }

        if tab == .following {
            delegate.offsetObservation = webView.scrollView.observe(\.contentOffset, options: [.new]) { sv, _ in
                let y = sv.contentOffset.y + sv.adjustedContentInset.top
                Task { @MainActor in
                    let chrome = FollowingChrome.shared
                    if y > 80 && chrome.atTop { chrome.atTop = false }
                    else if y < 20 && !chrome.atTop { chrome.atTop = true }
                }
            }
        }

        if tab == .stories {
            // The row scrolls sideways on its own; the page itself never scrolls.
            webView.scrollView.isScrollEnabled = false
            webView.scrollView.bounces = false
        }

        if tab == .following {
            let refresh = UIRefreshControl()
            refresh.addTarget(delegate, action: #selector(WebDelegate.handleRefresh(_:)), for: .valueChanged)
            webView.scrollView.refreshControl = refresh
        }

        #if DEBUG
        webView.isInspectable = true   // Mac Safari > Develop > [your iPhone] to inspect the page
        #endif

        return webView
    }
}
