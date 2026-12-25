import FlaccyCore
import Foundation

/// What can be done with an album of Discover's wherever it stands, the same on the iPhone, the iPad and the Mac. Each of
/// them opens its own pages, says things its own way and shows these in its own menus.
final class DiscoverDeeds {

    /// An entry of an album's menu.
    enum Deed {
        case play
        case openShelved
        case want(Bool)
        case own(Bool)
        case get
        case hear(isOn: Bool)
        case openArtist
        case share
        case dismiss

        var title: String {
            switch self {
            case .play: DiscoverCopy.play
            case .openShelved: String(localized: "Go to Album")
            case .want(let isWanted): DiscoverCopy.want(!isWanted)
            case .own(let isHeld): DiscoverCopy.own(!isHeld)
            case .get: DiscoverCopy.getIt
            case .hear(let isOn): isOn ? String(localized: "Pause Preview") : String(localized: "Play Preview")
            case .openArtist: String(localized: "Go to Artist")
            case .share: String(localized: "Share")
            case .dismiss: DiscoverCopy.notInterested
            }
        }

        var symbol: String {
            switch self {
            case .play: "play.fill"
            case .openShelved: "square.stack"
            case .want(let isWanted): isWanted ? "plus.circle" : "minus.circle"
            case .own(let isHeld): isHeld ? "opticaldisc" : "xmark.circle"
            case .get: "arrow.down.to.line"
            case .hear(let isOn): isOn ? "pause.fill" : "play.circle"
            case .openArtist: "music.mic"
            case .share: "square.and.arrow.up"
            case .dismiss: "hand.thumbsdown"
            }
        }
    }

    private let store: DiscoverStore
    private var hearing: Task<Void, Never>?

    /// Tells the person something in passing, and whether it is something done.
    var say: (_ words: String, _ isDone: Bool) -> Void = { _, _ in }
    /// Tells them something that can be taken back.
    var offerBack: (_ words: String, _ takeBack: @escaping () -> Void) -> Void = { _, _ in }

    init(store: DiscoverStore = .shared) {
        self.store = store
    }

    var world: Discover.World? { store.edition?.world }

    /// What the main button of an album does: plays one the library has, takes the mark off one that is owned elsewhere, and
    /// puts any other on the Wantlist or takes it off.
    static func main(at place: Discover.Place) -> Deed {
        switch place {
        case .owned: .play
        case .held: .own(false)
        case .part, .wanted, .none: .want(place != .wanted)
        }
    }

    /// The menu of an album wherever it stands, in groups. `isOnItsPage` leaves out what its page shows as buttons.
    func menu(for album: Discover.Album, isOnItsPage: Bool = false) -> [[Deed]] {
        let place = store.standing(of: album)
        var first: [Deed] = []
        if place == .owned {
            first = [.play, .openShelved]
            if !isOnItsPage, store.isToBeBettered(album) { first.append(.get) }
        } else {
            if !isOnItsPage, place != .held { first.append(.want(place != .wanted)) }
            first.append(.own(place != .held))
            if !isOnItsPage { first.append(.get) }
        }
        if album.apple > 0, !isOnItsPage { first.append(.hear(isOn: isHeard(album))) }
        let canRefuse = !place.isTheirs && !album.isOnlyApples
        return [first, [.openArtist, .share], canRefuse ? [.dismiss] : []].filter { !$0.isEmpty }
    }

    func want(_ album: Discover.Album, _ isWanted: Bool) {
        store.want(album, isWanted)
        if isWanted { FlaccyLifestream.used(.discoverWant) }
        say(isWanted ? String(localized: "Added to Wantlist") : String(localized: "Removed from Wantlist"), isWanted)
    }

    /// Marks an album as one the person owns outside of the library, or takes that back, either with a way back.
    func own(_ album: Discover.Album, _ isHeld: Bool) {
        let takeBack = store.own(album, isHeld)
        offerBack(DiscoverCopy.marked(album.title, isHeld), takeBack)
    }

    /// The library's own copy of an album, when it has one.
    func shelved(_ album: Discover.Album) -> Album? { store.shelved(album) }

    func play(_ album: Discover.Album) {
        guard let own = store.shelved(album) else { return }
        PreviewPlayer.shared.stop()
        AudioPlayer.shared.play(own.tracks, startingAt: 0)
    }

    /// Plays half a minute of every song in a row, or pauses and goes on when it is this album that is on.
    func hear(_ album: Discover.Album) {
        hearing?.cancel()
        guard !PreviewPlayer.shared.isOn(album: album.id) else {
            PreviewPlayer.shared.obey(.toggle)
            return
        }
        hearing = Task {
            let samples = await DiscoverSamples.shared.samples(of: album.apple)
            guard !Task.isCancelled else { return }
            let clips = samples.enumerated().compactMap { index, sample in Self.clip(sample, titled: sample.title, at: index, of: album) }
            if clips.isEmpty {
                say(String(localized: "Apple has no preview of “\(album.title)”"), false)
            } else {
                PreviewPlayer.shared.play(clips)
            }
        }
    }

    func isHeard(_ album: Discover.Album) -> Bool {
        PreviewPlayer.shared.isPlaying && PreviewPlayer.shared.isOn(album: album.id)
    }

    /// Half a minute of the song at `index` of an album, `nil` when Apple has none.
    static func clip(_ sample: Discover.Sample, titled title: String, at index: Int, of album: Discover.Album) -> PreviewPlayer.Clip? {
        URL(string: sample.url).map {
            PreviewPlayer.Clip(key: "\(album.id) \(index)", url: $0, title: title, artist: sample.credit.isEmpty ? album.credit : sample.credit, album: album)
        }
    }

    /// Says no to an album, with a way back.
    func dismiss(_ album: Discover.Album) {
        store.dismiss(album.id, true)
        offerBack(String(localized: "“\(album.title)” won't be picked for you again")) { [store] in store.dismiss(album.id, false) }
    }

    /// What is passed on: Flaccy's own page of the album, which opens it in whatever the other person listens with, or its
    /// name when Apple has no number for it.
    static func shared(_ album: Discover.Album) -> [Any] {
        guard album.apple > 0 else { return [String(localized: "\(album.title) by \(album.credit)")] }
        return [FlaccyLink(kind: .album, id: String(album.apple)).pageURL]
    }

    /// Who an album is by, as a page of theirs is opened: an artist the catalogue knows comes with their id, so a name two
    /// share still opens the right one.
    static func artist(of album: Discover.Album, in world: Discover.World?) -> (name: String, id: String?) {
        guard let world, world.place(album.id) != nil, let first = album.artists.first else { return (album.credit, nil) }
        let artist = world.catalog.artists[first]
        return (artist.name, artist.id.isEmpty ? nil : artist.id)
    }
}
