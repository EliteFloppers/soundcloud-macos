import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let bridge = PlayerBridge()
    private var windowController: MainWindowController!
    private var nowPlaying: NowPlayingController!
    private var statusItem: StatusItemController!
    private var pendingURLs: [URL] = []
    private let debug = ProcessInfo.processInfo.environment["SCD_DEBUG"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(target: self)
        windowController = MainWindowController(bridge: bridge)
        nowPlaying = NowPlayingController(bridge: bridge)
        statusItem = StatusItemController(bridge: bridge, target: self)

        // Launched by opening a soundcloud.com link: start right on that page.
        if let first = pendingURLs.first(where: { Links.isWeb($0) && Links.isInApp($0) }) {
            windowController.webView.load(URLRequest(url: first))
            pendingURLs.removeAll { $0 == first }
        } else {
            windowController.loadInitialPage()
        }
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        pendingURLs.forEach(handle)
        pendingURLs = []
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.saveSession()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow(nil)
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        PlayerMenu.addItems(to: menu, state: bridge.state, target: self)
        return menu
    }

    // MARK: URLs (soundcloud.com links and scd:// commands)

    func application(_ application: NSApplication, open urls: [URL]) {
        guard windowController != nil else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        urls.forEach(handle)
    }

    /// scd://play-pause, scd://next, scd://previous, scd://like, scd://show,
    /// scd://open/<path> — handy for Shortcuts, Raycast or Alfred.
    private func handle(_ url: URL) {
        if url.scheme == "scd" {
            switch url.host ?? "" {
            case "play-pause", "toggle": bridge.togglePlayPause()
            case "play": bridge.play()
            case "pause": bridge.pause()
            case "next": bridge.next()
            case "previous", "prev": bridge.previous()
            case "like": bridge.toggleLike()
            case "queue": bridge.toggleQueue()
            case "mute": bridge.toggleMute()
            case "volume":
                // scd://volume/40 — percent
                if let percent = Double(url.lastPathComponent) {
                    bridge.setVolume(min(100, max(0, percent)) / 100)
                }
            case "search":
                showMainWindow(nil)
                if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "q" })?.value {
                    windowController.model.search(query)
                }
            case "show": showMainWindow(nil)
            case "open":
                showMainWindow(nil)
                var path = url.path.isEmpty ? "/" : url.path
                if let query = url.query { path += "?" + query }
                windowController.navigate(toPath: path)
            case "debug-dump" where debug: bridge.debugDump()
            case "debug-library" where debug: bridge.loadLibrary(withShapes: true)
            case "debug-query" where debug:
                // scd://debug-query?s=<css selector>
                let selector = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "s" }?.value ?? "body"
                bridge.debugQuery(selector)
            default: break
            }
            return
        }
        if Links.isWeb(url), Links.isInApp(url) {
            showMainWindow(nil)
            windowController.open(url)
        }
    }

    // MARK: Window

    @objc func showMainWindow(_ sender: Any?) {
        windowController.showWindow(nil)
        windowController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: "Неофициальный клиент soundcloud.com для macOS.\nМедиаклавиши, «Исполняется» и мини-плеер в строке меню.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func toggleStatusItem(_ sender: Any?) {
        statusItem.isVisible.toggle()
    }

    // MARK: Player

    @objc func togglePlayPause(_ sender: Any?) { bridge.togglePlayPause() }
    @objc func nextTrack(_ sender: Any?) { bridge.next() }
    @objc func previousTrack(_ sender: Any?) { bridge.previous() }
    @objc func toggleLike(_ sender: Any?) { bridge.toggleLike() }
    @objc func toggleShuffle(_ sender: Any?) { bridge.toggleShuffle() }
    @objc func cycleRepeat(_ sender: Any?) { bridge.cycleRepeat() }

    @objc func showCurrentTrack(_ sender: Any?) {
        guard let url = bridge.state.trackURL else { return }
        showMainWindow(nil)
        windowController.open(url)
    }

    @objc func copyTrackLink(_ sender: Any?) {
        guard let url = bridge.state.trackURL else { return }
        copyToPasteboard(url)
    }

    // MARK: Navigation

    @objc func goBack(_ sender: Any?) { windowController.goBack() }
    @objc func goForward(_ sender: Any?) { windowController.goForward() }
    @objc func reloadPage(_ sender: Any?) { windowController.reload() }

    @objc func goToSection(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        showMainWindow(nil)
        windowController.navigate(toPath: path)
    }

    @objc func focusSearch(_ sender: Any?) {
        showMainWindow(nil)
        windowController.model.focusSearch()
    }

    @objc func openLink(_ sender: Any?) {
        showMainWindow(nil)
        let alert = NSAlert()
        alert.messageText = "Открыть ссылку SoundCloud"
        alert.informativeText = "Вставьте ссылку на трек, плейлист или профиль."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "https://soundcloud.com/…"
        if let clip = NSPasteboard.general.string(forType: .string), Links.parseUserInput(clip) != nil {
            field.stringValue = clip.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        alert.accessoryView = field
        alert.addButton(withTitle: "Открыть")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        windowController.present(alert) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            if let url = Links.parseUserInput(field.stringValue) {
                self?.windowController.open(url)
            } else {
                NSSound.beep()
            }
        }
    }

    @objc func copyPageLink(_ sender: Any?) {
        guard let url = windowController.webView.url, Links.isWeb(url) else { return }
        copyToPasteboard(url)
    }

    @objc func openInBrowser(_ sender: Any?) {
        guard let url = windowController.webView.url, Links.isWeb(url) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func openHelp(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://help.soundcloud.com/")!)
    }

    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) { windowController.zoom(by: 1.1) }
    @objc func zoomOut(_ sender: Any?) { windowController.zoom(by: 1 / 1.1) }
    @objc func actualSize(_ sender: Any?) { windowController.resetZoom() }

    private func copyToPasteboard(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.absoluteString, forType: .string)
    }

    // MARK: Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = bridge.state
        switch item.action {
        case #selector(togglePlayPause(_:)):
            item.title = state.isPlaying ? "Пауза" : "Воспроизвести"
            return true
        case #selector(nextTrack(_:)), #selector(previousTrack(_:)),
             #selector(showCurrentTrack(_:)), #selector(copyTrackLink(_:)):
            return state.hasTrack
        case #selector(toggleLike(_:)):
            item.state = state.isLiked ? .on : .off
            return state.hasTrack
        case #selector(toggleShuffle(_:)):
            item.state = state.isShuffling ? .on : .off
            return state.hasTrack
        case #selector(cycleRepeat(_:)):
            switch state.repeatMode {
            case .none: item.title = "Повтор: выкл."
            case .all: item.title = "Повтор: все"
            case .one: item.title = "Повтор: один трек"
            }
            item.state = state.repeatMode == .none ? .off : .on
            return state.hasTrack
        case #selector(goBack(_:)):
            return windowController?.webView.canGoBack ?? false
        case #selector(goForward(_:)):
            return windowController?.webView.canGoForward ?? false
        case #selector(toggleStatusItem(_:)):
            item.state = statusItem?.isVisible == true ? .on : .off
            return true
        default:
            return true
        }
    }
}
