import Foundation

/// What the app hands its widgets and controls through the shared App Group container: the song that is playing,
/// whether it plays, and the albums, playlists, mixes and radios Home offers under Jump Back In. The app writes it on
/// every change that shows; the widgets only ever read it.
nonisolated struct WidgetShelf: Codable, Equatable, Sendable {

    nonisolated struct NowPlaying: Codable, Equatable, Sendable {
        var title: String
        var artist: String
        var album: String
        var artworkFile: String?
        var tint: WidgetTint?
        /// The device the song plays on while this one controls it, nil for this one's own music.
        var device: String?
    }

    nonisolated struct Recent: Codable, Equatable, Sendable, Identifiable {
        var key: String
        var kind: String
        var contextID: String
        var title: String
        var subtitle: String
        var artworkFile: String?
        var glyph: String

        var id: String { key }

        var link: URL { WidgetRoute.context(kind: kind, id: contextID).url }
    }

    var nowPlaying: NowPlaying?
    var isPlaying: Bool
    var recents: [Recent]

    static let empty = WidgetShelf(nowPlaying: nil, isPlaying: false, recents: [])
}

/// The colour a cover leans towards, kept as plain components so the widget can paint behind the song without
/// decoding the cover first.
nonisolated struct WidgetTint: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
}

/// The kinds the widget extension registers and the app reloads by name.
nonisolated enum WidgetKind {
    static let nowPlaying = "com.midgarcorp.flaccy.widgets.nowPlaying"
    static let recents = "com.midgarcorp.flaccy.widgets.recents"
    static let playPauseControl = "com.midgarcorp.flaccy.widgets.control.playPause"
    static let nextControl = "com.midgarcorp.flaccy.widgets.control.next"
    static let libraryRadioControl = "com.midgarcorp.flaccy.widgets.control.libraryRadio"
    static let playHereControl = "com.midgarcorp.flaccy.widgets.control.playHere"

    static let all = [nowPlaying, recents]
    static let controls = [playPauseControl, nextControl, libraryRadioControl, playHereControl]
}

/// Where a tap on a widget lands: the full player, or one Jump Back In entry, carried as a `flaccy://widget/…` link.
nonisolated enum WidgetRoute: Equatable, Sendable {
    case nowPlaying
    case context(kind: String, id: String)

    private static let scheme = "flaccy"
    private static let host = "widget"

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        switch self {
        case .nowPlaying:
            components.path = "/now-playing"
        case .context(let kind, let id):
            components.path = "/context"
            components.queryItems = [URLQueryItem(name: "kind", value: kind), URLQueryItem(name: "id", value: id)]
        }
        return components.url ?? URL(string: "flaccy://widget/now-playing")!
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host()?.lowercased() == Self.host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        switch components.path {
        case "/now-playing":
            self = .nowPlaying
        case "/context":
            let items = components.queryItems ?? []
            guard let kind = items.first(where: { $0.name == "kind" })?.value, !kind.isEmpty,
                  let id = items.first(where: { $0.name == "id" })?.value
            else { return nil }
            self = .context(kind: kind, id: id)
        default:
            return nil
        }
    }
}

/// The shelf's home in the App Group container: one JSON file beside the covers it names.
nonisolated enum WidgetShelfStore {

    #if os(macOS)
    static let groupIdentifier = "P4DQK6SRKR.com.midgarcorp.flaccy.widgets"
    #else
    static let groupIdentifier = "group.com.midgarcorp.flaccy"
    #endif

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)?
            .appendingPathComponent("Widgets", isDirectory: true)
    }

    static var shelfURL: URL? {
        folder?.appendingPathComponent("shelf.json")
    }

    static func artworkURL(named name: String) -> URL? {
        folder?.appendingPathComponent(name)
    }

    static func read() -> WidgetShelf {
        guard let url = shelfURL, let data = try? Data(contentsOf: url),
              let shelf = try? JSONDecoder().decode(WidgetShelf.self, from: data)
        else { return .empty }
        return shelf
    }

    static func write(_ shelf: WidgetShelf) throws {
        guard let folder, let url = shelfURL else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(shelf).write(to: url, options: .atomic)
    }
}
