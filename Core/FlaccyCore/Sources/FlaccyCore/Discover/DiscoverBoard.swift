import Foundation

extension Discover {

    /// What Discover does with the room it has, the same on every client: a bigger window shows more at once and never the
    /// same thing larger. Widths are of the content, in points.
    public enum Board {
        /// The least room a stage needs.
        public static let stageWidth = 1_100.0
        public static let stageHeight = 620.0
        static let calendarWidth = 1_600.0
        static let sideWidth = 700.0
        /// How tall a line of the ranked list is.
        public static let placeHeight = 64.0
        /// How tall the ranked list's heading is.
        static let headingHeight = 44.0

        static func margin(_ width: Double) -> Double {
            width >= stageWidth ? 32 : width >= sideWidth ? 24 : 16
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
        /// The ranked list of what is trending beside it, 0 when there is no stage.
        public var ranked: Double
        /// How many of the ranking fit beside today's album.
        public var places: Int
        /// The calendar of what is coming beside that, 0 when there is no room.
        public var calendar: Double
        /// How many shelves share a line.
        public var lanes: Int
        /// How wide a cover is on a shelf.
        public var cover: Double

        public init(width: Double, height: Double) {
            let hasStage = width >= Board.stageWidth && height >= Board.stageHeight
            margin = Board.margin(width)
            gap = hasStage ? 28 : 16
            let usable = width - 2 * margin
            cover = width >= Board.calendarWidth ? 184 : width >= Board.sideWidth ? 172 : 152
            guard hasStage else {
                (today, lies, ranked, places, calendar, lanes) = (usable, width >= Board.sideWidth, 0, 0, 0, 1)
                return
            }
            calendar = width >= Board.calendarWidth ? min(max(usable * 0.22, 320), 460) : 0
            ranked = min(max(usable * 0.3, 340), 520)
            today = usable - ranked - gap - (calendar > 0 ? calendar + gap : 0)
            places = Int(min(max(((height * 0.62 - Board.headingHeight) / Board.placeHeight).rounded(.down), 5), 10))
            lies = true
            lanes = width >= Board.calendarWidth ? 2 : 1
        }

        /// Whether today's album stands on a stage with the ranking beside it.
        public var hasStage: Bool { ranked > 0 }

        /// How tall the stage is: as tall as its ranked list.
        public var stageHeight: Double {
            Board.headingHeight + Double(places) * Board.placeHeight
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
            } else {
                let tracks = Column(width: min(max(usable * 0.25, 420), 640), sections: [.tracks])
                let people = Column(width: min(max(usable * 0.17, 280), 420), sections: [.people])
                let story = Column(width: usable - tracks.width - people.width - aside.width - 3 * gap, sections: [.story, .more, .near])
                columns = [tracks, story, people, aside]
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

        public init(width: Double) {
            margin = Board.margin(width)
            gap = width >= Board.sideWidth ? 20 : 14
            filters = width >= Board.stageWidth ? 248 : 0
            let usable = width - 2 * margin - (filters > 0 ? filters + 32 : 0)
            let least = width >= Board.sideWidth ? 164.0 : 148.0
            columns = max(Int(((usable + gap) / (least + gap)).rounded(.down)), 2)
            cover = ((usable - gap * Double(columns - 1)) / Double(columns)).rounded(.down)
        }
    }
}
