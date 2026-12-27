import UIKit
import WebKit
import SwiftUI

/// Moves Kept's white bar out of the way when a Reel opens, and back when it closes.
///
/// The Reel itself is never frozen or replaced by a picture. Only a copy of the white bar
/// (with the Messages, Following and Settings buttons) moves, sliding over the live page:
///
/// Opening, once Instagram's slide-in and bounce have finished:
///   1. A copy of the bar is laid exactly over the real one, so nothing visibly changes.
///   2. Underneath it, the page grows to full height. The Reel re-sizes once, hidden behind a
///      very quick cross-fade.
///   3. The copy slides down off the screen, uncovering the Reel's live reply bar.
/// Closing with the close/back button (Instagram's close is held back until step 3):
///   1. The copy slides up over the live Reel.
///   2. Underneath it, the page shrinks back and the real bar returns.
///   3. The copy is removed (it's identical to the real bar), and Instagram slides the Reel away,
///      uncovering the chat, already in the right place.
@MainActor
enum BarTransition {
    static let slide: TimeInterval = 0.35       // the bar's slide
    static let settle: TimeInterval = 0.12      // time for the page to re-measure itself
    static let blend: TimeInterval = 0.12       // the quick cross-fade over that re-measure

    private static var busy = false
    private static var pending: (on: Bool, reply: CGFloat?, mode: String)?
    private static weak var lastWebView: WKWebView?
    private static var generation = 0
    private static var overlays: [UIView] = []

    /// A copy of the white bar and its height, saved when a Reel opens, reused when it closes.
    private static var barCopy: UIView?
    private static var barHeight: CGFloat = 0

    /// mode: "tap" = closed with Instagram's close/back button (the page is waiting for us),
    ///       "gone" = the Reel has already gone (swiped away).
    static func set(_ on: Bool, webView: WKWebView, replyTop: CGFloat? = nil, mode: String = "") {
        lastWebView = webView
        if busy { pending = (on, replyTop, mode); return }
        guard WebViewStore.shared.fullScreen != on else {
            if mode == "tap" { letPageClose(webView) }
            return
        }
        guard let window = webView.window else {
            setState(on)
            if mode == "tap" { letPageClose(webView) }
            return
        }
        busy = true
        generation += 1
        if on { open(webView, window: window) } else { close(webView, window: window, mode: mode) }
    }

    /// Puts everything back to normal straight away (used when a new page loads).
    static func reset() {
        if let wv = lastWebView { unpin(wv); gap(wv, 0, animated: false) }
        generation += 1
        clearOverlays()
        busy = false
        pending = nil
        setState(false)
    }

    // MARK: Opening

    private static func open(_ webView: WKWebView, window: UIWindow) {
        let page = webView.convert(webView.bounds, to: window)
        let d = window.bounds.maxY - page.maxY
        guard d > 1 else { setState(true); finish(); return }
        let barRect = CGRect(x: 0, y: page.maxY, width: window.bounds.width, height: d)

        // 1. The copy sits exactly over the real bar.
        barHeight = d
        let bar = makeBar(window: window, rect: barRect)
        window.addSubview(bar)
        overlays.append(bar)

        // 2. The page grows underneath, but the Reel is told to keep its current height,
        //    so nothing on screen changes. A quick cross-fade covers any stray frame.
        let blendView = webView.snapshotView(afterScreenUpdates: false)
        if let blendView {
            blendView.frame = page
            blendView.isUserInteractionEnabled = false
            window.insertSubview(blendView, belowSubview: bar)
            overlays.append(blendView)
        }
        let gen = generation
        pin(webView)   // the Reel's pieces stay put while the page grows underneath
        gap(webView, d, animated: false) {
            guard gen == generation else { return }
            setState(true)
            nudge(webView)
            after(settle, gen) {
                fade(blendView)
                // 3. The copy slides away and the Reel grows down with it, on the same curve.
                release(webView, 0)
                animate {
                    bar.frame.origin.y = window.bounds.maxY
                } done: {
                    bar.removeFromSuperview()
                    overlays.removeAll { $0 === bar }
                    finish()
                }
            }
        }
        watchdog(gen)
    }

    // MARK: Closing

    private static func close(_ webView: WKWebView, window: UIWindow, mode: String) {
        let d = barHeight > 1 ? barHeight : window.safeAreaInsets.bottom + 49
        let startRect = CGRect(x: 0, y: window.bounds.maxY, width: window.bounds.width, height: d)
        let bar = barCopy.map { copy -> UIView in
            let v = UIView(frame: startRect)
            v.backgroundColor = .systemBackground
            v.isUserInteractionEnabled = false
            copy.frame = CGRect(origin: .zero, size: startRect.size)
            v.addSubview(copy)
            return v
        } ?? plainBar(startRect)
        window.addSubview(bar)
        overlays.append(bar)

        let gen = generation
        // 1. The copy slides up over the live Reel, and the Reel shrinks up with it.
        release(webView, d)
        animate {
            bar.frame.origin.y = window.bounds.maxY - d
        } done: {
            guard gen == generation else { return }
            // 2. The page shrinks back and the real bar returns, all underneath the copy.
            let blendView = mode == "tap" ? webView.snapshotView(afterScreenUpdates: false) : nil
            if let blendView {
                blendView.frame = webView.convert(webView.bounds, to: window)
                blendView.isUserInteractionEnabled = false
                window.insertSubview(blendView, belowSubview: bar)
                overlays.append(blendView)
            }
            setState(false)
            gap(webView, 0, animated: false)   // the page is now the Reel's height again
            nudge(webView)
            after(settle, gen) {
                // 3. Swap the copy for the real bar (they look the same) and let the Reel go.
                bar.removeFromSuperview()
                overlays.removeAll { $0 === bar }
                fade(blendView)
                if mode == "tap" { letPageClose(webView) }
                finish()
            }
        }
        watchdog(gen, closing: mode == "tap" ? webView : nil)
    }

