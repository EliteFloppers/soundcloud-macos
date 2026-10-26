import AppKit
import SwiftUI

/// Colours of the Spotify-style shell, with SoundCloud orange as the accent.
enum Palette {
    static let accent = Color(red: 1, green: 0.333, blue: 0)          // #FF5500
    static let accentHover = Color(red: 1, green: 0.478, blue: 0.2)   // #FF7A33
    static let background = Color.black
    static let panel = Color(white: 0.071)                            // #121212
    static let elevated = Color(white: 0.122)                         // #1F1F1F
    static let hover = Color(white: 0.165)                            // #2A2A2A
    static let text = Color.white
    static let subtext = Color(white: 0.702)                          // #B3B3B3
    static let track = Color(white: 0.302)                            // #4D4D4D
}

/// State shared by the native sidebar, top bar and player bar.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var player = PlayerState()
    @Published private(set) var positionDate = Date()
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var currentPath = "/" {
        didSet { if currentPath != oldValue { refreshLibrary(minimumInterval: 30) } }
    }
    /// Bumped to move keyboard focus into the search field.
    @Published private(set) var searchFocusRequest = 0
    /// The user's playlists, albums and liked sets for the sidebar.
    @Published private(set) var playlists: [LibraryPlaylist] = []

    private let bridge: PlayerBridge
    private var lastLibraryRefresh = Date.distantPast
    private var libraryTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    /// Set by the window controller: opens a path inside the web app.
    var onNavigate: (String) -> Void = { _ in }
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    var onOpenURL: (URL) -> Void = { _ in }

    init(bridge: PlayerBridge) {
        self.bridge = bridge
        bridge.observe { [weak self] state in
            self?.player = state
            self?.positionDate = Date()
        }
        bridge.observeLibrary { [weak self] items in self?.playlists = items }
        // Pick up playlists created or liked elsewhere: on activation and every few minutes.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLibrary(minimumInterval: 60) }
        }
        libraryTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLibrary() }
        }
    }

    /// Asks the page for the library unless it was fetched less than `minimumInterval` seconds ago.
    func refreshLibrary(minimumInterval: TimeInterval = 0) {
        guard Date().timeIntervalSince(lastLibraryRefresh) >= minimumInterval else { return }
        lastLibraryRefresh = Date()
        bridge.loadLibrary()
    }

    /// Playhead extrapolated between the once-a-second updates from the page.
    func position(at date: Date) -> Double {
        guard player.isPlaying else { return player.position }
        let position = player.position + date.timeIntervalSince(positionDate)
        return player.duration > 0 ? min(position, player.duration) : position
    }

    func isCurrent(_ path: String) -> Bool {
        currentPath == path || currentPath.hasPrefix(path + "/")
    }

    // MARK: Player

    func togglePlayPause() { bridge.togglePlayPause() }
    func next() { bridge.next() }
    func previous() { bridge.previous() }
    func toggleLike() { bridge.toggleLike() }
    func toggleShuffle() { bridge.toggleShuffle() }
    func cycleRepeat() { bridge.cycleRepeat() }
    func toggleQueue() { bridge.toggleQueue() }

    func seek(toFraction fraction: Double) {
        guard player.duration > 0 else { return }
        let seconds = fraction * player.duration
        bridge.seek(to: seconds)
        player.position = seconds
        positionDate = Date()
    }

    func setVolume(_ value: Double) {
        bridge.setVolume(value)
        player.volume = value
        player.isMuted = false
    }

    func toggleMute() {
        bridge.toggleMute()
        player.isMuted.toggle()
    }

    // MARK: Navigation

    func navigate(_ path: String) { onNavigate(path) }
    func goBack() { onBack() }
    func goForward() { onForward() }
    func focusSearch() { searchFocusRequest += 1 }

    func search(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        bridge.search(query)
    }

    func showCurrentTrack() {
        if let url = player.trackURL { onOpenURL(url) }
    }

    func showArtist() {
        if let url = player.artistURL { onOpenURL(url) }
    }
}
