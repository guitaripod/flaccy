import FlaccyCore
import Foundation

/// One sheet's search for a background. The free catalogs are asked together and their pictures appear as each answers;
/// Openverse, which allows few searches a day, is asked only when they found little. A search made before is not made again
/// while the app runs.
final class BackdropSearchSession {

    enum Status {
        case searching
        case found
        case nothing
        case unreachable
    }

    private static let mostRemembered = 30
    private static var remembered = [String: [BackdropPicture]]()

    var onChange: (() -> Void)?
    private(set) var pictures = [BackdropPicture]()
    private(set) var status = Status.searching

    private let client = BackdropPictureClient()
    private var broken = Set<BackdropPicture.ID>()
    private var search: Task<Void, Never>?

    isolated deinit {
        search?.cancel()
    }

    /// Looks for `words`; `artist` is given while they are the name of the artist playing.
    func start(_ words: String, artist: String?) {
        search?.cancel()
        broken = []
        let key = "\(artist == nil ? "words" : "artist")\0\(words.lowercased())"
        if let known = Self.remembered[key] {
            show(known, .found)
            return
        }
        show([], .searching)
        search = Task { [weak self, client] in
            var answers = [BackdropSearch.Catalog: [BackdropPicture]]()
            var silent = 0
            await withTaskGroup(of: (BackdropSearch.Catalog, [BackdropPicture]?).self) { group in
                for catalog in BackdropSearch.Catalog.first {
                    group.addTask { (catalog, await client.pictures(words, from: catalog, artist: artist)) }
                }
                for await (catalog, found) in group where !Task.isCancelled {
                    if let found { answers[catalog] = found } else { silent += 1 }
                    self?.show(BackdropSearch.merged(answers), .searching)
                }
            }
            guard !Task.isCancelled else { return }
            if BackdropSearch.merged(answers).count < BackdropSearch.enough, silent < BackdropSearch.Catalog.first.count {
                let found = await client.pictures(words, from: .openverse, artist: artist)
                if let found { answers[.openverse] = found } else { silent += 1 }
            }
            guard !Task.isCancelled, let self else { return }
            let all = BackdropSearch.merged(answers)
            if silent == 0 && !all.isEmpty || all.count >= BackdropSearch.enough { Self.remember(all, for: key) }
            show(all, all.isEmpty ? (silent > 0 ? .unreachable : .nothing) : .found)
        }
    }

    /// Leaves out a picture whose tile could not be loaded.
    func drop(_ id: BackdropPicture.ID) {
        guard broken.insert(id).inserted else { return }
        show(pictures, status)
    }

    private func show(_ found: [BackdropPicture], _ status: Status) {
        pictures = found.filter { !broken.contains($0.id) }
        self.status = status
        onChange?()
    }

    private static func remember(_ pictures: [BackdropPicture], for key: String) {
        if remembered.count >= mostRemembered { remembered.removeAll() }
        remembered[key] = pictures
    }
}
