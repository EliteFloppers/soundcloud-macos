import AppKit
@preconcurrency import WebKit

private extension NSToolbarItem.Identifier {
    static let back = NSToolbarItem.Identifier("back")
    static let forward = NSToolbarItem.Identifier("forward")
    static let reload = NSToolbarItem.Identifier("reload")
}

private enum Defaults {
    static let lastURL = "lastURL"
    static let pageZoom = "pageZoom"
}

/// The main window: soundcloud.com in a WKWebView with a persistent session.
@MainActor
final class MainWindowController: WebWindowController, NSWindowDelegate, NSToolbarDelegate,
    WKNavigationDelegate, WKDownloadDelegate {
    let webView: WKWebView
    private let bridge: PlayerBridge
    private var observations: [NSKeyValueObservation] = []
    private var toolbarItems: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
    private var popups: [PopupWindowController] = []
    private var downloads: [ObjectIdentifier: URL] = [:]

    init(bridge: PlayerBridge) {
        self.bridge = bridge

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.applicationNameForUserAgent = Links.safariUserAgentSuffix
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        if #available(macOS 12.3, *) {
            config.preferences.isElementFullscreenEnabled = true
        }
        bridge.install(into: config.userContentController)

        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        let zoom = UserDefaults.standard.double(forKey: Defaults.pageZoom)
        if zoom > 0 { webView.pageZoom = zoom }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "SoundCloud"
        window.minSize = NSSize(width: 900, height: 600)
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentView = webView
        if !window.setFrameUsingName("MainWindow") { window.center() }
        window.setFrameAutosaveName("MainWindow")

        super.init(window: window)
        host = self
        window.delegate = self
        bridge.webView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        setupToolbar(for: window)
        observeWebView()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Session

    func loadInitialPage() {
        let saved = UserDefaults.standard.string(forKey: Defaults.lastURL).flatMap(URL.init(string:))
        let url = saved.flatMap { Links.isMainSite($0) ? $0 : nil } ?? Links.home
        webView.load(URLRequest(url: url))
    }

    func saveSession() {
        if let url = webView.url, Links.isMainSite(url) {
            UserDefaults.standard.set(url.absoluteString, forKey: Defaults.lastURL)
        }
    }

    // MARK: Navigation

    /// Opens a SoundCloud URL, keeping playback going whenever the app is already loaded.
    func open(_ url: URL) {
        if Links.isShortLink(url) {
            resolveShortLink(url)
            return
        }
        guard Links.isInApp(url) else {
            NSWorkspace.shared.open(url)
            return
        }
        if Links.isMainSite(url), let current = webView.url, Links.isMainSite(current), !webView.isLoading {
            bridge.navigate(to: Links.appPath(url))
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    func navigate(toPath path: String) {
        open(URL(string: path, relativeTo: Links.home)?.absoluteURL ?? Links.home)
    }

    /// on.soundcloud.com links redirect to the real page; follow the redirect
    /// ourselves so we can switch pages without reloading the player.
    private func resolveShortLink(_ url: URL) {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            let final = response?.url
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let final, !Links.isShortLink(final) {
                        self.open(final)
                    } else {
                        self.webView.load(URLRequest(url: url))
                    }
                }
            }
        }.resume()
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reloadOrStop() {
        if webView.isLoading { webView.stopLoading() } else { webView.reload() }
    }

    func reload() {
        if let url = webView.url, Links.isWeb(url) {
            webView.reload()
        } else {
            webView.load(URLRequest(url: Links.home))
        }
    }

    // MARK: Zoom

    func zoom(by factor: CGFloat) { setZoom(webView.pageZoom * factor) }
    func resetZoom() { setZoom(1) }

    private func setZoom(_ value: CGFloat) {
        webView.pageZoom = min(3, max(0.5, value))
        UserDefaults.standard.set(Double(webView.pageZoom), forKey: Defaults.pageZoom)
    }

    // MARK: Popups

    func openWindow(configuration: WKWebViewConfiguration, navigationAction: WKNavigationAction,
                    features: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, Links.isWeb(url) {
            if Links.isMediaCDN(url) {
                webView.startDownload(using: navigationAction.request) { [weak self] download in
                    download.delegate = self
                }
                return nil
            }
            if Links.isMainSite(url) || Links.isShortLink(url) {
                open(url)
                return nil
            }
            if !Links.isAuth(url) {
                NSWorkspace.shared.open(url)
                return nil
            }
        }
        // A blank or sign-in popup: give it a real window so window.opener keeps working.
        let popup = PopupWindowController(configuration: configuration, features: features, parent: window)
        popup.host = self
        popup.onClose = { [weak self, weak popup] in
            self?.popups.removeAll { $0 === popup }
        }
        popups.append(popup)
        popup.showWindow(nil)
        return popup.webView
    }

    // MARK: NSWindowDelegate

    /// Closing the window hides it; music keeps playing, like Apple Music.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    // MARK: Toolbar

    private func setupToolbar(for window: NSWindow) {
        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.back, .forward, .reload]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = true
        item.target = self
        item.autovalidates = false
        switch id {
        case .back:
            configure(item, label: "Назад", symbol: "chevron.left", action: #selector(toolbarBack))
        case .forward:
            configure(item, label: "Вперёд", symbol: "chevron.right", action: #selector(toolbarForward))
        case .reload:
            configure(item, label: "Обновить", symbol: "arrow.clockwise", action: #selector(toolbarReload))
        default:
            return nil
        }
        toolbarItems[id] = item
        updateToolbar()
        return item
    }

    private func configure(_ item: NSToolbarItem, label: String, symbol: String, action: Selector) {
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.action = action
    }

    @objc private func toolbarBack() { goBack() }
    @objc private func toolbarForward() { goForward() }
    @objc private func toolbarReload() { reloadOrStop() }

    private func updateToolbar() {
        toolbarItems[.back]?.isEnabled = webView.canGoBack
        toolbarItems[.forward]?.isEnabled = webView.canGoForward
        if let reload = toolbarItems[.reload] {
            let loading = webView.isLoading
            reload.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise",
                                   accessibilityDescription: loading ? "Остановить" : "Обновить")
            reload.toolTip = loading ? "Остановить" : "Обновить"
        }
    }

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    let title = webView.title ?? ""
                    self?.window?.title = title.isEmpty ? "SoundCloud" : title
                }
            },
            webView.observe(\.canGoBack) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateToolbar() }
            },
            webView.observe(\.canGoForward) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateToolbar() }
            },
            webView.observe(\.isLoading) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateToolbar() }
            },
        ]
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
        if navigationAction.shouldPerformDownload { return decisionHandler(.download) }
        if Links.isInternal(url) { return decisionHandler(.allow) }
        if !Links.isWeb(url) {
            // mailto:, itms-apps:, etc.
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false
        if isMainFrame, navigationAction.navigationType == .linkActivated {
            if Links.isMediaCDN(url) { return decisionHandler(.download) }
            if !Links.isInApp(url) {
                NSWorkspace.shared.open(url)
                return decisionHandler(.cancel)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        if navigationResponse.isForMainFrame,
           !navigationResponse.canShowMIMEType || disposition.hasPrefix("attachment") {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showLoadError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showLoadError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }

    private func showLoadError(_ error: Error) {
        let error = error as NSError
        // Cancelled loads and "frame load interrupted" (a navigation that became a download).
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) {
            return
        }
        let failed = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? Links.home
        let retry = Links.isInApp(failed) ? failed : Links.home
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font: 15px -apple-system, sans-serif; color: #333; background: #f2f2f2; margin: 0;
               height: 100vh; display: flex; align-items: center; justify-content: center; text-align: center; }
        h1 { font-size: 22px; margin: 0 0 8px; } p { color: #666; margin: 0 0 24px; }
        a { background: #f50; color: #fff; text-decoration: none; padding: 10px 22px; border-radius: 4px; font-weight: 600; }
        @media (prefers-color-scheme: dark) { body { background: #1e1e1e; color: #eee; } p { color: #aaa; } }
        </style></head><body><div>
        <h1>Не удалось открыть SoundCloud</h1>
        <p>\(escapeHTML(error.localizedDescription))</p>
        <a href="\(escapeHTML(retry.absoluteString))">Повторить</a>
        </div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let destination = uniqueURL(in: folder, for: suggestedFilename)
        downloads[ObjectIdentifier(download)] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Bounces the Downloads stack in the Dock.
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: url.path)
        NSApp.requestUserAttention(.informationalRequest)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        let alert = NSAlert()
        alert.messageText = "Не удалось скачать файл"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        present(alert) { _ in }
    }

    private func uniqueURL(in folder: URL, for filename: String) -> URL {
        let name = filename.isEmpty ? "download" : filename
        var url = folder.appendingPathComponent(name)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: url.path) {
            index += 1
            let candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            url = folder.appendingPathComponent(candidate)
        }
        return url
    }
}
