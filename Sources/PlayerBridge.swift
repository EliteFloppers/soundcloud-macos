import Foundation
@preconcurrency import WebKit

/// Snapshot of the soundcloud.com player, as reported by bridge.js.
struct PlayerState: Equatable {
    enum Repeat: String {
        case none, one, all
    }

    var hasTrack = false
    var isPlaying = false
    var title = ""
    var artist = ""
    var artworkURL: URL?
    var position: Double = 0
    var duration: Double = 0
    var isLiked = false
    var isShuffling = false
    var repeatMode = Repeat.none
    var trackURL: URL?
    var artistURL: URL?
    var isQueueVisible = false
    var volume: Double = 1
    var isMuted = false

    init() {}

    init(_ dict: [String: Any]) {
        hasTrack = dict["hasTrack"] as? Bool ?? false
        isPlaying = dict["playing"] as? Bool ?? false
        title = dict["title"] as? String ?? ""
        artist = dict["artist"] as? String ?? ""
        artworkURL = (dict["artwork"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        position = (dict["position"] as? NSNumber)?.doubleValue ?? 0
        duration = (dict["duration"] as? NSNumber)?.doubleValue ?? 0
        isLiked = dict["liked"] as? Bool ?? false
        isShuffling = dict["shuffle"] as? Bool ?? false
        repeatMode = Repeat(rawValue: dict["repeat"] as? String ?? "") ?? .none
        trackURL = (dict["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        artistURL = (dict["artistUrl"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        isQueueVisible = dict["queueVisible"] as? Bool ?? false
        volume = (dict["volume"] as? NSNumber)?.doubleValue ?? 1
        isMuted = dict["muted"] as? Bool ?? false
    }
}

/// Injects bridge.js, receives player state from the page and sends commands back.
@MainActor
final class PlayerBridge: NSObject, WKScriptMessageHandler {
    private static let messageName = "scd"

    weak var webView: WKWebView?
    private(set) var state = PlayerState()
    private var observers: [(PlayerState) -> Void] = []
    private let debug = ProcessInfo.processInfo.environment["SCD_DEBUG"] != nil

    func install(into controller: WKUserContentController) {
        guard let url = Bundle.main.url(forResource: "bridge", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("SoundCloud: bridge.js is missing from the app bundle")
            return
        }
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(self, name: Self.messageName)
    }

    func observe(_ block: @escaping (PlayerState) -> Void) {
        observers.append(block)
        block(state)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Popups share the configuration; only the main window drives the player.
        guard message.webView === webView, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any], body["type"] as? String == "state",
              let dict = body["state"] as? [String: Any] else { return }
        let newState = PlayerState(dict)
        if debug, let data = try? JSONSerialization.data(withJSONObject: dict),
           let json = String(data: data, encoding: .utf8) {
            FileHandle.standardError.write(Data("[scd] state \(json)\n".utf8))
        }
        guard newState != state else { return }
        state = newState
        observers.forEach { $0(newState) }
    }

    // MARK: Commands

    func togglePlayPause() { call("toggle()") }
    func play() { call("play()") }
    func pause() { call("pause()") }
    func next() { call("next()") }
    func previous() { call("previous()") }
    func toggleLike() { call("like()") }
    func toggleShuffle() { call("shuffle()") }
    func cycleRepeat() { call("repeat()") }
    func seek(to seconds: Double) { call("seek(\(seconds))") }
    func toggleQueue() { call("toggleQueue()") }
    func setVolume(_ value: Double) { call("setVolume(\(value))") }
    func toggleMute() { call("toggleMute()") }
    func navigate(to path: String) { call("navigate(\(Self.literal(path)))") }
    func search(_ query: String) { call("search(\(Self.literal(query)))") }

    func debugDump() {
        call("debugDump()") { result in
            FileHandle.standardError.write(Data("[scd] dump \(result as? String ?? "nil")\n".utf8))
        }
    }

    func debugQuery(_ selector: String) {
        call("debugQuery(\(Self.literal(selector)))") { result in
            FileHandle.standardError.write(Data("[scd] query \(result as? String ?? "nil")\n".utf8))
        }
    }

    /// A JavaScript string literal.
    private static func literal(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text), let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return json
    }

    private func call(_ expression: String, completion: ((Any?) -> Void)? = nil) {
        webView?.evaluateJavaScript("window.__scd ? window.__scd.\(expression) : null") { result, error in
            if let error, ProcessInfo.processInfo.environment["SCD_DEBUG"] != nil {
                FileHandle.standardError.write(Data("[scd] \(expression) failed: \(error)\n".utf8))
            }
            completion?(result)
        }
    }
}
