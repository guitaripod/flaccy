import Foundation

extension Discover {

    /// The album of one day on its own, as Home shows it: without the catalogue and without a network, with the artist of
    /// theirs that led to it. A week of them is picked ahead, so every morning finds one waiting.
    public struct Leaf: Codable, Sendable, Hashable {

        /// How many days have their album picked, today being the first of them.
        public static let days: Int64 = 7

        /// The listening day it is for.
        public var day: Int64
        /// Its id in the catalogue.
        public var id: String
        public var title: String
        public var credit: String
        public var date: String
        /// What the first of its genres is called, empty when it has none.
        public var genre: String
        public var score: Int
        public var reviews: Int
        public var apple: Int64
        public var art: String
        public var colour: UInt32
        /// The artist that led to it by name, empty when nobody did.
        public var because: String
        /// The same artist by their id in the catalogue.
        public var becauseID: String

        public init(
            day: Int64 = 0, id: String = "", title: String = "", credit: String = "", date: String = "", genre: String = "", score: Int = 0, reviews: Int = 0,
            apple: Int64 = 0, art: String = "", colour: UInt32 = 0, because: String = "", becauseID: String = ""
        ) {
            self.day = day
            self.id = id
            self.title = title
            self.credit = credit
            self.date = date
            self.genre = genre
            self.score = score
            self.reviews = reviews
            self.apple = apple
            self.art = art
            self.colour = colour
            self.because = because
            self.becauseID = becauseID
        }

        public init(_ world: World, _ pick: Pick, day: Int64) {
            let album = world.album(pick.album)
            let artist = pick.because.map { world.catalog.artists[$0] }
            self.init(
                day: day, id: album.id, title: album.title, credit: album.credit, date: album.date, genre: album.genres.first.map { world.catalog.genres[$0].name } ?? "",
                score: album.score, reviews: album.reviews, apple: album.apple, art: album.art, colour: album.colour, because: artist?.name ?? "", becauseID: artist?.id ?? ""
            )
        }

        /// The album as every other part of Discover knows one, with none of its artists and genres: those are places in a
        /// catalogue, and this has none.
        public var album: Album {
            Album(id: id, title: title, credit: credit, date: date, score: score, reviews: reviews, apple: apple, art: art, colour: colour)
        }

        /// "2007 · Art Rock", as much of it as is known.
        public var facts: String {
            let year = album.year
            return [year > 0 ? String(year) : "", genre].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        }

        /// The albums of the week from `day` on, `pick` being the one of `day` itself. None of them comes twice, and none is
        /// one of `past`.
        public static func week(_ world: World, _ person: Person, from day: Day, pick: Pick, past: Set<String>) -> [Leaf] {
            var leaves = [Leaf(world, pick, day: day.number)]
            var gone = past
            for number in day.number + 1..<day.number + days {
                if let last = leaves.last { gone.insert(last.id) }
                guard let pick = Taste.today(world, person, Day(date: Dates.written(Int(number)), number: number), past: gone) else { break }
                leaves.append(Leaf(world, pick, day: number))
            }
            return leaves
        }
    }
}
