import AppKit
@preconcurrency import WebKit

/// Shared WKUIDelegate behaviour for the main window and sign-in popups:
/// JavaScript dialogs, file pickers (uploads) and window.open().
@MainActor
class WebWindowController: NSWindowController, WKUIDelegate {
    /// Owner of popups opened from this window.
    weak var host: MainWindowController?

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        host?.openWindow(configuration: configuration, navigationAction: navigationAction, features: windowFeatures)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        if let window, window.isVisible {
            panel.beginSheetModal(for: window) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = makeAlert(message, frame: frame)
        alert.addButton(withTitle: "OK")
        present(alert) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = makeAlert(message, frame: frame)
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Отмена")
        present(alert) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = makeAlert(prompt, frame: frame)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        present(alert) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    private func makeAlert(_ message: String, frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host.isEmpty ? "SoundCloud" : frame.securityOrigin.host
        alert.informativeText = message
        return alert
    }

    func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }
}

/// A real child window for window.open() — needed by Google / Apple / Facebook sign-in,
/// which report back to the opener page and then close themselves.
@MainActor
final class PopupWindowController: WebWindowController, NSWindowDelegate {
    let webView: WKWebView
    var onClose: (() -> Void)?

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, parent: NSWindow?) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        let width = CGFloat(features.width?.doubleValue ?? 520)
        let height = CGFloat(features.height?.doubleValue ?? 680)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        if let parent {
            let p = parent.frame
            window.setFrameOrigin(NSPoint(x: p.midX - width / 2, y: p.midY - height / 2))
        } else {
            window.center()
        }
        super.init(window: window)
        window.delegate = self
        webView.uiDelegate = self
        titleObservation = webView.observe(\.title, options: [.initial, .new]) { [weak window] webView, _ in
            window?.title = webView.title?.isEmpty == false ? webView.title! : "Вход"
        }
    }

    private var titleObservation: NSKeyValueObservation?

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func webViewDidClose(_ webView: WKWebView) {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        titleObservation = nil
        onClose?()
    }
}
