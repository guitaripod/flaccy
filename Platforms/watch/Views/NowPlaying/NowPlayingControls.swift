import FlaccyCore
import SwiftUI
import WatchKit

/// Sizes that change between the roomy and the squeezed layouts of a player's controls.
struct NowPlayingMetrics: Hashable {
    let playButton: CGFloat
    let skipButton: CGFloat
    let progressHeight: CGFloat
    let spacing: CGFloat
    let hasLargeTitle: Bool
    let showsTimes: Bool

    var titleFont: Font { hasLargeTitle ? .title3.weight(.semibold) : .headline }
    var artistFont: Font { hasLargeTitle ? .footnote : .caption }

    /// The view takes the first that fits its case, so every one is filled with the largest targets it has room for.
    static let roomiestFirst = stride(from: 1.0, through: 0, by: -0.125).map { NowPlayingMetrics(fullness: $0) } + [smallest]
    /// Keeps the play button clear of the bar under it.
    static let barGap: CGFloat = 4
    /// The largest texts on the smallest case leave no room for the times, and every button matters more.
    static let smallest = NowPlayingMetrics(fullness: 0, showsTimes: false)

    /// Fullness runs from 1 (every control at its roomiest) down to 0 (the smallest that is still easy to hit).
    private init(fullness: CGFloat, showsTimes: Bool = true) {
        playButton = (36 + 26 * fullness).rounded()
        skipButton = (34 + 20 * fullness).rounded()
        progressHeight = (11 + 11 * fullness).rounded()
        spacing = 1 + 6 * fullness
        hasLargeTitle = fullness > 0.6
        self.showsTimes = showsTimes
    }
}

extension View {
    /// Keeps a playback control left to right in a language that mirrors the rest of the screen: time runs the same
    /// way everywhere, so the scrubber fills from the left and next stays to the right of previous.
    func playbackOrder() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }
}

struct TransportRow: View {
    @Environment(WatchAudioPlayer.self) private var player
    let metrics: NowPlayingMetrics

    var body: some View {
        TransportButtons(
            metrics: metrics, isPlaying: player.isPlaying, onPrevious: { skip(player.previous) },
            onPlayPause: player.togglePlayPause, onNext: { skip(player.next) }
        )
    }

    private func skip(_ move: () -> Void) {
        WKInterfaceDevice.current().play(.click)
        move()
    }
}

/// Previous, play or pause, and next, for the music on this watch and for the music on another device alike.
struct TransportButtons: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let metrics: NowPlayingMetrics
    let isPlaying: Bool
    let onPrevious: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            skipButton("backward.fill", label: "Previous", action: onPrevious)
            playPauseButton
            skipButton("forward.fill", label: "Next", action: onNext)
        }
        .playbackOrder()
    }

    private var playPauseButton: some View {
        Button(action: onPlayPause) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: metrics.playButton * 0.42, weight: .bold))
                .foregroundStyle(isLuminanceReduced ? Color.white.opacity(0.85) : Color.black.opacity(0.85))
                .frame(width: metrics.playButton * 1.35, height: metrics.playButton)
                .background(
                    Capsule().fill(isLuminanceReduced ? Color.white.opacity(0.18) : WatchTheme.accent)
                )
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScaleButtonStyle())
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }

    private func skipButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: metrics.skipButton * 0.5, weight: .semibold))
                .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.7 : 1))
                .frame(maxWidth: .infinity)
                .frame(height: metrics.playButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(label)
    }
}

struct ShuffleModeButton: View {
    @Environment(WatchAudioPlayer.self) private var player

    var body: some View {
        ModeButton(
            symbol: "shuffle", isActive: player.shuffleEnabled, label: "Shuffle",
            value: player.shuffleEnabled ? "On" : "Off", action: player.toggleShuffle
        )
    }
}

struct QueueButton: View {
    let action: () -> Void

    var body: some View {
        ModeButton(symbol: "list.bullet", isActive: false, label: "Up Next", value: nil, action: action)
    }
}

struct RepeatModeButton: View {
    @Environment(WatchAudioPlayer.self) private var player

    var body: some View {
        ModeButton(
            symbol: player.repeatMode == .one ? "repeat.1" : "repeat", isActive: player.repeatMode != .off, label: "Repeat",
            value: value, action: player.cycleRepeatMode
        )
    }

    private var value: LocalizedStringKey {
        switch player.repeatMode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

/// A round button of the bottom bar, filled with the accent while what it stands for is on.
private struct ModeButton: View {
    let symbol: String
    let isActive: Bool
    let label: LocalizedStringKey
    let value: LocalizedStringKey?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(isActive ? Color.black.opacity(0.85) : Color.white)
        }
        .tint(isActive ? WatchTheme.accent : Color.white.opacity(0.16))
        .accessibilityLabel(label)
        .accessibilityValue(value ?? "")
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
