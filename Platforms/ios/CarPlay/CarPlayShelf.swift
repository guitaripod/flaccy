import FlaccyCore

/// How a long library list fits CarPlay's caps on rows and sections. A list that fits is one page in alphabetical
/// sections with the letters as its index; a longer one becomes a page of letters, each opening its own list, and a
/// letter that alone passes the cap is cut into runs named by their first and last names, so every album and artist
/// stays reachable however big the library is.
nonisolated enum CarPlayShelf<Element: Sendable>: Sendable {

    nonisolated struct Run: Sendable {
        let title: String
        let letter: String
        let elements: [Element]
    }

    case sections([Run])
    case letters([Run])

    var runs: [Run] {
        switch self {
        case .sections(let runs), .letters(let runs): runs
        }
    }

    /// Files `elements`, already in library order, under their index letters and chooses the shape that fits.
    static func plan(
        _ elements: [Element],
        name: (Element) -> String,
        collation: LibraryCollation = .current,
        maxItems: Int,
        maxSections: Int
    ) -> CarPlayShelf {
        let groups = grouped(elements, name: name, collation: collation)
        if elements.count <= maxItems, groups.count <= maxSections {
            return .sections(groups)
        }
        let cap = max(1, maxItems)
        var runs: [Run] = []
        for group in groups {
            guard group.elements.count > cap else {
                runs.append(group)
                continue
            }
            for start in stride(from: 0, to: group.elements.count, by: cap) {
                let slice = Array(group.elements[start..<min(start + cap, group.elements.count)])
                let first = slice.first.map(name) ?? group.letter
                let last = slice.last.map(name) ?? group.letter
                runs.append(Run(title: "\(first) – \(last)", letter: group.letter, elements: slice))
            }
        }
        return .letters(Array(runs.prefix(cap)))
    }

    private static func grouped(_ elements: [Element], name: (Element) -> String, collation: LibraryCollation) -> [Run] {
        var runs: [Run] = []
        var letter: String?
        var bucket: [Element] = []
        for element in elements {
            let filed = collation.indexLetter(of: name(element))
            if filed != letter, let current = letter {
                runs.append(Run(title: current, letter: current, elements: bucket))
                bucket = []
            }
            letter = filed
            bucket.append(element)
        }
        if let letter, !bucket.isEmpty {
            runs.append(Run(title: letter, letter: letter, elements: bucket))
        }
        return runs
    }
}
