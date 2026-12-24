import Foundation

extension Discover {

    /// How today's album lies on Home: a low card, its cover beside its words. With room to spare it goes on to how its story
    /// begins and what the critics gave it. Mirrors `Banner` in `linux/shared/src/discover/board.rs`.
    public struct Banner: Sendable, Hashable {

        /// A part of the card from its leading edge, in points.
        public struct Span: Sendable, Hashable {
            public var start: Double
            public var width: Double
        }

        public var pad: Double
        public var height: Double
        public var cover: Double
        public var words: Span
        /// Where its buttons begin: under the words, or in a narrow window under the cover.
        public var buttons: Double
        public var story: Span?
        public var score: Span?

        /// How wide its cover is at most, which is the size it is brought in ahead in.
        public static let widestCover = 148.0
        /// The narrowest banner whose buttons stand beside its cover, and the narrowest one that says the score beside its
        /// words.
        private static let flat = 520.0
        private static let scored = 640.0
        /// How wide the score is, how little the words and the story get, and how much of a story is still read with ease.
        private static let scoreRoom = 88.0
        private static let leastWords = 320.0
        private static let leastStory = 260.0
        private static let mostStory = 560.0
        /// What is between two parts.
        public static let between = 32.0

        public init(width: Double, hasStory: Bool, hasScore: Bool) {
            guard width >= Self.flat else {
                (pad, height, cover) = (16, 190, 108)
                buttons = pad
                words = Span(start: 2 * pad + cover, width: width - 3 * pad - cover)
                return
            }
            (pad, cover) = (18, Self.widestCover)
            height = 2 * pad + cover
            let start = pad + cover + 22
            buttons = start
            var end = width - pad
            if hasScore, width >= Self.scored {
                score = Span(start: end - Self.scoreRoom, width: Self.scoreRoom)
                end -= Self.scoreRoom + Self.between
            }
            let told = min((end - start) * 0.54, end - start - Self.leastWords - Self.between, Self.mostStory)
            if hasStory, told >= Self.leastStory {
                story = Span(start: end - told, width: told)
                end -= told + Self.between
            }
            words = Span(start: start, width: end - start)
        }

        /// Whether the buttons stand beside the cover.
        public var isFlat: Bool { buttons > pad }
    }
}
