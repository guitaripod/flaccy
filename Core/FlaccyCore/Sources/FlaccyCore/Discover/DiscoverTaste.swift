import Foundation

extension Discover {

    /// An album picked for someone, and the artist of theirs that led to it.
    public struct Pick: Sendable, Hashable {
        public var album: Int
        public var because: Int?
        public var score: Double

        public init(album: Int, because: Int?, score: Double) {
            self.album = album
            self.because = because
            self.score = score
        }
    }

    /// What suits a person, worked out on their own device from the catalogue and what they play. An artist is drawn in by
    /// everyone the person plays who is heard with them, the ones they play most pulling hardest; the album offered is
    /// that artist's best by the critics and by how well known it is; and the day's draw keeps the hand fresh without ever
    /// offering a poor one.
    public enum Taste {

        /// How many of the artists drawn in the hand is dealt from.
        private static let deckSize = 160
        /// How often one artist of theirs may be the reason in a hand.
        private static let sameReason = 3
        /// The fewest albums a shelf stands with.
        public static let fewest = 4
        /// How long an album stays new, in days.
        private static let new = 120
        /// How long today's album stays away once it has been shown, in days.
        public static let returnsAfter = 90

        /// How good an album is out of 1, by the critics and by how many know it. One the critics passed over counts as a
        /// middling one.
        public static func quality(_ album: Album) -> Double {
            let critics = album.score == 0 ? 0.4 : min(max((album.standing - 62) / 28, 0), 1)
            return 0.7 * critics + 0.3 * Double(album.popularity) / 100
        }

        /// An artist the person's own artists lead to.
        private struct Tie {
            var artist: Int
            var strength: Double
            var because: Int
            var strongest: Double
        }

        /// A value's cube, multiplied out so both halves come to the same last digit.
        private static func cube(_ value: Double) -> Double {
            value * value * value
        }

        /// How hard an artist pulls on those heard with them. The steep curve is what lets the thirty artists somebody
        /// lives with outweigh seven hundred they have a song by.
        private static func pull(_ known: Standing) -> Double {
            cube(known.weight)
        }

        /// How often a day's draw puts something ahead that is this good. As steep as it is, a poor one never leads.
        private static func chance(_ quality: Double) -> Double {
            cube(quality) * cube(quality)
        }

        /// Everyone heard with the person's artists, the most strongly drawn in first.
        private static func ties(_ world: World, _ person: Person) -> [Tie] {
            var found: [Int: Tie] = [:]
            for (artist, known) in person.artists.sorted(by: { $0.key < $1.key }) {
                let pull = pull(known)
                for near in world.catalog.artists[artist].near {
                    let share = pull * Double(near.closeness) / 99
                    var tie = found[near.artist] ?? Tie(artist: near.artist, strength: 0, because: artist, strongest: 0)
                    tie.strength += share
                    if share > tie.strongest { (tie.because, tie.strongest) = (artist, share) }
                    found[near.artist] = tie
                }
            }
            return found.values.sorted { ($0.strength, $1.artist) > ($1.strength, $0.artist) }
        }

        /// Whether the person knows an artist well enough that offering them is not news: an album of theirs in the
        /// library, a handful of songs or a score of plays.
        private static func isFamiliar(_ world: World, _ person: Person, _ artist: Int) -> Bool {
            if let known = person.artists[artist], known.songs >= 5 || known.plays >= 20 { return true }
            return world.albums(of: artist).contains { person.owned[$0] != nil }
        }

        /// The album of an artist's to offer today: one of their three best that are out and not the person's already,
        /// the better ones more often.
        private static func choice(_ world: World, _ person: Person, _ artist: Int, _ day: Day) -> Int? {
            let works = works(world, artist, day).filter(person.mayBeOffered)
            let best = Array(rated(world, works).prefix(3))
            return DayStableOrder.ordered(best, day: day.number, name: { world.album($0.album).id }, weight: { chance($0.quality) }).first?.album
        }

        /// The albums an artist leads that are works of their own and out by `day`.
        private static func works(_ world: World, _ artist: Int, _ day: Day) -> [Int] {
            world.albums(of: artist).filter { place in
                let album = world.album(place)
                return album.kind.isAWork && album.artists[0] == artist && !album.isComing(day.date)
            }
        }

