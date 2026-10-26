// Offline test of Resources/bridge.js against Tests/fixture.html in a real WKWebView.
//   swift Tests/BridgeTest.swift .
import AppKit
import WebKit

final class Collector: NSObject, WKScriptMessageHandler {
    var states: [[String: Any]] = []
    var libraries: [[String: Any]] = []
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let body = m.body as? [String: Any] else { return }
        if let state = body["state"] as? [String: Any] { states.append(state) }
        if body["type"] as? String == "library" { libraries.append(body) }
    }
}

// Stands in for the page's hydration data and the library API, before bridge.js loads.
let apiStub = """
window.__sc_hydration = [{ hydratable: 'apiClient', data: { id: 'test-client' } }];
const realFetch = window.fetch;
window.fetch = (url, opts) => {
  if (String(url).includes('api-v2.soundcloud.com/me/library/all')) {
    window.__libraryRequest = { url: String(url), auth: opts && opts.headers && opts.headers.Authorization };
    const collection = [
      { type: 'playlist', playlist: { title: 'Mine', permalink_url: 'https://soundcloud.com/me/sets/mine',
        artwork_url: null, track_count: 3, is_album: false, user: { username: 'Me' } } },
      { type: 'playlist-like', playlist: { title: 'Gluee', permalink_url: 'https://soundcloud.com/bladee/sets/gluee',
        artwork_url: 'https://i1.sndcdn.com/artworks-x-large.jpg', track_count: 9, is_album: true, user: { username: 'BLADEE' } } },
      { type: 'playlist', playlist: { title: 'Broken', permalink_url: null } },
    ];
    return Promise.resolve(new Response(JSON.stringify({ collection }), { headers: { 'Content-Type': 'application/json' } }));
  }
  return realFetch(url, opts);
};
"""

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let bridgeJS = try String(contentsOf: root.appendingPathComponent("Resources/bridge.js"), encoding: .utf8)
let fixture = try String(contentsOf: root.appendingPathComponent("Tests/fixture.html"), encoding: .utf8)

_ = NSApplication.shared
let collector = Collector()
let config = WKWebViewConfiguration()
config.websiteDataStore = .nonPersistent()
config.userContentController.addUserScript(WKUserScript(source: apiStub, injectionTime: .atDocumentStart, forMainFrameOnly: true))
config.userContentController.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
config.userContentController.add(collector, name: "scd")
let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: config)
let window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 1000, height: 700),
                      styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = webView
window.orderFront(nil)
webView.loadHTMLString(fixture, baseURL: URL(string: "https://soundcloud.com/discover"))

func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func js(_ code: String) -> Any? {
    var result: Any?
    var done = false
    webView.evaluateJavaScript(code) { value, error in
        result = value ?? error.map { "ERROR: \($0.localizedDescription)" }
        done = true
    }
    while !done { wait(0.02) }
    return result
}

func state() -> [String: Any] { js("__scd.state()") as? [String: Any] ?? [:] }
func log() -> [String] { js("window.log") as? [String] ?? [] }

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> Any = "") {
    print(ok ? "✓" : "✗", name, ok ? "" : "→ \(detail())")
    if !ok { failures += 1 }
}

wait(1.5)
check("bridge installed", js("typeof window.__scd") as? String == "object")
check("initial state posted", collector.states.first?["hasTrack"] as? Bool == false, collector.states)
check("media session available", js("!!navigator.mediaSession") as? Bool == true)

// Play with nothing loaded starts the first track on the page.
_ = js("__scd.toggle()")
wait(0.3)
var s = state()
check("toggle with empty player clicks first play button", log().contains("started"), log())
check("hasTrack", s["hasTrack"] as? Bool == true, s)
check("playing", s["playing"] as? Bool == true, s)
check("title", s["title"] as? String == "Track Title", s)
check("artist", s["artist"] as? String == "Artist Name", s)
check("artwork upscaled", s["artwork"] as? String == "https://i1.sndcdn.com/artworks-abc123-def456-t500x500.jpg", s)
check("position", (s["position"] as? NSNumber)?.doubleValue == 65, s)
check("duration", (s["duration"] as? NSNumber)?.doubleValue == 215, s)
check("track url", s["url"] as? String == "https://soundcloud.com/artist-name/track-title", s)
check("state pushed by MutationObserver (before 1s poll)",
      collector.states.contains { $0["hasTrack"] as? Bool == true && $0["title"] as? String == "Track Title" },
      collector.states.count)

_ = js("__scd.pause()"); wait(0.1)
check("pause", state()["playing"] as? Bool == false)
_ = js("__scd.pause()"); wait(0.1)
check("pause is idempotent", state()["playing"] as? Bool == false)
_ = js("__scd.play()"); wait(0.1)
check("play", state()["playing"] as? Bool == true)

_ = js("__scd.next()"); _ = js("__scd.previous()")
check("next / previous click the buttons", log().suffix(2) == ["next", "prev"], log())

_ = js("__scd.like()"); _ = js("__scd.shuffle()"); _ = js("__scd.repeat()")
s = state()
check("like", s["liked"] as? Bool == true, s)
check("shuffle", s["shuffle"] as? Bool == true, s)
check("repeat all", s["repeat"] as? String == "all", s)
_ = js("__scd.repeat()")
check("repeat one", state()["repeat"] as? String == "one")

