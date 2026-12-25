import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The first minute with a server: its covers fill the wall as they are read, the count runs up, and one press fills the room
/// with music, long before the last song is in.
final class TVArrivalViewController: UIViewController {

    private static let columns = 8
    private static let rows = 5
    private static let tile: CGFloat = 250

    private let server: String
    private let wall = UIView()
    private let shade = CAGradientLayer()
    private let titleLabel = UILabel.tv(font: TVFont.hero, lines: 2, alignment: .center)
    private let countLabel = UILabel.tv(font: TVFont.section, color: TVColor.secondInk, alignment: .center)
    private let bar = UIProgressView(progressViewStyle: .default)
    private let status = TVStatusView()
    private lazy var shuffle = TVButton(HomeCopy.shuffleLibrary, symbol: "shuffle", style: .prominent) {
        TVRouter.shared.enterLibrary { TVPlay.shuffleLibrary() }
    }
    private lazy var look = TVButton(String(localized: "Look Around"), symbol: "square.grid.2x2") { TVRouter.shared.enterLibrary {} }
    private lazy var words = UIStackView.tv(
        .vertical, spacing: 20, alignment: .center, [titleLabel, countLabel, bar, UIStackView.tv(.horizontal, spacing: 36, alignment: .center, [shuffle, look])]
    )
    private var tiles: [TVCoverView] = []
    private var filled = 0
    private var shown = Set<String>()
    private var observers: [NSObjectProtocol] = []

    init(server: String) {
        self.server = server
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        buildWall()
        titleLabel.accessibilityTraits = .header
        bar.progressTintColor = TVColor.ink
        bar.trackTintColor = TVColor.platter
        words.setCustomSpacing(44, after: bar)
        view.add(words)
        view.addSubview(status)
        status.pin(to: view, insets: .init(top: 100, leading: 200, bottom: 100, trailing: 200))
        NSLayoutConstraint.activate([
            words.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            words.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -90),
            words.widthAnchor.constraint(lessThanOrEqualToConstant: 1300),
            bar.widthAnchor.constraint(equalToConstant: 640),
        ])
        for name in TVLibraryState.changes + [AlbumArtworkCache.didChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            })
        }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        shade.frame = view.bounds
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { status.isHidden ? [shuffle] : [status] }

    /// Eight by five covers, larger than the screen and leaning a little, under a shade that keeps the words readable.
    private func buildWall() {
        view.addSubview(wall)
        let spacing: CGFloat = 26
        let size = CGSize(
            width: CGFloat(Self.columns) * (Self.tile + spacing), height: CGFloat(Self.rows) * (Self.tile + spacing)
        )
        wall.bounds = CGRect(origin: .zero, size: size)
        wall.center = CGPoint(x: 960, y: 420)
        wall.transform = CGAffineTransform(rotationAngle: -0.09).scaledBy(x: 1.06, y: 1.06)
        for index in 0..<(Self.columns * Self.rows) {
            let tile = TVCoverView(side: Self.tile, corner: 16, liftsOnFocus: false)
            tile.translatesAutoresizingMaskIntoConstraints = true
            tile.frame = CGRect(
                x: CGFloat(index % Self.columns) * (Self.tile + spacing), y: CGFloat(index / Self.columns) * (Self.tile + spacing),
                width: Self.tile, height: Self.tile
            )
            tile.alpha = 0
            wall.addSubview(tile)
            tiles.append(tile)
        }
        let middle = CGPoint(x: 3.5, y: 1.6)
        tiles.sort { Self.distance($0.frame, to: middle, spacing: spacing) < Self.distance($1.frame, to: middle, spacing: spacing) }
        shade.colors = [
            TVColor.ground.withAlphaComponent(0.1).cgColor, TVColor.ground.withAlphaComponent(0.35).cgColor, TVColor.ground.withAlphaComponent(0.96).cgColor,
        ]
        shade.locations = [0, 0.42, 0.72]
        view.layer.addSublayer(shade)
    }

    private static func distance(_ frame: CGRect, to middle: CGPoint, spacing: CGFloat) -> CGFloat {
        hypot(frame.minX / (tile + spacing) - middle.x, frame.minY / (tile + spacing) - middle.y)
    }

    private func render() {
        let library = Library.shared
        let progress = RemoteSyncStatus.shared.current
        guard !library.albums.isEmpty else { return renderWaiting(progress) }
        status.isHidden = true
        let wasHidden = words.isHidden
        words.isHidden = false
        titleLabel.text = progress == nil ? String(localized: "Your music is here") : TVServerCopy.readingTitle(server)
        countLabel.text = [
            HomeCopy.songCount(library.allTracks.count), String(localized: "\(library.albums.count) albums"),
        ].joinedByDots()
        if let progress, let total = progress.songTotal, total > 0 {
            bar.isHidden = false
            bar.setProgress(Float(progress.songsRead) / Float(total), animated: true)
        } else {
            bar.isHidden = true
        }
        fillWall(library.albums)
        if wasHidden { setNeedsFocusUpdate() }
    }

    private func renderWaiting(_ progress: RemoteSyncProgress?) {
        words.isHidden = true
        status.isHidden = false
        guard let trouble = TVLibraryState.words(), trouble.symbol != nil else {
            status.show(symbol: nil, title: TVServerCopy.readingTitle(server), body: progress.map(TVServerCopy.readingLine))
            return
        }
        let later = TVStatusView.Action(title: String(localized: "Look Around"), symbol: "square.grid.2x2") { TVRouter.shared.enterLibrary {} }
        status.show(symbol: trouble.symbol, title: trouble.title, body: trouble.body, actions: Array(trouble.actions.prefix(1)) + [later])
        setNeedsFocusUpdate()
    }

    /// Hangs the albums that were not on the wall yet, from the middle outwards.
    private func fillWall(_ albums: [Album]) {
        guard filled < tiles.count else { return }
        var turn = 0
        for album in albums.shuffled() where filled < tiles.count && shown.insert(album.id).inserted {
            let tile = tiles[filled]
            filled += 1
            tile.show(.album(album), crossfades: true)
            tile.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
            UIView.animate(withDuration: 0.7, delay: 0.05 * Double(turn), usingSpringWithDamping: 0.8, initialSpringVelocity: 0) {
                tile.alpha = 1
                tile.transform = .identity
            }
            turn += 1
            if filled == 1 { TVRouter.shared.light(TVCover.Key(album)) }
        }
        if turn > 0 { centreWall(animated: filled > turn) }
    }

    /// The tiles are laid out for a full wall, so a handful of covers would hang left or right of the middle. The wall moves
    /// until the ones that are up stand over the words.
    private func centreWall(animated: Bool) {
        let columns = tiles.prefix(filled).map(\.center.x)
        guard let first = columns.min(), let last = columns.max() else { return }
        let shift = filled < Self.columns ? wall.bounds.midX - (first + last) / 2 : 0
        UIView.animate(withDuration: animated ? 0.7 : 0) { self.wall.center.x = 960 + shift }
    }
}
