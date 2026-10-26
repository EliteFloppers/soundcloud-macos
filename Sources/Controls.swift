import SwiftUI

/// Thin Spotify-style slider: white fill that turns orange and shows a knob on hover.
struct ScrubBar: View {
    var value: Double
    /// Called while dragging (volume follows live).
    var onChange: ((Double) -> Void)?
    /// Called on release (seeking happens once).
    var onCommit: (Double) -> Void

    @State private var hovering = false
    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let shown = min(1, max(0, dragValue ?? value))
            let active = hovering || dragValue != nil
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(height: 4)
                Capsule().fill(active ? Palette.accent : Palette.text)
                    .frame(width: geo.size.width * shown, height: 4)
                if active {
                    Circle().fill(Palette.text)
                        .frame(width: 12, height: 12)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: geo.size.width * shown - 6)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let v = fraction(drag.location.x, width: geo.size.width)
                        dragValue = v
                        onChange?(v)
                    }
                    .onEnded { drag in
                        onCommit(fraction(drag.location.x, width: geo.size.width))
                        dragValue = nil
                    }
            )
        }
        .frame(height: 14)
    }

    private func fraction(_ x: CGFloat, width: CGFloat) -> Double {
        width > 0 ? min(1, max(0, Double(x / width))) : 0
    }
}

/// Icon-only button that brightens on hover; `active` paints it orange with a dot, like Spotify's shuffle.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 16
    var active = false
    var showsDot = false
    var enabled = true
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundColor(color)
                    .frame(width: size + 14, height: size + 10)
                Circle()
                    .fill(Palette.accent)
                    .frame(width: 4, height: 4)
                    .opacity(showsDot && active ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }

    private var color: Color {
        if !enabled { return Palette.subtext.opacity(0.4) }
        if active { return hovering ? Palette.accentHover : Palette.accent }
        return hovering ? Palette.text : Palette.subtext
    }
}

/// Dark circular button used for back / forward / home.
struct CircleIconButton: View {
    let symbol: String
    var diameter: CGFloat = 32
    var enabled = true
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.45, weight: .semibold))
                .foregroundColor(enabled ? Palette.text : Palette.subtext.opacity(0.5))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(hovering && enabled ? Palette.hover : Palette.elevated))
                .scaleEffect(hovering && enabled ? 1.04 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Track time as m:ss.
func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds)
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, secs)
        : String(format: "%d:%02d", minutes, secs)
}
