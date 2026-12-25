import FlaccyCore
import Foundation

/// The words of Discover on the iPhone, the iPad and the Mac. Linux says the same in `linux/shared/src/discover/copy.rs`; keep
/// the two word for word.
nonisolated enum DiscoverCopy {

    static var discover: String { String(localized: "Discover") }
    static var claim: String { String(localized: "Find what to own next.") }
    static var invitation: String { String(localized: "One album a day, picked on this device from the music you play.") }
    static var todaysAlbum: String { String(localized: "Today's Album") }
    static var all: String { String(localized: "All") }
    static var seeAll: String { String(localized: "See All") }
    static var browseAll: String { String(localized: "Browse All") }
    static var getIt: String { String(localized: "Get It") }
    static var wantlist: String { String(localized: "Wantlist") }
    /// The Wantlist on a button beside a plus or a checkmark, where a language whose name for it is long has a shorter word.
    static var wantlistButton: String {
        String(localized: "discover.button.wantlist", defaultValue: "Wantlist", comment: "On a narrow button beside a plus or a checkmark: puts an album on the Wantlist")
    }
    static var play: String { String(localized: "Play") }
    static var notInterested: String { String(localized: "Not Interested") }
    static var inYourLibrary: String { String(localized: "In Your Library") }
    static var notInYourLibrary: String { String(localized: "Not in Your Library") }
    /// The mark of an album the person owns elsewhere.
    static let heldSymbol = "opticaldisc.fill"
    /// What the main button of an album says once the person marked it as theirs.
    static var owned: String { String(localized: "discover.owned", defaultValue: "Owned", comment: "Button on an album the person said they own on a disc or elsewhere") }
    static var youOwnThis: String { String(localized: "You Own This") }
    /// What marking an album as owned does, under the words that do it.
    static var ownLine: String { String(localized: "Discover won't offer it to you again") }
    static var onYourWantlist: String { String(localized: "On Your Wantlist") }
    static var searchPrompt: String { String(localized: "Albums and artists") }
    static var searchDiscover: String { String(localized: "Search Discover") }
    static var searchDetail: String { String(localized: "Find music that isn't in your library yet.") }

    static func want(_ isWanted: Bool) -> String {
        isWanted ? String(localized: "Remove from Wantlist") : String(localized: "Add to Wantlist")
    }

    /// What tells Flaccy of an album owned elsewhere, and takes that back.
    static func own(_ isHeld: Bool) -> String {
        isHeld ? String(localized: "I Don't Own This") : String(localized: "I Own This")
    }

    /// What is said once an album was marked as owned, or no longer is.
    static func marked(_ title: String, _ isHeld: Bool) -> String {
        isHeld ? String(localized: "“\(title)” is marked as owned") : String(localized: "“\(title)” is no longer marked as owned")
    }

    /// What the button in a cover's corner does.
    static func corner(_ place: Discover.Place) -> String {
        switch place {
        case .owned: play
        case .held: own(true)
        case .wanted: want(true)
        case .part, .none: want(false)
        }
    }

    static func family(_ family: Discover.Family) -> String {
        switch family {
        case .rock: String(localized: "Rock")
        case .pop: String(localized: "Pop")
        case .hiphop: String(localized: "Hip-Hop")
        case .alternative: String(localized: "Alternative")
        case .electronic: String(localized: "Electronic")
        case .soul: String(localized: "Soul & R&B")
        case .metal: String(localized: "Metal")
        case .jazz: String(localized: "Jazz")
        case .folk: String(localized: "Folk")
        case .punk: String(localized: "Punk")
        case .country: String(localized: "discover.family.country", defaultValue: "Country", comment: "Country music, the genre")
        case .classical: String(localized: "Classical")
        case .latin: String(localized: "Latin")
        case .blues: String(localized: "Blues")
        case .reggae: String(localized: "Reggae")
        case .world: String(localized: "discover.family.world", defaultValue: "World", comment: "World music, the genre")
        case .soundtrack: String(localized: "Soundtracks")
        }
    }

    static func kind(_ kind: Discover.Kind) -> String {
        switch kind {
        case .album: String(localized: "Album")
        case .ep: String(localized: "EP")
        case .live: String(localized: "Live Album")
        case .compilation: String(localized: "Compilation")
        case .soundtrack: String(localized: "Soundtrack")
        case .mixtape: String(localized: "Mixtape")
        case .remix: String(localized: "Remix Album")
        }
    }

    static func sort(_ sort: Discover.Sort) -> String {
        switch sort {
        case .listed: String(localized: "Suggested Order")
        case .bestReviewed: String(localized: "Best Reviewed")
        case .bestKnown: String(localized: "Best Known")
        case .newest: String(localized: "Newest First")
        case .oldest: String(localized: "Oldest First")
        }
    }

    /// "The 1970s".
    static func decade(_ decade: Int) -> String {
        String(localized: "The \(decade.asYear())s")
    }

    static func albums(_ count: Int) -> String {
        count == 1 ? String(localized: "1 album") : String(localized: "\(count) albums")
    }

    static func songs(_ count: Int) -> String {
        count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
    }

    static func reviews(_ count: Int) -> String {
        count == 1 ? String(localized: "1 review") : String(localized: "\(count) reviews")
    }

    /// "10 songs" and "42 min", as much of it as is known.
    static func length(songs count: Int, seconds: Int) -> [String] {
        [count > 0 ? songs(count) : nil, seconds > 0 ? ArtistPageCopy.duration(TimeInterval(seconds)) : nil].compactMap(\.self)
    }

    static func ownedOf(_ have: Int, _ of: Int) -> String {
        String(localized: "You own \(have) of \(of)")
    }

    static func because(_ artist: String) -> String {
        String(localized: "Because you play \(artist)")
    }

    /// The same in fewer words.
    static func like(_ artist: String) -> String {
        String(localized: "Like \(artist)")
    }

    static func moreBy(_ artist: String) -> String {
        String(localized: "More by \(artist)")
    }
}