    // MARK: Pieces

    private static func makeBar(window: UIWindow, rect: CGRect) -> UIView {
        let holder = UIView(frame: rect)
        holder.backgroundColor = .systemBackground
        holder.isUserInteractionEnabled = false
        let copy: UIView
        if let snap = window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero) {
            copy = snap
        } else {
            copy = UIView()
        }
        copy.frame = CGRect(origin: .zero, size: rect.size)
        holder.addSubview(copy)
        // Keep a second copy for closing (a view can only be in one place at a time).
        barCopy = window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
        return holder
    }

    private static func plainBar(_ rect: CGRect) -> UIView {
        let v = UIView(frame: rect)
        v.backgroundColor = .systemBackground
        v.isUserInteractionEnabled = false
        return v
    }

    /// How much room the Reel leaves at the bottom for the white bar (see FilterScript's __keptGap).
    private static func gap(_ webView: WKWebView, _ px: CGFloat, animated: Bool,
                            then: (@MainActor () -> Void)? = nil) {
        let js = "window.__keptGap && window.__keptGap(\(Int(px.rounded())), \(animated))"
        webView.evaluateJavaScript(js) { _, _ in
            Task { @MainActor in then?() }
        }
    }

    /// Holds the Reel's video, caption, buttons and reply bar exactly where they are on screen
    /// while the page changes size underneath (FilterScript's __keptPin).
    private static func pin(_ webView: WKWebView) {
        webView.evaluateJavaScript("window.__keptPin && window.__keptPin()", completionHandler: nil)
    }

    /// Sets the Reel's new height, then lets every piece glide to its new place on the bar's curve.
    private static func release(_ webView: WKWebView, _ px: CGFloat) {
        let n = Int(px.rounded())
        let js = "window.__keptRelease ? window.__keptRelease(\(n)) : (window.__keptGap && window.__keptGap(\(n), true))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func unpin(_ webView: WKWebView) {
        webView.evaluateJavaScript("window.__keptUnpin && window.__keptUnpin()", completionHandler: nil)
    }

    /// Tells the page its size changed, so Instagram re-measures the Reel straight away.
    private static func nudge(_ webView: WKWebView) {
        webView.evaluateJavaScript("window.dispatchEvent(new Event('resize'))", completionHandler: nil)
    }

    /// Lets Instagram carry on with the close you tapped (it was held back until the bar was in place).
    private static func letPageClose(_ webView: WKWebView) {
        webView.evaluateJavaScript("window.__keptFinishClose && window.__keptFinishClose()", completionHandler: nil)
    }

    private static func fade(_ view: UIView?) {
        guard let view else { return }
        UIView.animate(withDuration: blend, delay: 0, options: [.curveEaseOut]) {
            view.alpha = 0
        } completion: { _ in
            view.removeFromSuperview()
            overlays.removeAll { $0 === view }
        }
    }

    private static func animate(_ changes: @escaping () -> Void, done: @escaping () -> Void) {
        // The same easing iOS uses for its own sheets and bars: quick start, gentle stop.
        let animator = UIViewPropertyAnimator(duration: slide,
                                              controlPoint1: CGPoint(x: 0.25, y: 0.1),
                                              controlPoint2: CGPoint(x: 0.25, y: 1))
        animator.addAnimations(changes)
        animator.addCompletion { _ in done() }
        animator.startAnimation()
    }

    private static func after(_ seconds: TimeInterval, _ gen: Int, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard gen == generation else { return }
            work()
        }
    }

    /// However an animation ends, nothing can stay stuck on screen.
    private static func watchdog(_ gen: Int, closing webView: WKWebView? = nil) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((slide + settle + blend + 0.8) * 1_000_000_000))
            guard gen == generation, busy else { return }
            clearOverlays()
            if let wv = lastWebView { unpin(wv); gap(wv, 0, animated: false) }
            if let webView { letPageClose(webView) }
            finish()
        }
    }

    private static func clearOverlays() {
        overlays.forEach { $0.removeFromSuperview() }
        overlays.removeAll()
    }

    private static func finish() {
        busy = false
        guard let next = pending, let wv = lastWebView else { pending = nil; return }
        pending = nil
        if next.on != WebViewStore.shared.fullScreen {
            set(next.on, webView: wv, replyTop: next.reply, mode: next.mode)
        } else if next.mode == "tap" {
            letPageClose(wv)
        }
    }

    private static func setState(_ on: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { WebViewStore.shared.fullScreen = on }
    }
}
