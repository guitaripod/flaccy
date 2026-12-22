import FlaccyCore
import Foundation

/// Shows what the lookups found.
///
/// A cover is on screen the moment it is found. A year, a genre or a cleaned-up name is read with the whole library, which
/// redraws every screen, so those wait as `EnrichmentPolicy.refreshDelay` says.
@MainActor
final class EnrichmentRefresh {

    static let shared = EnrichmentRefresh()

    private let isScanning: @MainActor () -> Bool
    private let reload: @MainActor () async -> Void
    private let announceCovers: @MainActor ([(title: String, artist: String)]) -> Void

    private var firstChange: ContinuousClock.Instant?
    private var hasNewNames = false
    private var covers: [(title: String, artist: String)] = []
    private var timer: Task<Void, Never>?

    init(
        isScanning: @escaping @MainActor () -> Bool = { Library.shared.isScanning },
        reload: @escaping @MainActor () async -> Void = { await Library.shared.reloadFromDatabase() },
        announceCovers: @escaping @MainActor ([(title: String, artist: String)]) -> Void = {
            AlbumArtworkCache.shared.coversFound(for: $0)
        }
    ) {
        self.isScanning = isScanning
        self.reload = reload
        self.announceCovers = announceCovers
    }

    /// Takes in what one lookup brought. An artist's photo and a catalogue's number for an album are no part of the library.
    func note(_ outcome: EnrichmentTaskOutcome, of entity: EnrichmentEntity) {
        guard !outcome.gained.isDisjoint(with: [.cover, .year, .genre, .identified]) else { return }
        switch entity {
        case .artist: return
        case .aiBatch: hasNewNames = true
        case .album(let title, let artist):
            guard outcome.gained.contains(.cover) else { break }
            covers.append((title, artist))
            announceCovers([(title, artist)])
        }
        if firstChange == nil { firstChange = .now }
        arm(after: delay)
    }

    /// Shows the last of what a pass found without waiting for a quiet stretch, which has just begun.
    func passEnded() {
        guard firstChange != nil else { return }
        arm(after: min(EnrichmentPolicy.refreshAfterPass, delay))
    }

    private var delay: TimeInterval {
        let waiting = firstChange.map { $0.duration(to: .now) / .seconds(1) } ?? 0
        return EnrichmentPolicy.refreshDelay(waiting: waiting, renamed: hasNewNames)
    }

    private func arm(after delay: TimeInterval) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Reads the library again, once no scan is halfway through it, and then tells of the covers a second time: a
    /// compilation's is found under one of its performers and reaches the album when the library settles who it is by.
    private func refresh() async {
        timer = nil
        guard !isScanning() else { return arm(after: EnrichmentPolicy.refreshQuiet) }
        let found = covers
        covers = []
        firstChange = nil
        hasNewNames = false
        await reload()
        if !found.isEmpty { announceCovers(found) }
    }
}
