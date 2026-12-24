import FlaccyCore
import Foundation

/// One artwork editor's search for a cover online: asks the catalogs, fetches the small pictures and keeps the covers worth
/// showing in order. A cover is shown once its picture has arrived, so none is ever blank, and the editions that share one
/// picture are shown once. Mirrors `linux/src/ui/cover_shelf.rs`.
final class CoverSearchSession {

    struct Cover {
        let candidate: ArtworkCandidate
        let picture: PlatformImage
        /// The artist where it is not the one looked for, else the catalog.
        let detail: String

        var accessibilityLabel: String {
            [candidate.title, candidate.artist, candidate.source].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    enum Status: Equatable {
        /// Nothing was asked for yet: a playlist waits for the person's words.
        case waiting
        case searching
        case found
        case nothing
        case unreachable
    }

    var onChange: (() -> Void)?

    private(set) var covers = [Cover]()
    private(set) var status = Status.waiting
    private(set) var chosen: ArtworkCandidate.ID?

    /// More covers may still take their places.
    var isSearching: Bool { status == .searching }

    /// Pictures are on their way, so there is something to hold a place for.
    var expectsPictures: Bool { !awaited.isEmpty || (isSearching && covers.isEmpty) }

    let defaultQuery: String
    private let title: String
    private let credit: String

    private var findings: ArtworkFindings?
    private var known = [ArtworkCandidate.ID: ArtworkCandidate]()
    /// The covers on the shelf the last time no picture was on its way: they keep their places.
    private var settled = [ArtworkCandidate.ID]()
    private var thumbnails = [ArtworkCandidate.ID: ArtworkThumbnail]()
    private var asked = Set<ArtworkCandidate.ID>()
    private var awaited = Set<ArtworkCandidate.ID>()
    private var hasLostConnection = false
    private var search: Task<Void, Never>?
    private var downloads = [Task<Void, Never>]()

    /// A playlist's name matches no release, so its results are ranked by its catalogs alone.
    init(subject: ArtworkSubject) {
        title = subject.isPlaylist ? "" : subject.title
        credit = subject.isPlaylist ? "" : subject.credit
        defaultQuery = subject.defaultQuery
    }

    isolated deinit {
        stop()
    }

    /// Looks for `words`, or for the album itself when there are none. A playlist has no words of its own, and waits.
    func start(_ words: String) {
        stop()
        findings = nil
        known = [:]
        settled = []
        thumbnails = [:]
        asked = []
        awaited = []
        hasLostConnection = false
        covers = []
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = trimmed.isEmpty ? defaultQuery : trimmed
        status = query.isEmpty ? .waiting : .searching
        onChange?()
        guard !query.isEmpty else { return }
        let answers = OnlineArtworkSearch.findings(query: query, title: title, artist: credit)
        search = Task { [weak self] in
            for await findings in answers {
                guard let self, !Task.isCancelled else { return }
                take(in: findings)
            }
        }
    }

    /// Lets go of a search under way; nothing it still finds is shown.
    func stop() {
        search?.cancel()
        downloads.forEach { $0.cancel() }
        downloads = []
    }

    /// Marks the cover the editor holds, which then keeps its place whatever else arrives.
    func choose(_ id: ArtworkCandidate.ID?) {
        guard chosen != id else { return }
        chosen = id
        onChange?()
    }

    private func take(in findings: ArtworkFindings) {
        self.findings = findings
        for candidate in findings.candidates where asked.insert(candidate.id).inserted {
            known[candidate.id] = candidate
            awaited.insert(candidate.id)
            downloads.append(Task { [weak self] in
                let answer = await Result.of { try await OnlineArtworkSearch.thumbnail(candidate.thumbnailURL) }
                guard let self, !Task.isCancelled else { return }
                take(in: answer, of: candidate.id)
            })
        }
        refresh()
    }

    private func take(in answer: Result<ArtworkThumbnail, any Error>, of id: ArtworkCandidate.ID) {
        awaited.remove(id)
        switch answer {
        case .success(let thumbnail): thumbnails[id] = thumbnail
        case .failure(let error): hasLostConnection = hasLostConnection || Self.isLostConnection(error)
        }
        refresh()
    }

    private static func isLostConnection(_ error: any Error) -> Bool {
        (error as? URLError).map { $0.code != .cannotDecodeContentData } ?? false
    }

    private func refresh() {
        guard let findings else { return }
        let shelf = CoverSearch.shelf(
            ranked: CoverSearch.keeping(settled, before: findings.candidates.map(\.id)),
            pictures: thumbnails.mapValues(\.print), chosen: chosen
        )
        if awaited.isEmpty { settled = shelf }
        covers = shelf.compactMap { id in
            guard let candidate = known[id], let picture = thumbnails[id]?.image else { return nil }
            return Cover(candidate: candidate, picture: picture, detail: detail(of: candidate))
        }
        if findings.everyCatalogAnswered, awaited.isEmpty {
            let isUnreachable = findings.isUnreachable || hasLostConnection
            status = covers.isEmpty ? (isUnreachable ? .unreachable : .nothing) : .found
        }
        onChange?()
    }

    private func detail(of candidate: ArtworkCandidate) -> String {
        let isExpected = LibraryHygiene.artistKey(candidate.artist) == LibraryHygiene.artistKey(credit)
        return isExpected || candidate.artist.isEmpty ? candidate.source : candidate.artist
    }
}

private nonisolated extension Result where Failure == any Error {

    static func of(_ work: () async throws -> Success) async -> Self {
        do { return .success(try await work()) } catch { return .failure(error) }
    }
}
