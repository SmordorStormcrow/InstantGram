import UIKit
import WebKit
import SwiftUI

@MainActor
final class WebDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let tab: AppTab
    weak var webView: WKWebView?
    private var lastRedirect = Date.distantPast
    /// Watches the page address to turn swipe-back off on the tab's start page.
    var urlObservation: NSKeyValueObservation?
    /// Watches how far the Following feed is scrolled, to tuck the Stories row away.
    var offsetObservation: NSKeyValueObservation?
    /// Switches off all swiping while a Reel is open.
    var reelLock: ReelLock?

    init(tab: AppTab) { self.tab = tab }

    // MARK: Full page loads
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        // Only police top-level pages; iframes, media and scripts load normally.
        if let frame = navigationAction.targetFrame, !frame.isMainFrame { return .allow }

        // Stories row: a tapped story opens full screen instead of inside the row.
        if tab == .stories, url.path.hasPrefix("/stories/") {
            StoryViewerState.shared.show(url)
            return .cancel
        }

        switch NavigationPolicy.decide(url, tab: tab) {
        case .allow:
            return .allow
        case .block:
            if webView.url == nil { webView.load(URLRequest(url: tab.homeURL)) }
            return .cancel
        case .redirect(let target):
            // Loop guard in case Instagram ever redirects back to the original URL.
            guard Date().timeIntervalSince(lastRedirect) > 3 else { return .allow }
            lastRedirect = Date()
            webView.load(URLRequest(url: target))
            return .cancel
        case .external:
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        reelLock?.set(false)
        BarTransition.reset()
        LoadState.shared.start(tab)
        if tab == .stories && tab.isHome(webView.url ?? tab.homeURL) { StoryStripState.shared.ready = false }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        LoadState.shared.finished(tab)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    /// Cancelled loads (Kept redirecting, or Instagram changing pages) aren't real failures.
    private func handleFailure(_ error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return }   // frame load interrupted
        LoadState.shared.fail(tab)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // MARK: target="_blank" links
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        switch NavigationPolicy.decide(url, tab: tab) {
        case .allow: webView.load(navigationAction.request)
        case .redirect(let target): webView.load(URLRequest(url: target))
        case .external: UIApplication.shared.open(url)
        case .block: break
        }
        return nil
    }

    // MARK: Messages from FilterScript
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        // Only listen to Instagram's own main page (not embedded frames or other sites).
        let host = message.frameInfo.securityOrigin.host.lowercased()
        guard message.frameInfo.isMainFrame,
              host == "instagram.com" || host.hasSuffix(".instagram.com"),
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "blocked":
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case "ready":
            if tab == .stories { StoryStripState.shared.ready = true }
        case "stripHeight":
            if let h = Double(body["detail"] as? String ?? "") {
                StoryStripState.shared.height = CGFloat(min(170, max(70, h)))
            }
        case "noStrip":
            StoryStripState.shared.failed = true
        case "openStory":
            if let s = body["detail"] as? String, let url = URL(string: s),
               url.scheme == "https", url.host?.hasSuffix("instagram.com") == true,
               url.path.hasPrefix("/stories/") {
                StoryViewerState.shared.show(url)
            }
        case "painted":
            LoadState.shared.painted(tab)
        case "covering":
            // A chat opening inside the page (no full page load): cover it for at most 6 seconds.
            LoadState.shared.start(tab, maxWait: 6)
        case "reelMode":
            reelLock?.set((body["detail"] as? String) == "1")
        case "fullScreen":
            // The white bar and buttons slide together over a still picture of the Reel,
            // so nothing shakes (see BarTransition.swift).
            let parts = (body["detail"] as? String ?? "").split(separator: "|", omittingEmptySubsequences: false)
            let on = parts.first == "1"
            let replyTop = parts.count > 1 ? Double(parts[1]).map { CGFloat($0) } : nil
            let mode = parts.count > 2 ? String(parts[2]) : ""
            if let webView {
                BarTransition.set(on, webView: webView, replyTop: replyTop, mode: mode)
            } else {
                WebViewStore.shared.fullScreen = on
            }
        case "unread":
            // Unread message count from the inbox page (see Notifier.swift).
            if tab == .messages, let n = Int(body["detail"] as? String ?? "") { Notifier.shared.unread(n) }
        case "me":
            // Your own username, read from Instagram's bottom bar. Only fills in an empty field.
            let name = AppSettings.cleanUsername(body["detail"] as? String ?? "")
            let saved = UserDefaults.standard.string(forKey: AppSettings.Key.myUsername) ?? ""
            if !name.isEmpty && saved.isEmpty {
                UserDefaults.standard.set(name, forKey: AppSettings.Key.myUsername)
            }
        default:
            #if DEBUG
            print("[Kept] \(type): \(body["detail"] ?? "")")
            #endif
        }
    }

    // MARK: Pull to refresh (Following tab only)
    @objc func handleRefresh(_ sender: UIRefreshControl) {
        if tab == .following { WebViewStore.shared.reloadStrip() }
        webView?.reload()
        sender.endRefreshing()
    }
}
