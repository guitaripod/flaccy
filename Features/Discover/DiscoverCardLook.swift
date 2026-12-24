import FlaccyCore

/// What a card of Discover's shows, worked out before it is drawn. The same on the iPhone, the iPad and the Mac.
nonisolated struct DiscoverCardLook: Hashable, Sendable {

    let card: Discover.Card
    let album: Discover.Album
    let words: DiscoverCardWords
    let place: Discover.Place

    init(_ card: Discover.Card, on kind: Discover.ShelfKind?, in world: Discover.World, _ person: Discover.Person, _ day: Discover.Day) {
        self.card = card
        album = world.album(card.album)
        words = DiscoverCardWords(card, on: kind, in: world, person, day)
        place = person.place(world, card.album)
    }

    /// An album only Apple's store has.
    init(unlisted album: Discover.Album, at place: Discover.Place) {
        card = Discover.Card(album: -1)
        self.album = album
        words = DiscoverCardWords(unlisted: album, at: place)
        self.place = place
    }
}
