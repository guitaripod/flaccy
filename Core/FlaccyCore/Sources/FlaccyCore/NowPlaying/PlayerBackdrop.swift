import Foundation

/// How much of the music a background picked for Now Playing stands behind.
public enum BackdropScope: String, CaseIterable, Sendable {
    case album
    case artist
    case everything

    /// The scopes from the one that decides first to the one that decides last.
    static let byPrecedence: [BackdropScope] = [.album, .artist, .everything]

    /// The scopes that decide before this one, which a pick for this one has to clear to be seen.
    public var narrower: [BackdropScope] {
        Array(Self.byPrecedence.prefix { $0 != self })
    }
}

/// The song a background is shown behind, as the keys its choices are kept under.
public struct BackdropSubject: Hashable, Sendable {

    public let artist: String
    public let album: String
    private let artistKey: String
    private let albumKey: String

    /// `credit` is who the release is by, which every song of a compilation shares.
    public init(artist: String, album: String, credit: String) {
        self.artist = ArtistNames.act(artist)
        self.album = album
        artistKey = artist.isEmpty ? "" : ArtistNames.key(artist)
        let title = LibraryHygiene.albumTitleKey(album)
        albumKey = title.isEmpty ? "" : "\(title)\u{0}\(ArtistNames.key(credit.isEmpty ? artist : credit))"
    }

    public static func == (left: Self, right: Self) -> Bool {
        left.artistKey == right.artistKey && left.albumKey == right.albumKey
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(artistKey)
        hasher.combine(albumKey)
    }

    /// What a choice for `scope` is kept under, nil when the song names no artist or no album.
    public func key(_ scope: BackdropScope) -> String? {
        let key = switch scope {
        case .album: albumKey
        case .artist: artistKey
        case .everything: "*"
        }
        return key.isEmpty ? nil : key
    }

    public var scopes: [BackdropScope] {
        BackdropScope.byPrecedence.filter { key($0) != nil }
    }
}

/// What a person chose to see behind Now Playing.
public struct BackdropChoice: Equatable, Sendable {

    public enum Kind: String, Sendable {
        case picture
        /// The cover's colors alone.
        case colors
        /// The artist's photo again, where a wider choice would show something else.
        case automatic
    }

    public static let standardStrength = 50

    public var scope: BackdropScope
    public var kind: Kind
    /// How clearly the picture shows, from 0 to 100.
    public var strength: Int
    /// Who made the picture and where it was found, for the line under the slider.
    public var credit: String
    public var page: String

    public init(
        scope: BackdropScope, kind: Kind, strength: Int = standardStrength, credit: String = "", page: String = ""
    ) {
        self.scope = scope
        self.kind = kind
        self.strength = min(max(strength, 0), 100)
        self.credit = credit
        self.page = page
    }

    /// The choice that decides among those kept for a song: its album's, else its artist's, else the one for everything.
    public static func deciding(among choices: [BackdropChoice]) -> BackdropChoice? {
        BackdropScope.byPrecedence.lazy.compactMap { scope in choices.first { $0.scope == scope } }.first
    }
}

/// How strongly the picture and the cover's colors over it are drawn.
public struct BackdropLook: Equatable, Sendable {

    public let picture: Double
    public let colors: Double

    /// The faint artist photo nobody asked for.
    public static let automatic = BackdropLook(picture: 0.55, colors: 0.72)

    private static let faintest = automatic
    private static let clearest = BackdropLook(picture: 0.95, colors: 0.18)
    /// The most light a picture may add behind white words.
    private static let mostLight = 0.32

    /// A picked picture at `strength` of 100. A bright one is held back, so the title and the lyrics stay readable over snow
    /// or a white wall. `brightness` is the picture's mean, from 0 to 1.
    public static func picked(strength: Int, brightness: Double) -> BackdropLook {
        let share = Double(min(max(strength, 0), 100)) / 100
        let colors = faintest.colors + (clearest.colors - faintest.colors) * share
        let picture = faintest.picture + (clearest.picture - faintest.picture) * share
        let ceiling = mostLight / max(brightness * (1 - colors), 0.001)
        return BackdropLook(picture: min(picture, ceiling), colors: colors)
    }

    /// The part of the picture's own light that reaches the screen.
    public var clarity: Double { picture * (1 - colors) }
}
