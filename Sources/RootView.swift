import SwiftUI
@preconcurrency import WebKit

/// Window layout: sidebar and web content as rounded panels on black, player bar below.
struct RootView: View {
    @ObservedObject var model: AppModel
    let webView: WKWebView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SidebarView(model: model)
                    .frame(width: 280)
                WebPanel(webView: webView)
                    .background(Palette.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(.horizontal, 8)
            PlayerBarView(model: model)
        }
        .background(Palette.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

/// Hosts the shared WKWebView inside SwiftUI.
struct WebPanel: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.masksToBounds = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Sidebar

private struct Section: Identifiable {
    let title: String
    let path: String
    let symbol: String
    let subtitle: String
    let colors: [Color]
    var id: String { path }
}

private let mainSections: [(title: String, path: String, symbol: String)] = [
    ("Главная", "/discover", "house.fill"),
    ("Лента", "/feed", "dot.radiowaves.left.and.right"),
    ("Подписки", "/you/following", "person.2.fill"),
    ("История", "/you/history", "clock.fill"),
]

/// Pinned at the top of the library, like Spotify's "Liked Songs".
private let likedSection = Section(
    title: "Любимые треки", path: "/you/likes", symbol: "heart.fill", subtitle: "Плейлист",
    colors: [Color(red: 1, green: 0.33, blue: 0), Color(red: 0.75, green: 0.1, blue: 0.45)])

/// Spotify's library filter chips.
private enum LibraryFilter: String, CaseIterable {
    case playlists = "Плейлисты"
    case albums = "Альбомы"

    func includes(_ item: LibraryPlaylist) -> Bool {
        switch self {
        case .playlists: return item.kind != .album
        case .albums: return item.kind == .album
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @State private var filter: LibraryFilter?

    private var shownPlaylists: [LibraryPlaylist] {
        guard let filter else { return model.playlists }
        return model.playlists.filter(filter.includes)
    }

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 20))
                        .foregroundColor(Palette.accent)
                    Text("SoundCloud")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Palette.text)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                ForEach(mainSections, id: \.path) { section in
                    NavRow(title: section.title, symbol: section.symbol, selected: model.isCurrent(section.path)) {
                        model.navigate(section.path)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 17))
                    Text("Моя медиатека")
                        .font(.system(size: 15, weight: .bold))
                    Spacer()
                    CircleIconButton(symbol: "plus", diameter: 28, help: "Загрузить трек") {
                        model.navigate("/upload")
                    }
                }
                .foregroundColor(Palette.subtext)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 6)
                if !model.playlists.isEmpty {
                    HStack(spacing: 8) {
                        if filter != nil {
                            FilterChip(title: nil, selected: false) { filter = nil }
                        }
                        ForEach(LibraryFilter.allCases, id: \.self) { option in
                            if filter == nil || filter == option {
                                FilterChip(title: option.rawValue, selected: filter == option) {
                                    filter = filter == option ? nil : option
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if filter != .albums {
                            LibraryRow(section: likedSection, selected: model.isCurrent(likedSection.path)) {
                                model.navigate(likedSection.path)
                            }
                        }
                        ForEach(shownPlaylists) { playlist in
                            PlaylistRow(playlist: playlist, selected: model.currentPath == playlist.url.path) {
                                model.onOpenURL(playlist.url)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct NavRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                Spacer()
            }
            .foregroundColor(selected ? Palette.text : (hovering ? Palette.text : Palette.subtext))
            .padding(.horizontal, 12)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct LibraryRow: View {
    let section: Section
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: section.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: section.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white))
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(selected ? Palette.accent : Palette.text)
                    Text(section.subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.subtext)
                }
                .lineLimit(1)
                Spacer()
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Palette.hover : (hovering ? Palette.elevated : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Rounded filter pill; `title == nil` draws the "clear filter" ×.
private struct FilterChip: View {
    let title: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let title {
                    Text(title).font(.system(size: 13, weight: .medium))
                } else {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundColor(selected ? .black : Palette.text)
            .padding(.horizontal, title == nil ? 9 : 12)
            .frame(height: 30)
            .background(Capsule().fill(selected ? Palette.accent : (hovering ? Palette.hover : Palette.elevated)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// One of the user's playlists or albums, like a row in Spotify's library.
private struct PlaylistRow: View {
    let playlist: LibraryPlaylist
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                artwork
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 3) {
                    Text(playlist.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(selected ? Palette.accent : Palette.text)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.subtext)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Palette.hover : (hovering ? Palette.elevated : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(playlist.title)
    }

    private var subtitle: String {
        let kind: String
        switch playlist.kind {
        case .playlist: kind = "Плейлист"
        case .album: kind = "Альбом"
        case .station: kind = "Станция"
        }
        return playlist.owner.isEmpty ? kind : "\(kind) • \(playlist.owner)"
    }

    @ViewBuilder
    private var artwork: some View {
        let placeholder = ZStack {
            Palette.hover
            Image(systemName: playlist.kind == .album ? "square.stack" : "music.note")
                .font(.system(size: 18))
                .foregroundColor(Palette.subtext)
        }
        if let url = playlist.artworkURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }
}

// MARK: - Toolbar contents

/// Back / forward, left of the toolbar.
struct NavigationButtons: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            CircleIconButton(symbol: "chevron.left", enabled: model.canGoBack, help: "Назад") { model.goBack() }
            CircleIconButton(symbol: "chevron.right", enabled: model.canGoForward, help: "Вперёд") { model.goForward() }
        }
        .padding(.leading, 6)
    }
}

/// Home button and search field, centred in the toolbar.
struct HomeSearchBar: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            CircleIconButton(symbol: model.isCurrent("/discover") ? "house.fill" : "house", diameter: 40, help: "Главная") {
                model.navigate("/discover")
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(focused ? Palette.text : Palette.subtext)
                TextField("Что хочешь включить?", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundColor(Palette.text)
                    .focused($focused)
                    .onSubmit { model.search(query) }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.subtext)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(width: 380, height: 40)
            .background(Capsule().fill(Palette.elevated))
            .overlay(Capsule().stroke(focused ? Palette.text : Color.clear, lineWidth: 2))
        }
        .onChange(of: model.searchFocusRequest) { _ in focused = true }
    }
}
