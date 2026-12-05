#if !LEGACY_MAC_HANDOFF
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// Starts a mix or a radio a widget tile named, the way Home's own tiles start them, on iPhone and the Mac alike.
enum WidgetContextPlayback {

    static func play(mixID: String) async {
        do {
            if mixID == FlaccyMix.crateDig.rawValue {
                _ = try await IntentLibrary.requireMusic()
                AudioPlayer.shared.playCrateDig()
            } else if let mix = FlaccyMix(rawValue: mixID) {
                _ = try await PlayMixIntent(mix: mix).perform()
            }
        } catch {
            MidgarLog.notice("Widget mix did not start: \(error)", category: .ui)
        }
    }

    /// An artist's station when the radio names one, Library Radio otherwise, the same split Home makes.
    static func startRadio(id: String) async {
        let tracks = await IntentLibrary.tracks()
        let prefix = "artist:"
        guard id.hasPrefix(prefix) else { return AudioPlayer.shared.playLibraryRadio() }
        let key = String(id.dropFirst(prefix.count))
        let seed = tracks.first { HomeKeys.fold($0.artist) == key }?.artist ?? key
        AudioPlayer.shared.startStation(seedArtist: seed)
    }
}

extension WidgetRoute {

    /// Names the route in the app log without the album or playlist it points at.
    var logName: String {
        switch self {
        case .nowPlaying: "now playing"
        case .context(let kind, _): kind
        }
    }
}
#endif
