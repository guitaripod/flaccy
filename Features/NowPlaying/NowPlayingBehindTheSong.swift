import FlaccyCore
import MidgarCore
import UIKit

/// Behind the Song as the iPhone and iPad player carry it: the notes that take the cover's place in the middle of the
/// player, their six cards and the source that fills them. The player shows them as one of its centre states and
/// tells them the time, the colour of the cover and when it opens and closes; everything else they keep to themselves.
@MainActor
final class NowPlayingBehindTheSong: NSObject {

    let notesView = BehindTheSongView()
    let controller = BehindTheSongController()
    private let lyricsCard = BehindTheSongLyricsCard()
    private let youCard = BehindTheSongYouCard()
    private let soundCard = BehindTheSongSoundCard()
    private let artistCard = BehindTheSongArtistCard()
    private let creditsCard = BehindTheSongCreditsCard()
    private let upNextCard = BehindTheSongUpNextCard()
    private let source = BehindTheSongSource()
    private weak var host: NowPlayingViewController?
    private var shownCards: [BehindTheSongCard] = []
    private var lyricsShownFor: String?
    private var notesShownFor: String?
    private var accent: UIColor = .white
    private static let nudgedKey = "behindTheSong.nudged.cover"

    /// Whether the notes have read a song and can be shown.
    private(set) var hasSong = false

