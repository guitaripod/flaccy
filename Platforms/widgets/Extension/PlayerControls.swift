import AppIntents
import SwiftUI
import WidgetKit

/// Whether Flaccy plays, and the song it would play, as the Control Center toggle shows it.
struct PlaybackControlValue: Sendable {
    let isPlaying: Bool
    let title: String
}

struct PlaybackValueProvider: ControlValueProvider {

    var previewValue: PlaybackControlValue {
        PlaybackControlValue(isPlaying: false, title: String(localized: "Flaccy"))
    }

    func currentValue() async throws -> PlaybackControlValue {
        let shelf = WidgetShelfStore.read()
        return PlaybackControlValue(isPlaying: shelf.isPlaying, title: shelf.nowPlaying?.title ?? String(localized: "Flaccy"))
    }
}

struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.playPauseControl, provider: PlaybackValueProvider()) { value in
            ControlWidgetToggle(value.title, isOn: value.isPlaying, action: SetPlaybackIntent()) { isOn in
                Label(isOn ? "Playing" : "Paused", systemImage: isOn ? "pause.fill" : "play.fill")
            }
        }
        .displayName("Play or Pause")
        .description("Plays or pauses Flaccy.")
    }
}

struct NextSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.nextControl) {
            ControlWidgetButton(action: NextSongIntent()) {
                Label("Next Song", systemImage: "forward.fill")
            }
        }
        .displayName("Next Song")
        .description("Skips to the next song in Flaccy.")
    }
}

struct PlayHereControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.playHereControl) {
            ControlWidgetButton(action: PlayHereControlIntent()) {
                Label("Play Here", systemImage: "arrow.down.to.line")
            }
        }
        .displayName("Play Here")
        .description("Brings the music on another device to this one, at the same place in the song.")
    }
}

struct LibraryRadioControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.libraryRadioControl) {
            ControlWidgetButton(action: LibraryRadioControlIntent()) {
                Label("Library Radio", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .displayName("Library Radio")
        .description("Starts an endless station from your whole library.")
    }
}
