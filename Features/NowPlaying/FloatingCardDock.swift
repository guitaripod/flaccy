import FlaccyCore
import MidgarCore
import UIKit

/// The card that floats over the mini player: the preview that is on, and without one the music another device plays. It
/// stands over the mini player, or over the tab bar while there is none, beside a docked sidebar and the Now Playing column,
/// and under the player as it opens.
@MainActor
final class FloatingCardDock {

    private static let gap: CGFloat = 8
    private static let inset: CGFloat = 12
    private let offer = PlayOnOfferView()
    private let preview = PreviewCardView()
    private weak var root: UIViewController?
    private weak var tabs: AppTabBarController?
    private weak var player: PlayerContainerViewController?
    private var observers: [NSObjectProtocol] = []
    /// The card that is up.
    private var shown: UIView?

    init(root: UIViewController, tabs: AppTabBarController, player: PlayerContainerViewController) {
        self.root = root
        self.tabs = tabs
        self.player = player
    }

    /// Puts the cards under the player's view, so the player covers them as it opens, and starts following what they show.
    func install() {
        guard let root, let player else { return }
        for card in [offer, preview] {
            card.isHidden = true
            root.view.insertSubview(card, belowSubview: player.view)
        }
        connectOffer()
        preview.onOpen = { [weak self] in self?.openPreviewed() }
        tabs?.onBarsStyleChange = { [weak self] in self?.dress() }
        dress()
        let names = [PlayOnService.didChange, AudioPlayer.trackDidChange, AudioPlayer.playbackStateDidChange, PreviewPlayer.didChange]
        for name in names { observe(name) { $0.refresh() } }
        observe(PreviewPlayer.didProgress) { $0.preview.followProgress() }
        observe(PreviewPlayer.didFail) { dock in
            guard let window = dock.root?.view.window else { return }
            ToastView.show(String(localized: "No preview available"), in: window, style: .error)
        }
        refresh()
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (FloatingCardDock) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { act(self) }
            }
        })
    }

    private func connectOffer() {
        let service = PlayOnService.shared
        offer.onPlayHere = { [weak self] in
            guard let device = service.offer else { return }
            service.bringHere(from: device)
            self?.refresh()
        }
        offer.onControl = {
            guard let device = service.offer else { return }
            service.control(device)
        }
        offer.onDismiss = { service.declineOffer() }
    }

    /// Goes to the album the preview is from, or to the Wantlist for one of its songs, unless that page is on screen.
    private func openPreviewed() {
        guard let tabs, let clip = PreviewPlayer.shared.current else { return }
        let page = (tabs.selectedViewController as? UINavigationController)?.topViewController
        if let album = clip.album {
            guard (page as? DiscoverAlbumViewController)?.shows(album) != true else { return }
            tabs.pushOnSelected(DiscoverAlbumViewController(album))
        } else if !(page is WantlistViewController) {
            tabs.pushOnSelected(WantlistViewController())
        }
    }

    /// Gives the cards the look of the bars they float over, which are dark over a page that is dark in every appearance:
    /// light glass over an album's page turned grey, and its words with it.
    private func dress() {
        for card in [offer, preview] { card.overrideUserInterfaceStyle = tabs?.barsStyle ?? .unspecified }
    }

    private func refresh() {
        if let clip = PreviewPlayer.shared.current {
            preview.show(clip)
            show(preview)
        } else if let card = PlayOnService.shared.offerCard {
            offer.apply(card)
            show(offer)
        } else {
            hide()
        }
    }

    private func show(_ card: UIView) {
        guard shown !== card else { return place(animated: true) }
        if let shown { sink(shown) }
        shown = card
        card.isHidden = false
        card.layer.removeAllAnimations()
        card.transform = .identity
        place(animated: false)
        MidgarLog.info(card === preview ? "The preview's card is up" : "Play On offers the music of another device", category: .ui)
        let still = UIAccessibility.isReduceMotionEnabled
        card.alpha = 0
        card.transform = still ? .identity : CGAffineTransform(translationX: 0, y: 28).scaledBy(x: 0.96, y: 0.96)
        UIView.animate(
            withDuration: still ? 0.2 : 0.45, delay: 0, usingSpringWithDamping: still ? 1 : 0.84, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            card.alpha = 1
            card.transform = .identity
        }
    }

    private func hide() {
        guard let card = shown else { return }
        shown = nil
        tabs?.offerClearance = 0
        sink(card)
    }

    private func sink(_ card: UIView) {
        let still = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseIn]) {
            card.alpha = 0
            if !still { card.transform = CGAffineTransform(translationX: 0, y: 24) }
        } completion: { [weak self] _ in
            guard let self, self.shown !== card else { return }
            card.isHidden = true
            card.transform = .identity
        }
    }

    /// Lays the card out again after the window, the bars or the mini player moved.
    func place(animated: Bool = false) {
        guard let card = shown, let root, let tabs, let player, root.view.bounds.width > 0 else { return }
        let space: UIView = root.view
        let room = room(in: space, beside: tabs)
        let widest = card === preview ? PreviewCardView.maximumWidth : PlayOnOfferView.maximumWidth
        let width = min(widest, room.width - Self.inset * 2)
        guard width > 0 else { return }
        let height = card.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        let floor = player.view.convert(CGPoint(x: 0, y: player.restingFloor), to: space).y
        let frame = CGRect(x: room.midX - width / 2, y: floor - Self.gap - height, width: width, height: height)
        tabs.offerClearance = height + Self.gap * 2
        guard card.center != CGPoint(x: frame.midX, y: frame.midY) || card.bounds.size != frame.size else { return }
        let move = {
            card.bounds.size = frame.size
            card.center = CGPoint(x: frame.midX, y: frame.midY)
            card.layoutIfNeeded()
        }
        guard animated, card.center != .zero else { return UIView.performWithoutAnimation(move) }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move)
    }

    /// The part of the window the library shows in: beside a docked sidebar, a side bar and the Now Playing column.
    private func room(in space: UIView, beside tabs: AppTabBarController) -> CGRect {
        let whole = tabs.view.convert(tabs.view.bounds, to: space)
        let page = tabs.selectedViewController?.viewIfLoaded
        let insets = (page ?? tabs.view).safeAreaInsets
        let bars = tabs.barObstruction(in: space, safeArea: space.safeAreaInsets)
        let left = max(whole.minX + insets.left, bars.left)
        let right = min(whole.maxX - insets.right, space.bounds.maxX - bars.right)
        return CGRect(x: left, y: whole.minY, width: max(right - left, 0), height: whole.height)
    }
}
