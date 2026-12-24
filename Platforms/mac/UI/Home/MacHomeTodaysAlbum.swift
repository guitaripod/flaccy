import AppKit
import FlaccyCore

/// Today's Album on the Mac's Home. Its card is kept while the page around it is built anew, so it neither blinks nor
/// forgets its story, and until the first album is picked the way to Discover stands in its place.
final class MacHomeTodaysAlbum {

    /// How long Home is looked at before it asks for the albums of the days to come.
    private static let patience: Duration = .seconds(4)

    private let daily = DiscoverDaily()
    private let card = MacDiscoverDailyView()
    private let actions: MacDiscoverActions
    private lazy var tall = card.heightAnchor.constraint(equalToConstant: MacDiscoverDailyView.height(in: .greatestFiniteMagnitude))
    private var looking: Task<Void, Never>?
    /// What stands in the section now: the card, or the way to Discover.
    private(set) weak var shown: NSView?

    init(host: NSViewController) {
        actions = MacDiscoverActions(host: host, pages: nil)
        daily.onChange = { [weak self] in self?.dress() }
        card.onRoomForStory = { [weak self] in self?.daily.tell() }
        card.onClick = { [weak self] in self?.withAlbum { $0.open($1.leaf.album) } }
        card.onMain = { [weak self] in self?.withAlbum { $0.press($1.leaf.album, at: $1.place) } }
        card.onGet = { [weak self] button in self?.withAlbum { $0.get($1.leaf.album, from: button) } }
        card.onPreview = { [weak self] in self?.withAlbum { $0.hear($1.leaf.album) } }
        card.menuProvider = { [weak self] in
            guard let self, let album = daily.today?.leaf.album else { return nil }
            return actions.menu(for: album, from: card)
        }
        tall.isActive = true
    }

    isolated deinit { looking?.cancel() }

    /// What stands in the section for `feed`.
    func view(for feed: HomeFeed) -> NSView {
        daily.show(feed.todaysAlbum)
        lookAhead()
        dress()
        let view = feed.todaysAlbum == nil ? invitation() : card
        shown = view
        return view
    }

    private func invitation() -> NSView {
        let invitation = MacDiscoverInvitationView()
        invitation.onClick = { MacHomeActions.showSection(.discover) }
        return invitation
    }

    /// Gives the card the height it takes on a page that leaves it `width`.
    func fit(_ width: CGFloat) {
        tall.constant = MacDiscoverDailyView.height(in: width)
    }

    /// Has the albums of the days to come picked once Home has been looked at for a moment.
    private func lookAhead() {
        guard looking == nil else { return }
        looking = Task { [weak self, card] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.looking = nil
            let scale = card.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            DiscoverStore.shared.stockHome(coversOf: Int((Discover.Banner.widestCover * scale).rounded(.up)))
        }
    }

    /// Home is left for another place: nothing of it plays on.
    func leave() {
        looking?.cancel()
        looking = nil
        daily.hush()
    }

    private func dress() {
        guard let today = daily.today, let words = daily.words else { return }
        card.show(words, of: today.leaf.album)
    }

    private func withAlbum(_ act: (MacDiscoverActions, HomeFeed.TodaysAlbum) -> Void) {
        daily.today.map { act(actions, $0) }
    }
}
