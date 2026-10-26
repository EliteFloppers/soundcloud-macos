import SwiftUI

/// Spotify-style bottom bar: now playing on the left, transport in the middle, queue and volume on the right.
struct PlayerBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 16) {
            NowPlayingView(model: model)
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            TransportView(model: model)
                .frame(minWidth: 340, maxWidth: 720)
            ExtrasView(model: model)
                .frame(minWidth: 180, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 76)
    }
}

private struct NowPlayingView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let player = model.player
        HStack(spacing: 12) {
            artwork(player.artworkURL)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .onTapGesture { model.showCurrentTrack() }
            if player.hasTrack {
                VStack(alignment: .leading, spacing: 3) {
                    LinkText(text: player.title, size: 14, weight: .medium, color: Palette.text) {
                        model.showCurrentTrack()
                    }
                    LinkText(text: player.artist, size: 12, weight: .regular, color: Palette.subtext) {
                        model.showArtist()
                    }
                }
                IconButton(symbol: player.isLiked ? "heart.fill" : "heart", size: 15,
                           active: player.isLiked, help: player.isLiked ? "Убрать из лайков" : "Нравится") {
                    model.toggleLike()
                }
            } else {
                Text("Выберите трек")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.subtext)
            }
        }
    }

    @ViewBuilder
    private func artwork(_ url: URL?) -> some View {
        let placeholder = ZStack {
            Palette.elevated
            Image(systemName: "music.note").foregroundColor(Palette.subtext)
        }
        if let url {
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

/// Text that underlines on hover and acts as a link.
private struct LinkText: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let color: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundColor(hovering ? Palette.text : color)
            .underline(hovering)
            .lineLimit(1)
            .truncationMode(.tail)
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .help(text)
    }
}

private struct TransportView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let player = model.player
        VStack(spacing: 4) {
            HStack(spacing: 18) {
                IconButton(symbol: "shuffle", size: 15, active: player.isShuffling, showsDot: true,
                           enabled: player.hasTrack, help: "Перемешать") { model.toggleShuffle() }
                IconButton(symbol: "backward.end.fill", size: 17, enabled: player.hasTrack,
                           help: "Предыдущий трек") { model.previous() }
                PlayPauseButton(isPlaying: player.isPlaying) { model.togglePlayPause() }
                IconButton(symbol: "forward.end.fill", size: 17, enabled: player.hasTrack,
                           help: "Следующий трек") { model.next() }
                IconButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", size: 15,
                           active: player.repeatMode != .none, showsDot: true, enabled: player.hasTrack,
                           help: "Повтор") { model.cycleRepeat() }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let position = model.position(at: context.date)
                HStack(spacing: 8) {
                    Text(formatTime(position))
                        .frame(width: 44, alignment: .trailing)
                    ScrubBar(value: player.duration > 0 ? position / player.duration : 0) { fraction in
                        model.seek(toFraction: fraction)
                    }
                    .disabled(!player.hasTrack)
                    Text(formatTime(player.duration))
                        .frame(width: 44, alignment: .leading)
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(Palette.subtext)
            }
        }
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.black)
                .offset(x: isPlaying ? 0 : 1)
                .frame(width: 34, height: 34)
                .background(Circle().fill(hovering ? Palette.accentHover : Palette.accent))
                .scaleEffect(hovering ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(isPlaying ? "Пауза" : "Воспроизвести")
    }
}

private struct ExtrasView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let player = model.player
        HStack(spacing: 6) {
            IconButton(symbol: "list.bullet", size: 14, active: player.isQueueVisible, showsDot: true,
                       enabled: player.hasTrack, help: "Очередь") { model.toggleQueue() }
            IconButton(symbol: volumeSymbol(player), size: 14, help: player.isMuted ? "Включить звук" : "Выключить звук") {
                model.toggleMute()
            }
            ScrubBar(value: player.isMuted ? 0 : player.volume,
                     onChange: { model.setVolume($0) },
                     onCommit: { model.setVolume($0) })
                .frame(width: 96)
        }
    }

    private func volumeSymbol(_ player: PlayerState) -> String {
        if player.isMuted || player.volume == 0 { return "speaker.slash.fill" }
        if player.volume < 0.34 { return "speaker.wave.1.fill" }
        if player.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}