        /// Albums with how good each is, the best first.
        private static func rated(_ world: World, _ albums: [Int]) -> [(album: Int, quality: Double)] {
            albums.map { (album: $0, quality: quality(world.album($0))) }.sorted { ($0.quality, $1.album) > ($1.quality, $0.album) }
        }

        /// How strongly an album is offered: by how near its artist is to the person's own and how good it is.
        private static func worth(_ world: World, _ album: Int, nearness: Double) -> Double {
            nearness.squareRoot() * (0.25 + 0.75 * quality(world.album(album)))
        }

        /// Albums by artists new to the person, one each, best first and a fresh hand every day.
        public static func forYou(_ world: World, _ person: Person, _ day: Day, most: Int) -> [Pick] {
            var deck: [Pick] = []
            var strongest = 0.0
            for tie in ties(world, person) {
                if deck.count == deckSize { break }
                guard !isFamiliar(world, person, tie.artist), let album = choice(world, person, tie.artist, day) else { continue }
                if deck.isEmpty { strongest = tie.strength }
                deck.append(Pick(album: album, because: tie.because, score: worth(world, album, nearness: tie.strength / strongest)))
            }
            var reasons: [Int?: Int] = [:]
            var albums: Set<Int> = []
            var hand: [Pick] = []
            for pick in DayStableOrder.ordered(deck, day: day.number, name: { world.album($0.album).id }, weight: { chance($0.score) }) where hand.count < most {
                reasons[pick.because, default: 0] += 1
                if reasons[pick.because, default: 0] <= sameReason, albums.insert(pick.album).inserted { hand.append(pick) }
            }
            return hand
        }

        /// Up to `shelves` artists played of late, each with albums by those heard with them that are not in `shown`.
        public static func because(_ world: World, _ person: Person, _ day: Day, shelves: Int, most: Int, shown: Set<Int>) -> [(artist: Int, picks: [Pick])] {
            let seeds = person.artists.filter { world.catalog.artists[$0.key].near.count >= 2 * fewest }.sorted { one, other in
                (min(one.value.recent, 1), one.value.weight, other.key) > (min(other.value.recent, 1), other.value.weight, one.key)
            }
            let drawn = DayStableOrder.ordered(Array(seeds.prefix(12)), day: day.number, name: { world.catalog.artists[$0.key].id }) { seed in
                seed.value.weight * Double(1 + seed.value.recent)
            }
            var shown = shown
            var found: [(artist: Int, picks: [Pick])] = []
            for (artist, _) in drawn where found.count < shelves {
                let picks = around(artist, world, person, day).filter { !shown.contains($0.album) }.prefix(most)
                guard picks.count >= fewest else { continue }
                shown.formUnion(picks.map(\.album))
                found.append((artist, Array(picks)))
            }
            return found
        }

        /// An album by everyone heard with an artist, the best and closest first and none twice.
        private static func around(_ artist: Int, _ world: World, _ person: Person, _ day: Day) -> [Pick] {
            let picks = world.catalog.artists[artist].near.compactMap { near -> Pick? in
                guard let album = choice(world, person, near.artist, day) else { return nil }
                return Pick(album: album, because: artist, score: worth(world, album, nearness: Double(near.closeness) / 99))
            }
            return bestFirst(picks)
        }

        /// The strongest first and no album twice.
        private static func bestFirst(_ picks: [Pick]) -> [Pick] {
            var albums: Set<Int> = []
            return picks.sorted { ($0.score, $1.album) > ($1.score, $0.album) }.filter { albums.insert($0.album).inserted }
        }

        /// The best album by each artist the person has albums of that is not among them, with how many of the artist's
        /// they have and how many there are.
        public static func missing(_ world: World, _ person: Person, _ day: Day, most: Int) -> [(pick: Pick, have: Int, of: Int)] {
            var found: [Int: (pick: Pick, have: Int, of: Int)] = [:]
            for (artist, known) in person.artists {
                let works = works(world, artist, day)
                let have = works.count { person.owned[$0] != nil }
                guard have > 0, let best = rated(world, works.filter(person.mayBeOffered)).first else { continue }
                found[best.album] = (Pick(album: best.album, because: artist, score: known.weight * best.quality), have, works.count)
            }
            return bestFirst(found.values.map(\.pick)).prefix(most).compactMap { found[$0.album] }
        }