_ = js("__scd.seek(107.5)"); wait(0.1)
let seekPos = (state()["position"] as? NSNumber)?.doubleValue ?? -1
check("seek clicks the timeline", abs(seekPos - 107.5) <= 1, (seekPos, log()))

_ = js("document.getElementById('timeline').setAttribute('aria-valuemax', '215000'); document.getElementById('timeline').setAttribute('aria-valuenow', '65000')")
s = state()
check("millisecond aria values normalised",
      (s["duration"] as? NSNumber)?.doubleValue == 215 && (s["position"] as? NSNumber)?.doubleValue == 65, s)

check("navigate via the site's router", js("__scd.navigate('/you/likes')") as? Bool == true)
check("router saw the route", log().last == "route:/you/likes", log())
check("location updated", js("location.pathname") as? String == "/you/likes")

_ = js("window.noRouter = true")
check("navigate falls back to pushState", js("__scd.navigate('/feed')") as? Bool == false)
wait(0.2)
check("no full reload on fallback", js("location.pathname") as? String == "/feed" && js("Array.isArray(window.log)") as? Bool == true)

check("focusSearch", js("__scd.focusSearch()") as? Bool == true)
check("search focused", js("document.activeElement.id") as? String == "search")

_ = js("const a = new Audio(); a.play().catch(() => {}); true")
_ = js("navigator.mediaSession.setActionHandler('nexttrack', () => {}); navigator.mediaSession.metadata = new MediaMetadata({ title: 'MS' }); true")
let dump = (js("__scd.debugDump()") as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
check("audio element captured", dump["media"] is [String: Any], dump["media"] ?? "nil")
check("media session handler captured", (dump["actions"] as? [String])?.contains("nexttrack") == true, dump["actions"] ?? "nil")
check("media session metadata still readable", js("navigator.mediaSession.metadata.title") as? String == "MS")

check("artist url", state()["artistUrl"] as? String == "https://soundcloud.com/artist-name", state()["artistUrl"] ?? "nil")
check("queue hidden initially", state()["queueVisible"] as? Bool == false)
_ = js("__scd.toggleQueue()")
check("toggleQueue opens the queue", state()["queueVisible"] as? Bool == true)

_ = js("window.__testAudio = new Audio(); window.__testAudio.play().catch(() => {}); true")
check("setVolume", (js("__scd.setVolume(0.4)") as? NSNumber)?.doubleValue == 0.4)
check("volume applied to the audio element", (js("window.__testAudio.volume") as? NSNumber).map { abs($0.doubleValue - 0.4) < 0.001 } == true)
check("volume reported in state", (state()["volume"] as? NSNumber)?.doubleValue == 0.4)
check("volume persisted", js("localStorage.getItem('scd.volume')") as? String == "0.4")
check("toggleMute mutes", js("__scd.toggleMute()") as? Bool == true && js("window.__testAudio.muted") as? Bool == true)
check("muted reported in state", state()["muted"] as? Bool == true)
_ = js("__scd.toggleMute()")
check("toggleMute unmutes", js("window.__testAudio.muted") as? Bool == false)
_ = js("const b = new Audio(); b.play().catch(() => {}); window.__testAudio2 = b; true")
check("volume applied to newly played elements", (js("window.__testAudio2.volume") as? NSNumber).map { abs($0.doubleValue - 0.4) < 0.001 } == true)

_ = js("window.noRouter = false")
_ = js("__scd.search('daft punk')")
check("search navigates to /search?q=", js("location.pathname + location.search") as? String == "/search?q=daft%20punk",
      js("location.pathname + location.search") ?? "nil")

_ = js("__scd.loadLibrary()")
wait(0.5)
check("library without a session reports logged out",
      collector.libraries.last?["loggedIn"] as? Bool == false && (collector.libraries.last?["items"] as? [Any])?.isEmpty == true,
      collector.libraries.last ?? [:])
_ = js("document.cookie = 'oauth_token=test-token; path=/'; true")
_ = js("__scd.loadLibrary()")
wait(0.5)
let library = collector.libraries.last ?? [:]
let items = library["items"] as? [[String: Any]] ?? []
check("library loaded", library["loggedIn"] as? Bool == true && library["error"] == nil, library)
check("library request uses the client id and OAuth header",
      (js("window.__libraryRequest && window.__libraryRequest.url.includes('client_id=test-client')") as? Bool) == true
      && js("window.__libraryRequest.auth") as? String == "OAuth test-token")
check("incomplete entries dropped", items.count == 2, items.count)
check("own playlist mapped",
      items.first?["title"] as? String == "Mine" && items.first?["kind"] as? String == "playlist"
      && items.first?["liked"] as? Bool == false && items.first?["artwork"] as? String == ""
      && items.first?["owner"] as? String == "Me", items.first ?? [:])
check("liked album mapped",
      items.last?["kind"] as? String == "album" && items.last?["liked"] as? Bool == true
      && items.last?["artwork"] as? String == "https://i1.sndcdn.com/artworks-x-t500x500.jpg"
      && (items.last?["trackCount"] as? NSNumber)?.intValue == 9, items.last ?? [:])

check("never clicked the queue panel or the disabled bar button",
      !log().contains { $0.hasPrefix("wrong:") }, log().filter { $0.hasPrefix("wrong:") })

print(failures == 0 ? "\nAll checks passed" : "\n\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
