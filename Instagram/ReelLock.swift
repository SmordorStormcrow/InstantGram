import UIKit
import WebKit

/// While a Reel is open, nothing in the page can scroll: not the page itself, and not
/// Instagram's full-height Reel viewer. This works at the iPhone level, below the website,
/// so Instagram can't get around it. Smaller scrolling areas (like comments) are left alone.
@MainActor
final class ReelLock {
    private weak var webView: WKWebView?
    private var loop: Task<Void, Never>?
    private var locked = NSHashTable<UIScrollView>.weakObjects()
    private let blocker = VerticalSwipeBlocker()
    private(set) var isOn = false

    init(webView: WKWebView) {
        self.webView = webView
        blocker.isEnabled = false
        webView.addGestureRecognizer(blocker)
    }

    func set(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        loop?.cancel()
        loop = nil
        blocker.isEnabled = on
        if on {
            apply()
            // Instagram creates its scrolling areas on the fly, so keep checking while the Reel is open.
            // Runs on the main thread the whole time. It holds on to the lock only until
            // the Reel closes, when set(false) cancels it.
            loop = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if Task.isCancelled || !isOn { return }
                    apply()
                }
            }
        } else {
            restore()
        }
    }

    private func apply() {
        guard let webView else { return }
        let main = webView.scrollView
        main.isScrollEnabled = false
        main.bounces = false
        webView.backgroundColor = .black
        main.backgroundColor = .black
        // Black edges came from the page being slightly zoomed or pushed sideways
        // (e.g. by a double-tap to like). Snap it back to normal size.
        if main.zoomScale != 1 { main.setZoomScale(1, animated: false) }
        main.minimumZoomScale = 1
        main.maximumZoomScale = 1
        if main.contentOffset.x != 0 { main.contentOffset.x = 0 }
        main.alwaysBounceVertical = false
        main.alwaysBounceHorizontal = false
        let minHeight = webView.bounds.height * 0.75
        lockScrollViews(in: main, minHeight: minHeight, main: main)
    }

    private func lockScrollViews(in view: UIView, minHeight: CGFloat, main: UIScrollView) {
        for sub in view.subviews {
            if let sv = sub as? UIScrollView, sv !== main, sv.bounds.height >= minHeight, sv.isScrollEnabled {
                sv.isScrollEnabled = false
                sv.bounces = false
                locked.add(sv)
            }
            lockScrollViews(in: sub, minHeight: minHeight, main: main)
        }
    }

    private func restore() {
        if let main = webView?.scrollView {
            webView?.backgroundColor = .systemBackground
            main.backgroundColor = .systemBackground
            main.isScrollEnabled = true
            main.maximumZoomScale = 1
            main.bounces = !(webView?.url?.path.hasPrefix("/reel/") ?? false)
        }
        for sv in locked.allObjects {
            sv.isScrollEnabled = true
            sv.bounces = true
        }
        locked.removeAllObjects()
    }
}

/// While a Reel is open, this catches every up or down swipe before anything in the page can
/// use it: every other swipe on the page has to wait for it to give up, and it never gives up on
/// a vertical swipe. Taps and sideways swipes (photo carousels) pass straight through.
final class VerticalSwipeBlocker: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    init() {
        super.init(target: nil, action: nil)
        delegate = self
        cancelsTouchesInView = true
        maximumNumberOfTouches = 1
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let v = velocity(in: view)
        let t = translation(in: view)
        return abs(v.y) + abs(t.y) >= abs(v.x) + abs(t.x)   // vertical: block it
    }

    // Every other swipe on the page (the Reel viewer, the page itself) waits for this one to fail.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}
