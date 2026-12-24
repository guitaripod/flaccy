import Foundation

extension Discover {

    /// What Discover does with the room it has, the same on every client: a bigger window shows more at once and never the
    /// same thing larger. Widths are of the content, in points.
    public enum Board {
        /// The least room a stage needs.
        public static let stageWidth = 1_100.0
        public static let stageHeight = 540.0
        /// From how tall on a page can spare today's album two more lines.
        static let tall = 700.0
        static let sideWidth = 700.0
        /// From how wide on a second, a third and a fourth list stand beside today's album, and two and three shelves share a
        /// line.
        static let lists = [1_600.0, 2_500.0, 3_200.0]
        static let lanes = [1_600.0, 3_200.0]
        /// The widest today's album gets beside its lists, which take what is over.
        static let mostToday = 1_480.0
        /// From how wide on an album's page has its other albums in a column of their own.
        static let wallWidth = 2_700.0
        /// How tall a line of the ranked list is.
        public static let placeHeight = 64.0
        /// How tall a list's heading is.
        static let headingHeight = 44.0
        /// The narrowest cover of shelves that share a line.
        static let leastCover = 164.0

        static func margin(_ width: Double) -> Double {
            width >= stageWidth ? 32 : width >= sideWidth ? 24 : 16
        }

        static func passed(_ steps: [Double], _ width: Double) -> Int {
            1 + steps.filter { width >= $0 }.count
        }
    }

    /// How the front page stands.
    public struct Front: Sendable, Hashable {
        /// What is left free on both sides.
        public var margin: Double
        /// What is between columns.
        public var gap: Double
        /// Today's album: as wide as the page, or its part of the stage.
        public var today: Double
        /// Whether today's album lies on its side, its cover beside its words.
        public var lies: Bool
        /// How many lists stand beside it: the ranking of what is trending, the calendar of what is coming, and more on the
        /// biggest displays. 0 when there is no stage.
        public var lists: Int
        /// How wide each of them is.
        public var list: Double
        /// How many albums each of them has room for.
        public var places: Int
        /// How many shelves share a line.
        public var lanes: Int
        /// How wide a cover is on a shelf.
        public var cover: Double
        /// How many lines of its story today's album has under its words where it lies and they leave no room beside them.
        public var lines: Int

        public init(width: Double, height: Double) {
            let hasStage = width >= Board.stageWidth && height >= Board.stageHeight
            lines = height >= Board.tall ? 4 : 2
            margin = Board.margin(width)
            gap = hasStage ? 28 : 16
            let usable = width - 2 * margin
            cover = width >= Board.lanes[0] ? 184 : width >= Board.sideWidth ? 172 : 152
            guard hasStage else {
                (today, lies, lists, list, places, lanes) = (usable, width >= Board.sideWidth, 0, 0, 0, 1)
                return
            }
            lists = Board.passed(Board.lists, width)
            let share = min(max(usable * (lists == 1 ? 0.3 : 0.25), 340), 480)
            today = min(usable - Double(lists) * (share + gap), Board.mostToday)
            list = (usable - today) / Double(lists) - gap
            places = Int(min(max(((height * 0.62 - Board.headingHeight) / Board.placeHeight).rounded(.down), 5), 10))
            lies = true
            lanes = Board.passed(Board.lanes, width)
        }

        /// Whether today's album stands on a stage beside its lists.
        public var hasStage: Bool { lists > 0 }

        /// How tall the stage is: as tall as its lists.
        public var stageHeight: Double {
            Board.headingHeight + Double(places) * Board.placeHeight
        }

        /// How wide each of the shelves that share a line is. `margin` is the page's own where a client keeps another one than
        /// the board's.
        public func lane(margin: Double? = nil) -> Double {
            let usable = today + Double(lists) * (list + gap) + 2 * (self.margin - (margin ?? self.margin))
            return (usable - gap * Double(lanes - 1)) / Double(lanes)
        }

        /// The part of a line that one of its shelves stands in, with what it leaves free before its first cover and after its
        /// last.
        public struct Lane: Sendable, Hashable {
            /// How far from the leading edge of the page it starts.
            public var start: Double
            public var width: Double
            public var leading: Double
            public var trailing: Double
        }

        /// Where the shelf at `place` of the `count` on one line stands, on a page `width` wide with these margins. Each has
        /// its lane and half the gap on both sides; the last takes what is left of the line.
        public func lane(_ place: Int, of count: Int, width: Double, leading: Double, trailing: Double) -> Lane {
            let inner = gap / 2
            let full = (width - leading - trailing - gap * Double(lanes - 1)) / Double(lanes)
            let start = place == 0 ? 0 : leading + Double(place) * (full + gap) - inner
            let before = place == 0 ? leading : inner
            guard place < count - 1 else { return Lane(start: start, width: width - start, leading: before, trailing: trailing) }
            return Lane(start: start, width: before + full + inner, leading: before, trailing: inner)
        }

