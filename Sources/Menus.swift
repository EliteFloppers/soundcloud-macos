import AppKit

/// The menu bar at the top of the screen.
@MainActor
enum MainMenu {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        // SoundCloud
        let app = submenu(in: main, title: "SoundCloud")
        app.addItem(item("О программе SoundCloud", #selector(AppDelegate.showAbout(_:)), target: target))
        app.addItem(.separator())
        app.addItem(item("Настройки SoundCloud…", #selector(AppDelegate.goToSection(_:)), ",", target: target, path: "/settings"))
        app.addItem(item("Мини-плеер в строке меню", #selector(AppDelegate.toggleStatusItem(_:)), target: target))
        app.addItem(.separator())
        let services = NSMenu()
        app.addItem(withTitle: "Службы", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(item("Скрыть SoundCloud", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Скрыть остальные", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Показать все", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("Завершить SoundCloud", #selector(NSApplication.terminate(_:)), "q"))

        // File
        let file = submenu(in: main, title: "Файл")
        file.addItem(item("Открыть ссылку…", #selector(AppDelegate.openLink(_:)), "o", target: target))
        file.addItem(item("Скопировать ссылку на страницу", #selector(AppDelegate.copyPageLink(_:)), "c", [.command, .shift], target: target))
        file.addItem(item("Открыть в браузере", #selector(AppDelegate.openInBrowser(_:)), "o", [.command, .shift], target: target))
        file.addItem(.separator())
        file.addItem(item("Закрыть окно", #selector(NSWindow.performClose(_:)), "w"))

        // Edit — required for copy/paste in the search box and forms.
        let edit = submenu(in: main, title: "Правка")
        edit.addItem(item("Отменить", Selector(("undo:")), "z"))
        edit.addItem(item("Повторить", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Вырезать", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Скопировать", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Вставить", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Вставить и согласовать стиль", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]))
        edit.addItem(item("Удалить", #selector(NSText.delete(_:))))
        edit.addItem(item("Выделить все", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        edit.addItem(item("Поиск", #selector(AppDelegate.focusSearch(_:)), "f", target: target))

        // View
        let view = submenu(in: main, title: "Вид")
        view.addItem(item("Обновить страницу", #selector(AppDelegate.reloadPage(_:)), "r", target: target))
        view.addItem(.separator())
        view.addItem(item("Увеличить", #selector(AppDelegate.zoomIn(_:)), "+", target: target))
        view.addItem(item("Уменьшить", #selector(AppDelegate.zoomOut(_:)), "-", target: target))
        view.addItem(item("Реальный размер", #selector(AppDelegate.actualSize(_:)), "0", target: target))
        view.addItem(.separator())
        view.addItem(item("Полноэкранный режим", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))

        // Go
        let go = submenu(in: main, title: "Переход")
        go.addItem(item("Назад", #selector(AppDelegate.goBack(_:)), "[", target: target))
        go.addItem(item("Вперёд", #selector(AppDelegate.goForward(_:)), "]", target: target))
        go.addItem(.separator())
        let sections: [(String, String, String)] = [
            ("Главная", "/discover", "1"),
            ("Лента", "/feed", "2"),
            ("Библиотека", "/you/library", "3"),
            ("Лайки", "/you/likes", "4"),
            ("Плейлисты", "/you/sets", "5"),
            ("Альбомы", "/you/albums", "6"),
            ("Подписки", "/you/following", "7"),
            ("История прослушивания", "/you/history", "8"),
        ]
        for (title, path, key) in sections {
            go.addItem(item(title, #selector(AppDelegate.goToSection(_:)), key, target: target, path: path))
        }
        go.addItem(.separator())
        go.addItem(item("Уведомления", #selector(AppDelegate.goToSection(_:)), target: target, path: "/notifications"))
        go.addItem(item("Сообщения", #selector(AppDelegate.goToSection(_:)), target: target, path: "/messages"))
        go.addItem(item("Загрузить трек", #selector(AppDelegate.goToSection(_:)), "u", target: target, path: "/upload"))
        go.addItem(.separator())
        go.addItem(item("Текущий трек", #selector(AppDelegate.showCurrentTrack(_:)), "j", target: target))

        // Controls
        let controls = submenu(in: main, title: "Управление")
        PlayerMenu.addControls(to: controls, target: target, withShortcuts: true)
        controls.addItem(.separator())
        controls.addItem(item("Скопировать ссылку на трек", #selector(AppDelegate.copyTrackLink(_:)), "c", [.command, .option], target: target))

        // Window
        let window = submenu(in: main, title: "Окно")
        window.addItem(item("Свернуть", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Изменить масштаб", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("SoundCloud", #selector(AppDelegate.showMainWindow(_:)), "1", [.command, .option], target: target))
        window.addItem(.separator())
        window.addItem(item("Все окна — на передний план", #selector(NSApplication.arrangeInFront(_:))))
        NSApp.windowsMenu = window

        // Help
        let help = submenu(in: main, title: "Справка")
        help.addItem(item("Справка SoundCloud", #selector(AppDelegate.openHelp(_:)), target: target))
        NSApp.helpMenu = help

        return main
    }

    private static func submenu(in main: NSMenu, title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    static func item(_ title: String, _ action: Selector?, _ key: String = "",
                     _ modifiers: NSEvent.ModifierFlags = .command,
                     target: AnyObject? = nil, path: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        item.representedObject = path
        return item
    }
}

/// Player controls shared by the Controls menu, the Dock menu and the menu bar mini player.
@MainActor
enum PlayerMenu {
    static func addItems(to menu: NSMenu, state: PlayerState, target: AppDelegate) {
        if state.hasTrack {
            let title = NSMenuItem(title: truncated(state.title), action: #selector(AppDelegate.showCurrentTrack(_:)), keyEquivalent: "")
            title.target = target
            title.toolTip = state.title
            menu.addItem(title)
            if !state.artist.isEmpty {
                let artist = NSMenuItem(title: truncated(state.artist), action: nil, keyEquivalent: "")
                artist.isEnabled = false
                menu.addItem(artist)
            }
            menu.addItem(.separator())
        }
        addControls(to: menu, target: target, withShortcuts: false)
    }

    static func addControls(to menu: NSMenu, target: AppDelegate, withShortcuts: Bool) {
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let items: [(String, Selector, String, NSEvent.ModifierFlags)] = [
            ("Воспроизвести", #selector(AppDelegate.togglePlayPause(_:)), "p", .command),
            ("Следующий трек", #selector(AppDelegate.nextTrack(_:)), right, [.command, .option]),
            ("Предыдущий трек", #selector(AppDelegate.previousTrack(_:)), left, [.command, .option]),
            ("Нравится", #selector(AppDelegate.toggleLike(_:)), "l", .command),
            ("Перемешать", #selector(AppDelegate.toggleShuffle(_:)), "", .command),
            ("Повтор", #selector(AppDelegate.cycleRepeat(_:)), "", .command),
        ]
        for (title, action, key, modifiers) in items {
            menu.addItem(MainMenu.item(title, action, withShortcuts ? key : "", modifiers, target: target))
        }
    }

    private static func truncated(_ text: String, limit: Int = 60) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }
}

/// Mini player in the menu bar.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private static let defaultsKey = "showStatusItem"
    private let bridge: PlayerBridge
    private weak var target: AppDelegate?
    private var item: NSStatusItem?
    private var shownPlaying: Bool?

    var isVisible: Bool {
        get { item != nil }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            newValue ? install() : remove()
        }
    }

    init(bridge: PlayerBridge, target: AppDelegate) {
        self.bridge = bridge
        self.target = target
        super.init()
        UserDefaults.standard.register(defaults: [Self.defaultsKey: true])
        if UserDefaults.standard.bool(forKey: Self.defaultsKey) { install() }
        bridge.observe { [weak self] state in self?.refresh(state) }
    }

    private func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        shownPlaying = nil
        refresh(bridge.state)
    }

    private func remove() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }

    private func refresh(_ state: PlayerState) {
        guard let button = item?.button else { return }
        button.toolTip = state.hasTrack ? [state.title, state.artist].filter { !$0.isEmpty }.joined(separator: " — ") : "SoundCloud"
        guard shownPlaying != state.isPlaying else { return }
        shownPlaying = state.isPlaying
        let image = NSImage(systemSymbolName: state.isPlaying ? "waveform" : "cloud.fill", accessibilityDescription: "SoundCloud")
        image?.isTemplate = true
        button.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let target else { return }
        menu.removeAllItems()
        PlayerMenu.addItems(to: menu, state: bridge.state, target: target)
        menu.addItem(.separator())
        menu.addItem(MainMenu.item("Открыть SoundCloud", #selector(AppDelegate.showMainWindow(_:)), target: target))
        menu.addItem(MainMenu.item("Завершить", #selector(NSApplication.terminate(_:))))
    }
}