    func install(in host: NowPlayingViewController) {
        self.host = host
        controller.notesView = notesView
        notesView.delegate = self
        wireCards()
        source.onChange = { [weak self] snapshot in self?.apply(snapshot) }
        let center = NotificationCenter.default
        for name in [EqualizerEngine.stateDidChange, EqualizerEngine.outputDidChange, SongVolumeStore.didChange] {
            center.addObserver(self, selector: #selector(soundChanged), name: name, object: nil)
        }
    }

    private func wireCards() {
        lyricsCard.onOpen = { [weak self] in self?.host?.setCenterState(.lyrics) }
        soundCard.onOpen = { [weak self] in self?.host?.presentEqualizer() }
        artistCard.onOpen = { [weak self] in self?.host?.navigateToArtist() }
        creditsCard.onOpen = { [weak self] in
            guard let self, let host = self.host, let track = AudioPlayer.shared.currentTrack else { return }
            TrackInfoViewController.present(tracks: [track], from: host)
        }
        upNextCard.onPlay = { offset in
            let player = AudioPlayer.shared
            let index = player.currentIndex + 1 + offset
            guard index < player.queue.count else { return }
            player.jumpToIndex(index)
        }
        upNextCard.onOpen = { [weak self] in self?.host?.setCenterState(.queue) }
    }

    private func card(_ card: BehindTheSongCard) -> BehindTheSongCardView {
        switch card {
        case .lyrics: lyricsCard
        case .you: youCard
        case .sound: soundCard
        case .artist: artistCard
        case .credits: creditsCard
        case .upNext: upNextCard
        }
    }

    private func apply(_ snapshot: BehindTheSongSnapshot?) {
        guard let snapshot else {
            hasSong = false
            if host?.centerState == .notes { host?.setCenterState(.artwork) }
            return
        }
        if !hasSong {
            hasSong = true
            host?.prewarmNotesSoon()
        }
        if snapshot.cards != shownCards {
            shownCards = snapshot.cards
            notesView.setCards(snapshot.cards.map(card))
            for view in snapshot.cards.map(card) { view.setAccent(accent) }
        }
        let lyricsKey = "\(snapshot.trackKey)\u{0}\(snapshot.lyrics != nil)"
        if lyricsKey != lyricsShownFor {
            lyricsShownFor = lyricsKey
            lyricsCard.show(snapshot.lyrics)
            if isShown { lyricsCard.update(time: AudioPlayer.shared.currentTime, animated: false) }
        }
        youCard.show(snapshot.listening, seconds: snapshot.songSeconds, artist: snapshot.artist)
        soundCard.show(SignalPathSummary.current())
        if let notes = snapshot.artistNotes { artistCard.show(notes) }
        creditsCard.show(snapshot.credits)
        upNextCard.show(snapshot.upNext, total: snapshot.upNextCount)
        if snapshot.trackKey != notesShownFor {
            notesShownFor = snapshot.trackKey
            notesView.scrollToTop()
        }
    }

    @objc private func soundChanged() {
        guard shownCards.contains(.sound) else { return }
        soundCard.show(SignalPathSummary.current())
    }

    func setAccent(_ color: UIColor) {
        accent = color
        for card in shownCards.map(card) { card.setAccent(color) }
    }

    /// Whether the notes can be seen, settled in the middle of the player or on their way in or out. They may sit laid
    /// out under the cover too, hidden, which does not count.
    private var isShown: Bool {
        guard let host else { return false }
        return host.centerState == .notes || host.notesMove != nil
    }

    /// Moves the lyrics card on with the song, only while the notes can be seen.
    func tick(time: TimeInterval) {
        guard isShown, shownCards.contains(.lyrics) else { return }
        lyricsCard.update(time: time, animated: true)
    }

    /// The notes are about to come into view: they start from their first line, on the line being sung, and from now
    /// on the artist's profile may be asked for over the network.
    func prepareToShow() {
        source.activate()
        notesView.scrollToTop()
        if shownCards.contains(.lyrics) { lyricsCard.update(time: AudioPlayer.shared.currentTime, animated: false) }
    }

    /// The player opened, or began to: the notes read the song playing and follow it from now on.
    func playerOpened() {
        source.start()
    }

    /// The player was put away: the notes stop following the song until it opens again.
    func playerClosed() {
        source.stop()
    }

    /// Scrolls the notes until `wanted` sits at their top, for a capture of one card.
    func showCard(_ wanted: BehindTheSongCard) {
        let target = card(wanted)
        guard !target.isHidden, target.window != nil else { return }
        notesView.layoutIfNeeded()
        let top = target.convert(CGPoint.zero, to: notesView).y - 4
        let end = max(notesView.contentSize.height + notesView.adjustedContentInset.bottom - notesView.bounds.height, notesView.topOffset)
        notesView.setContentOffset(CGPoint(x: 0, y: min(max(top, notesView.topOffset), end)), animated: false)
    }

    /// Lifts the cover a little and lets it fall back the first time the player opens on a song, once per install,
    /// so the person learns it moves upward without a word.
    func nudgeOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.nudgedKey), hasSong else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let host = self.host, host.view.window != nil, host.view.isUserInteractionEnabled,
                  host.morphBackdropActive, self.hasSong, host.centerState == .artwork, host.notesFollowFinger,
                  !UserDefaults.standard.bool(forKey: Self.nudgedKey) else { return }
            UserDefaults.standard.set(true, forKey: Self.nudgedKey)
            MidgarLog.info("Behind the Song nudge shown", category: .ui)
            host.nudgeCover()
        }
    }
}

extension NowPlayingBehindTheSong: UIScrollViewDelegate {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        host?.notesDidScroll()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        host?.notesWillEndDragging(target: &targetContentOffset.pointee)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        host?.notesDidEndDragging()
    }
}

/// Holds the notes as the player's centre content, the way it holds lyrics and the queue, their edges fading into the
/// player as the queue's do.
final class BehindTheSongController: UIViewController {

    var notesView: BehindTheSongView?
    private let edgeFade = CAGradientLayer()

    /// How far the notes fade out at their top and their foot, in points.
    static let topFade: CGFloat = 14
    static let footFade: CGFloat = 28

    override func loadView() {
        let container = UIView()
        let notes = notesView ?? BehindTheSongView()
        notes.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(notes)
        NSLayoutConstraint.activate([
            notes.topAnchor.constraint(equalTo: container.topAnchor),
            notes.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            notes.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            notes.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        edgeFade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        container.layer.mask = edgeFade
        view = container
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = view.bounds.height
        guard height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeFade.frame = view.bounds
        edgeFade.locations = [
            0,
            NSNumber(value: Double(min(Self.topFade / height, 0.5))),
            NSNumber(value: Double(max(1 - Self.footFade / height, 0.5))),
            1,
        ]
        CATransaction.commit()
    }
}
