import FlaccyCore
import Foundation

/// Today's album as Home shows it, the same on the iPhone, the iPad and the Mac. It was picked on this device days ahead, so
/// Home shows it at once and without the catalogue; only a card wide enough to tell how its story begins reads that.
final class DiscoverDaily {

    private(set) var today: HomeFeed.TodaysAlbum?
    private let files: DiscoverFiles
    private var details: Discover.AlbumDetails?
    private var story: DiscoverStory?
    private var telling: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    /// Called when the card has something else to say.
    var onChange: () -> Void = {}

    init(files: DiscoverFiles = .shared) {
        self.files = files
        observer = NotificationCenter.default.addObserver(forName: PreviewPlayer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.previewChanged() }
        }
    }

    isolated deinit {
        telling?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    func show(_ today: HomeFeed.TodaysAlbum?) {
        if today?.leaf.id != self.today?.leaf.id {
            telling?.cancel()
            (telling, details, story) = (nil, nil, nil)
        }
        self.today = today
    }

    /// What the card says, `nil` while no album is picked.
    var words: DiscoverTodayWords? {
        today.map { DiscoverTodayWords($0.leaf, details: details, story: story?.text ?? "", place: $0.place, isPreviewing: isPlaying) }
    }

    /// Whether half a minute of one of its songs is on.
    var isPlaying: Bool {
        today.map { PreviewPlayer.shared.currentKey?.hasPrefix("\($0.leaf.id) ") == true } ?? false
    }

    /// Stops what the card plays, once Home is left for another place.
    func hush() {
        if isPlaying { PreviewPlayer.shared.stop() }
    }

    /// Reads how the album's story begins, once, for a card with room for it: the catalogue's own words, and then those of the
    /// person's own Wikipedia.
    func tell() {
        guard telling == nil, let id = today?.leaf.id else { return }
        telling = Task { [weak self, files] in
            guard let found = await Self.details(of: id, in: files), !Task.isCancelled else { return }
            self?.take(found, DiscoverStory.english(found))
            guard let own = await DiscoverStory.own(of: found.wikidata), !Task.isCancelled else { return }
            self?.take(found, own)
        }
    }

    private func take(_ details: Discover.AlbumDetails, _ story: DiscoverStory?) {
        (self.details, self.story) = (details, story)
        onChange()
    }

    /// What is kept of the album, or what the server has of it when nothing is. A story of last week is as good as today's.
    @concurrent
    private static func details(of id: String, in files: DiscoverFiles) async -> Discover.AlbumDetails? {
        let shard = DiscoverClient.File.albums(Discover.shard(id))
        if let kept = await files.kept(shard), let found = Discover.details(of: id, in: kept) { return found }
        guard let fresh = try? await files.renewed(shard) else { return nil }
        return Discover.details(of: id, in: fresh)
    }

    private func previewChanged() {
        if today != nil { onChange() }
    }
}
