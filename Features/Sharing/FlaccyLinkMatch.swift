import Foundation

/// Matches a flaccy.link page against the person's own library, so a link to a
/// song they already own opens on the song instead of a shopping list. The
/// comparison folds case and accents and accepts a page credited to more
/// artists than the file's tag names.
extension LibraryProviding {

    func song(on page: FlaccyLinkEntity) -> Track? {
        let wanted = ArtistCredit(page.artist)
        return allTracks.first { track in
            foldCredit(track.title) == foldCredit(page.title) && wanted.matches(track.artist)
        }
    }

    func album(on page: FlaccyLinkEntity) -> Album? {
        guard let shared = page.album else { return nil }
        let wanted = ArtistCredit(page.artist)
        return albums.first { album in
            foldCredit(album.title) == foldCredit(shared.title) && wanted.matches(album.artist)
        }
    }

}

/// The artists a page credits, as lowercase names: a local file may credit one
/// of them while the page names the whole row.
nonisolated private struct ArtistCredit {

    private let names: [String]

    init(_ credit: String) {
        names = credit
            .components(separatedBy: CharacterSet(charactersIn: ",&/"))
            .map { part in
                foldCredit(part)
                    .replacingOccurrences(of: "featuring ", with: "")
                    .replacingOccurrences(of: "feat. ", with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    func matches(_ local: String) -> Bool {
        let name = foldCredit(local)
        guard !name.isEmpty else { return false }
        if names.contains(name) { return true }
        return names.contains { name.contains($0) || $0.contains(name) }
    }
}

/// Case, accents and width folded away, so a page and a tag spell a name the same way.
nonisolated func foldCredit(_ value: String) -> String {
    value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .replacingOccurrences(of: "\u{2019}", with: "'")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}
