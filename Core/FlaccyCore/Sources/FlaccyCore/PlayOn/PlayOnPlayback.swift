import Foundation

extension PlayOn.Repeat {

    public init(_ mode: RepeatMode) {
        switch mode {
        case .off: self = .off
        case .all: self = .all
        case .one: self = .one
        }
    }

    public var mode: RepeatMode {
        switch self {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }
}

extension PlayOn.Context {

    /// What another device is told a queue was started from; nil for a queue with no name.
    public init?(_ context: PlaybackContext) {
        guard !context.title.isEmpty else { return nil }
        let kind = switch context.kind {
        case .album: "album"
        case .playlist: "playlist"
        case .mix, .radio: "station"
        case .queue: "songs"
        }
        self.init(kind: kind, title: context.title)
    }

    /// The context a moved queue plays under here; nil for an album or a list of songs, which the queue names by itself.
    public var playbackContext: PlaybackContext? {
        switch kind {
        case "album", "songs": nil
        case "playlist": PlaybackContext(kind: .playlist, id: "playon", title: title, subtitle: "")
        case "station": PlaybackContext(kind: .radio, id: "playon", title: title, subtitle: "")
        default: PlaybackContext(kind: .mix, id: "playon:\(kind)", title: title, subtitle: "")
        }
    }
}
