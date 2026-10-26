import Foundation

/// Decides which URLs stay inside the app and which go to the default browser.
enum Links {
    static let home = URL(string: "https://soundcloud.com/")!

    /// Hosts that make up the soundcloud.com web app itself.
    private static let appHosts: Set<String> = [
        "soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com",
        "secure.soundcloud.com", "api-auth.soundcloud.com", "checkout.soundcloud.com",
    ]

    /// Sign-in providers that must stay in-app so the OAuth popup can talk back to its opener.
    private static let authHosts: Set<String> = [
        "secure.soundcloud.com", "api-auth.soundcloud.com",
        "accounts.google.com", "appleid.apple.com",
    ]

    private static func host(_ url: URL) -> String { url.host?.lowercased() ?? "" }

    /// The single-page app on soundcloud.com, where we can navigate without reloading.
    static func isMainSite(_ url: URL) -> Bool {
        ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com"].contains(host(url))
    }

    static func isShortLink(_ url: URL) -> Bool { host(url) == "on.soundcloud.com" }

    static func isMediaCDN(_ url: URL) -> Bool { host(url).hasSuffix("sndcdn.com") }

    static func isAuth(_ url: URL) -> Bool {
        let h = host(url)
        if authHosts.contains(h) { return true }
        if h == "facebook.com" || h.hasSuffix(".facebook.com") {
            return url.path.contains("oauth") || url.path.hasPrefix("/login")
        }
        return false
    }

    static func isInApp(_ url: URL) -> Bool { appHosts.contains(host(url)) || isAuth(url) }

    static func isWeb(_ url: URL) -> Bool { url.scheme == "https" || url.scheme == "http" }

    /// Schemes WebKit handles internally and that must never go to NSWorkspace.
    static func isInternal(_ url: URL) -> Bool {
        ["about", "blob", "data", "javascript"].contains(url.scheme ?? "")
    }

    /// "soundcloud.com/artist/track" or a full URL typed by the user.
    static func parseUserInput(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: candidate), isWeb(url), isInApp(url) else { return nil }
        return url
    }

    /// Path, query and fragment, for client-side navigation.
    static func appPath(_ url: URL) -> String {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "/" }
        var path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { path += "?" + query }
        if let fragment = parts.percentEncodedFragment { path += "#" + fragment }
        return path
    }

    /// The user agent suffix that makes WKWebView look like the matching Safari,
    /// so SoundCloud serves the same player and codecs it serves Safari.
    static var safariUserAgentSuffix: String {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let safari = major >= 26 ? major : major + 3
        return "Version/\(safari).0 Safari/605.1.15"
    }
}
