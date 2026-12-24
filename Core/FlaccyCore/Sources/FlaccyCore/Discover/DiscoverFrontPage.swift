import Foundation

extension Discover {

    /// What stands on Discover's page from the top, for the room it has, the chip that is on and what the person may see.
    public struct FrontPage: Sendable {

        /// A part of the page, from the top down.
        public enum Block: Hashable, Sendable {
            /// Why the page is an old one.
            case notice
            /// The place of today's album while the whole catalogue is still on its way.
            case waiting
            case today
            case chips
            /// In place of the personal shelves once the free days are over.
            case locked
            /// In their place while there is too little music to go by.
            case unknown
            case shelf(ShelfKind)
            case browse
            case sources
        }

        public var page: Page
        /// The year the critics' list is of.
        public var criticsYear: Int
        /// Whether the whole catalogue is here, and not the day's feed alone.
        public var isWhole: Bool
        /// Whether there is enough music to pick by.
        public var isKnown: Bool
        /// Whether the server could not be asked for a newer page.
        public var isOld: Bool
        /// Whether the personal shelves are the person's to see.
        public var isOpen: Bool

        public init(page: Page, criticsYear: Int, isWhole: Bool, isKnown: Bool, isOld: Bool, isOpen: Bool) {
            self.page = page
            self.criticsYear = criticsYear
            self.isWhole = isWhole
            self.isKnown = isKnown
            self.isOld = isOld
            self.isOpen = isOpen
        }

        /// The shelves the person may see.
        private var open: [Shelf] {
            page.shelves.filter { isOpen || !$0.kind.isPersonal }
        }

        /// Whether today's album has a place on the page: it is picked, or it will be once the whole catalogue is here.
        private var hasToday: Bool { page.today != nil || !isWhole }

        /// What stands beside today's album in a big window: a ranking, what is coming by its days, and on the biggest
        /// displays what the critics chose and what sells. Each place takes the next best shelf when the chip leaves too
        /// little of its own.
        public func stage(on front: Front) -> [Shelf] {
            guard hasToday else { return [] }
            let critics = ShelfKind.critics(criticsYear)
            let wishes: [[ShelfKind]] = [
                [.trending, .bestSellers, .mostPlayed, critics, .notable],
                [.soon, .notable, critics, .onThisDay],
                [critics, .bestSellers, .mostPlayed, .notable, .onThisDay],
                [.bestSellers, .mostPlayed, .notable, .onThisDay],
            ]
            var left = open
            var stage: [Shelf] = []
            for wish in wishes.prefix(front.lists) {
                guard let kind = wish.first(where: { kind in left.contains { $0.kind == kind } }) else { continue }
                stage += left.filter { $0.kind == kind }
                left.removeAll { $0.kind == kind }
            }
            return stage
        }

        /// What stands on the page where it stands as `front` says. What the stage shows is not shown again under it.
        public func blocks(on front: Front) -> [Block] {
            var blocks: [Block] = isOld ? [.notice] : []
            if hasToday { blocks.append(page.today == nil ? .waiting : .today) }
            blocks.append(.chips)
            if !isOpen, page.personal > 0 {
                blocks.append(.locked)
            } else if !isKnown, isWhole {
                blocks.append(.unknown)
            }
            let taken = Set(stage(on: front).map(\.kind))
            blocks += open.map(\.kind).filter { !taken.contains($0) }.map(Block.shelf)
            return blocks + [.browse, .sources]
        }

        /// The blocks line by line: each on its own, and as many shelves to a line as there is room for.
        public func lines(on front: Front) -> [[Block]] {
            var lines: [[Block]] = []
            for block in blocks(on: front) {
                if case .shelf = block, let last = lines.last, last.count < front.lanes, case .shelf = last[0] {
                    lines[lines.count - 1].append(block)
                } else {
                    lines.append([block])
                }
            }
            return lines
        }
    }
}