        /// An artist's own records that are not in the person's library, the best first, without those they said no to.
        public static func lacking(_ world: World, _ person: Person, of artist: Int) -> [Int] {
            let records = world.albums(of: artist).filter { place in
                let album = world.album(place)
                return album.kind.isAWork && album.artists[0] == artist && person.owned[place] == nil && !person.dismissed.contains(place)
            }
            return rated(world, records).map(\.album)
        }

        /// The other albums of an album's artists, the newest first.
        public static func others(_ world: World, _ album: Int) -> [Int] {
            let found = Set(world.album(album).artists.flatMap(world.albums(of:))).subtracting([album])
            return found.map { (date: world.album($0).date, place: $0) }.sorted { ($0.date, $1.place) > ($1.date, $0.place) }.map(\.place)
        }

        /// The best album by everyone heard with `artists`, the closest and best first. The same for everybody: what the
        /// person has is among them.
        public static func heardWith(_ world: World, _ artists: [Int], _ day: Day, most: Int) -> [Int] {
            let picks = artists.flatMap { world.catalog.artists[$0].near }.filter { !artists.contains($0.artist) }.compactMap { near -> Pick? in
                guard let best = rated(world, works(world, near.artist, day)).first?.album else { return nil }
                return Pick(album: best, because: nil, score: worth(world, best, nearness: Double(near.closeness) / 99))
            }
            return bestFirst(picks).prefix(most).map(\.album)
        }

        /// What the person's own artists have out lately, the newest first, and then what they have announced, the
        /// soonest first.
        public static func fromYours(_ world: World, _ person: Person, _ day: Day, most: Int) -> [Pick] {
            var found: [(isAhead: Int, days: Int, pick: Pick)] = []
            var seen: Set<Int> = []
            for (artist, known) in person.artists.sorted(by: { $0.key < $1.key }) where known.songs > 0 || known.plays >= 3 {
                for album in world.albums(of: artist) {
                    guard let ahead = Dates.ahead(world.album(album).date, of: day.date), ahead >= -new, person.mayBeOffered(album), seen.insert(album).inserted else { continue }
                    found.append((ahead > 0 ? 1 : 0, abs(ahead), Pick(album: album, because: artist, score: known.weight)))
                }
            }
            return found.sorted { ($0.isAhead, $0.days, $0.pick.album) < ($1.isAhead, $1.days, $1.pick.album) }.prefix(most).map(\.pick)
        }

        /// Today's album: the best the person's own music leads to that was not one of `past`, the ids of those of the
        /// last ninety days. Without enough to go by, the first of what people are reading about.
        public static func today(_ world: World, _ person: Person, _ day: Day, past: Set<String>) -> Pick? {
            func fits(_ place: Int) -> Bool {
                let album = world.album(place)
                return !past.contains(album.id) && !album.art.isEmpty && (album.score >= 75 || (album.score == 0 && album.popularity >= 60))
            }
            if person.isKnown {
                var albums: Set<Int> = []
                let gaps = missing(world, person, day, most: 12).map { Pick(album: $0.pick.album, because: $0.pick.because, score: 0.6 * quality(world.album($0.pick.album))) }
                let pool = (forYou(world, person, day, most: 40) + gaps).filter { fits($0.album) && albums.insert($0.album).inserted }
                if let pick = DayStableOrder.ordered(pool, day: day.number, name: { "today \(world.album($0.album).id)" }, weight: { cube($0.score) }).first { return pick }
            }
            let trending = world.catalog.lists["trending"] ?? []
            return trending.first { fits($0.album) && !world.album($0.album).isComing(day.date) && person.mayBeOffered($0.album) }
                .map { Pick(album: $0.album, because: nil, score: quality(world.album($0.album))) }
        }
    }
}
