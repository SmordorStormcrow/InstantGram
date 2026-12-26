import UIKit
import WebKit
import ObjectiveC

/// Removes the bar web pages show above the keyboard (the arrows and \u{2713} Done button),
/// so Kept's chats look like an app instead of a website.
enum KeyboardBar {
    @MainActor
    static func hide(in webView: WKWebView) {
        guard let content = webView.scrollView.subviews.first(where: {
            String(describing: type(of: $0)).hasPrefix("WKContent")
        }) else { return }

        // No shortcut buttons (undo, paste and so on) above the keyboard either.
        content.inputAssistantItem.leadingBarButtonGroups = []
        content.inputAssistantItem.trailingBarButtonGroups = []

        let base: AnyClass = type(of: content)
        let name = "KeptNoBar_" + NSStringFromClass(base)
        var noBarClass: AnyClass? = NSClassFromString(name)
        if noBarClass == nil {
            guard let made = objc_allocateClassPair(base, name, 0),
                  let method = class_getInstanceMethod(UIView.self, #selector(getter: UIResponder.inputAccessoryView))
            else { return }
            let noBar: @convention(block) (AnyObject) -> UIView? = { _ in nil }
            class_addMethod(made, #selector(getter: UIResponder.inputAccessoryView),
                            imp_implementationWithBlock(noBar), method_getTypeEncoding(method))
            objc_registerClassPair(made)
            noBarClass = made
        }
        if let noBarClass { object_setClass(content, noBarClass) }
    }
}