        /// How wide a cover is on a shelf and what is between two, at least `between`. Where shelves share a line, whole covers
        /// fill each lane, so none ends in a sliver of one beside the next one's first.
        public func shelf(between: Double, margin: Double? = nil) -> (cover: Double, gap: Double) {
            guard lanes > 1 else { return (cover, between) }
            let room = lane(margin: margin)
            let count = max(((room + between) / (Board.leastCover + between)).rounded(.down), 2)
            let cover = ((room - between * (count - 1)) / count).rounded(.down)
            return (cover, (room - cover * count) / (count - 1))
        }
    }

    /// A part of an album's page.
    public enum Section: String, CaseIterable, Sendable {
        /// "You have played Radiohead 214 times and own 6 of their albums".
        case you
        case critics
        case tracks
        case story
        case people
        /// Chart peaks and certifications by country.
        case world
        case honours
        case details
        /// More by the artist.
        case more
        /// Heard with it.
        case near
    }

    /// How an album's page stands: its columns from the leading edge, each scrolling on its own under a header that stays.
    /// One column is a plain page.
    public struct Sheet: Sendable, Hashable {
        public var margin: Double
        public var gap: Double
        public var columns: [Column]

        public struct Column: Sendable, Hashable {
            public var width: Double
            public var sections: [Section]

            /// Whether it holds other albums alone, which then stand in a grid as wide as it is.
            public var isWall: Bool { sections.allSatisfy { $0 == .more || $0 == .near } }
        }

        public init(width: Double, height: Double) {
            guard width >= Board.stageWidth, height >= Board.stageHeight else {
                margin = width >= Board.sideWidth ? 24 : 16
                gap = 0
                columns = [Column(width: width - 2 * margin, sections: Section.allCases)]
                return
            }
            (margin, gap) = (32, 32)
            let usable = width - 2 * margin
            let aside = Column(width: min(max(usable * 0.28, 340), 480), sections: [.you, .critics, .world, .honours, .details])
            if width < 1_500 {
                columns = [Column(width: usable - aside.width - gap, sections: [.tracks, .story, .people, .more, .near]), aside]
            } else if width < 1_800 {
                let tracks = Column(width: min(max(usable * 0.3, 400), 560), sections: [.tracks])
                columns = [tracks, Column(width: usable - tracks.width - aside.width - 2 * gap, sections: [.story, .people, .more, .near]), aside]
            } else if width < Board.wallWidth {
                let tracks = Column(width: min(max(usable * 0.25, 420), 640), sections: [.tracks])
                let people = Column(width: min(max(usable * 0.17, 280), 420), sections: [.people])
                let story = Column(width: usable - tracks.width - people.width - aside.width - 3 * gap, sections: [.story, .more, .near])
                columns = [tracks, story, people, aside]
            } else {
                let tracks = Column(width: min(max(usable * 0.16, 440), 560), sections: [.tracks])
                let story = Column(width: min(max(usable * 0.22, 600), 760), sections: [.story])
                let people = Column(width: min(max(usable * 0.12, 320), 420), sections: [.people])
                let wall = Column(width: usable - tracks.width - story.width - people.width - aside.width - 4 * gap, sections: [.more, .near])
                columns = [tracks, story, people, aside, wall]
            }
        }
    }

    /// How a grid of albums stands: whether its filters have a column of their own and how the covers share the rest.
    public struct Grid: Sendable, Hashable {
        public var margin: Double
        public var gap: Double
        /// The column of filters, 0 when they are behind a button.
        public var filters: Double
        public var columns: Int
        public var cover: Double

        /// A grid without filters, as a search shows, leaves the whole width to its covers.
        public init(width: Double, hasFilters: Bool = true) {
            margin = Board.margin(width)
            gap = width >= Board.sideWidth ? 20 : 14
            filters = hasFilters && width >= Board.stageWidth ? 248 : 0
            let usable = width - 2 * margin - (filters > 0 ? filters + 32 : 0)
            (columns, cover) = Self.filling(usable, least: width >= Board.sideWidth ? 164 : 148, gap: gap)
        }

        /// A grid in a column of a page, which has no margins of its own.
        public init(within room: Double) {
            (margin, gap, filters) = (0, 20, 0)
            (columns, cover) = Self.filling(room, least: 164, gap: gap)
        }

        /// As many covers as fit at their least size, grown to fill the room.
        private static func filling(_ room: Double, least: Double, gap: Double) -> (columns: Int, cover: Double) {
            let columns = max(Int(((room + gap) / (least + gap)).rounded(.down)), 2)
            return (columns, ((room - gap * Double(columns - 1)) / Double(columns)).rounded(.down))
        }
    }
}
