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
    ("Загрузить трек", "/upload", "arrow.up.circle.fill"),
]

private let librarySections: [Section] = [
    Section(title: "Любимые треки", path: "/you/likes", symbol: "heart.fill", subtitle: "Плейлист",
            colors: [Color(red: 1, green: 0.33, blue: 0), Color(red: 0.75, green: 0.1, blue: 0.45)]),
    Section(title: "Плейлисты", path: "/you/sets", symbol: "music.note.list", subtitle: "Ваши и сохранённые",
            colors: [Color(red: 1, green: 0.55, blue: 0.1), Color(red: 0.85, green: 0.25, blue: 0)]),
    Section(title: "Альбомы", path: "/you/albums", symbol: "square.stack.fill", subtitle: "Сохранённые альбомы",
            colors: [Color(red: 0.95, green: 0.35, blue: 0.2), Color(red: 0.45, green: 0.12, blue: 0.05)]),
    Section(title: "Подписки", path: "/you/following", symbol: "person.2.fill", subtitle: "Исполнители",
            colors: [Color(red: 0.98, green: 0.6, blue: 0.25), Color(red: 0.6, green: 0.2, blue: 0.05)]),
    Section(title: "История", path: "/you/history", symbol: "clock.fill", subtitle: "Недавно прослушанные",
            colors: [Color(white: 0.35), Color(white: 0.15)]),
    Section(title: "Уведомления", path: "/notifications", symbol: "bell.fill", subtitle: "Активность",
            colors: [Color(white: 0.35), Color(white: 0.15)]),
    Section(title: "Сообщения", path: "/messages", symbol: "bubble.left.and.bubble.right.fill", subtitle: "Переписка",
            colors: [Color(white: 0.35), Color(white: 0.15)]),
]

struct SidebarView: View {
    @ObservedObject var model: AppModel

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
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(librarySections) { section in
                            LibraryRow(section: section, selected: model.isCurrent(section.path)) {
                                model.navigate(section.path)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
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