/// What a store is and gives.
nonisolated extension DiscoverCopy {

    static func gives(_ gives: Discover.Gives) -> String {
        switch gives {
        case .lossless: String(localized: "Lossless files")
        case .compressed: String(localized: "AAC files")
        case .free: String(localized: "Free and lossless")
        case .discs: String(localized: "CDs and vinyl")
        }
    }

    /// "Lossless files", and that the way there is a search when no page of the album's own is known.
    static func line(of offer: Discover.Offer) -> String {
        offer.isExact ? gives(offer.store.gives) : [gives(offer.store.gives), String(localized: "Search")].joinedByDots()
    }

    static var offersNote: String {
        String(localized: "Flaccy sells nothing here and takes no part in the sale. When the files are in your library, the album leaves your Wantlist by itself.")
    }
}

/// What a shelf is called and the line under its name.
nonisolated extension DiscoverCopy {

    static func title(of kind: Discover.ShelfKind, in world: Discover.World) -> String {
        switch kind {
        case .forYou: String(localized: "For You")
        case .fromYours: String(localized: "New from Your Artists")
        case .trending: String(localized: "Trending This Week")
        case .notable: String(localized: "New and Notable")
        case .because(let artist): String(localized: "Because You Play \(world.catalog.artists[artist].name)")
        case .critics(let year): String(localized: "Critics' Choice \(year.asYear())")
        case .soon: String(localized: "Coming Soon")
        case .missing: String(localized: "Missing from Your Shelves")
        case .bestSellers: String(localized: "Best Sellers")
        case .mostPlayed: String(localized: "discover.shelf.mostPlayed", defaultValue: "Most Played", comment: "A shelf of the albums played most on Apple Music in a country")
        case .prizes: String(localized: "Prize Winners")
        case .onThisDay: String(localized: "Released on This Day")
        case .gems: String(localized: "Hidden Gems")
        case .decades: String(localized: "Through the Decades")
        }
    }

    static func subtitle(of kind: Discover.ShelfKind, country: String) -> String {
        switch kind {
        case .forYou: String(localized: "Picked on this device from the music you play")
        case .fromYours: String(localized: "Out now or on the way")
        case .trending: String(localized: "What people read about on Wikipedia")
        case .notable: String(localized: "The best of the last sixty days")
        case .because: String(localized: "Heard with them, best reviewed first")
        case .critics: String(localized: "The best-reviewed albums of the year")
        case .soon: String(localized: "Announced albums, the next one first")
        case .missing: String(localized: "The best you don't have by artists you do")
        case .bestSellers: ["iTunes Store", name(ofCountry: country)].joinedByDots()
        case .mostPlayed: ["Apple Music", name(ofCountry: country)].joinedByDots()
        case .prizes: String(localized: "Every winner, the newest first")
        case .onThisDay: String(localized: "Round birthdays this week")
        case .gems: String(localized: "Loved by critics, heard by few")
        case .decades: String(localized: "The best reviewed of each")
        }
    }

    static func name(ofCountry code: String) -> String {
        Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    /// What a door to a prize or a decade is called.
    static func title(of leads: Discover.Door.Leads, in world: Discover.World) -> String {
        switch leads {
        case .prize(let place): world.catalog.prizes[place].title
        case .decade(let decade): Self.decade(decade)
        }
    }

    static func line(of door: Discover.Door) -> String {
        door.owned > 0 ? ownedOf(door.owned, door.albums) : albums(door.albums)
    }
}

/// Dates, as the person's own calendar and language have them.
nonisolated extension DiscoverCopy {

    /// "12 October 2007", "October 2007" or "2007", as far as the date is known.
    static func date(_ written: String) -> String {
        guard let date = moment(written) else { return written }
        switch written.utf8.count {
        case 10: return date.formatted(style.day().month(.wide).year())
        case 7: return date.formatted(style.month(.wide).year())
        default: return date.formatted(style.year())
        }
    }

    /// The day an album comes out, said shortly: "Today", "Tomorrow", "16 Jan", or "March" for one that has only a month.
    static func soon(_ written: String, on day: Discover.Day) -> String {
        guard written.utf8.count >= 7, let date = moment(written) else { return written }
        guard written.utf8.count == 10 else { return month(written, on: day) }
        if written == day.date { return String(localized: "Today") }
        if let today = moment(day.date), utc.date(byAdding: .day, value: 1, to: today) == date { return String(localized: "Tomorrow") }
        let isThisYear = written.prefix(4) == day.date.prefix(4)
        return date.formatted(isThisYear ? style.day().month(.abbreviated) : style.day().month(.abbreviated).year())
    }

    /// The month a date falls in, with its year when that is another one: "March", "January 2027".
    static func month(_ written: String, on day: Discover.Day) -> String {
        guard let date = moment(written) else { return written }
        return date.formatted(written.prefix(4) == day.date.prefix(4) ? style.month(.wide) : style.month(.wide).year())
    }

    /// What a calendar's leaf says: "16" under "Jan", or "Mar" alone when no day is known yet.
    static func leaf(_ written: String) -> (month: String, day: String?)? {
        guard written.utf8.count >= 7, let date = moment(written) else { return nil }
        return (date.formatted(style.month(.abbreviated)), written.utf8.count == 10 ? date.formatted(style.day()) : nil)
    }

    static func age(_ years: Int) -> String {
        String(localized: "\(years) years")
    }

    /// The dates of the catalogue are days and not moments, so they are read and written in one zone.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private static var style: Date.FormatStyle {
        Date.FormatStyle(calendar: utc, timeZone: .gmt)
    }

    private static func moment(_ written: String) -> Date? {
        let parts = written.split(separator: "-").compactMap { Int($0) }
        guard let year = parts.first else { return nil }
        return utc.date(from: DateComponents(year: year, month: parts.count > 1 ? parts[1] : 1, day: parts.count > 2 ? parts[2] : 1))
    }
}
