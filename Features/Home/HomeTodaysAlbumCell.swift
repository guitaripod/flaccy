import FlaccyCore
import UIKit

/// Today's Album on Home: the album, or the way to Discover until the first one is picked.
final class HomeTodaysAlbumCell: UICollectionViewCell, CoverZoomSource {

    static let reuseID = "HomeTodaysAlbumCell"

    let card = DiscoverDailyView()
    let invitation = DiscoverInvitationView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        for view in [card, invitation] { contentView.addSubview(view) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: HomeTodaysAlbumCell, _) in
            cell.card.setNeedsLayout()
            cell.invalidateIntrinsicContentSize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var zoomCover: UIView? { card.isHidden ? nil : card.zoomCover }

    func show(_ today: HomeFeed.TodaysAlbum?, _ words: DiscoverTodayWords?) {
        card.isHidden = today == nil
        invitation.isHidden = today != nil
        if let today, let words { card.show(words, of: today.leaf.album) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for view in [card, invitation] { view.frame = contentView.bounds }
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let width = attributes.size.width
        attributes.size.height = card.isHidden
            ? invitation.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            : card.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return attributes
    }
}

extension HomeViewController {

    func dress(_ cell: HomeTodaysAlbumCell) {
        cell.show(daily.today, daily.words)
        cell.invitation.onOpen = { [weak self] in self?.tabController?.show(.discover) }
        daily.onChange = { [weak self, weak cell] in
            guard let self else { return }
            cell?.show(daily.today, daily.words)
        }
        let card = cell.card
        card.onRoomForStory = { [weak self] in self?.daily.tell() }
        card.onOpen = { [weak self] in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.openTodaysAlbum()
        }
        card.menu = { [weak self, weak card] in
            guard let self, let album = daily.today?.leaf.album else { return nil }
            return discoverActions.menu(for: album, from: card)
        }
        card.onMain = { [weak self] in self?.withTodaysAlbum { $0.discoverActions.press($1.leaf.album, at: $1.place) } }
        card.onGet = { [weak self] button in self?.withTodaysAlbum { $0.discoverActions.get($1.leaf.album, from: button) } }
        card.onPreview = { [weak self] in self?.withTodaysAlbum { $0.discoverActions.hear($1.leaf.album) } }
    }

    private func withTodaysAlbum(_ act: (HomeViewController, HomeFeed.TodaysAlbum) -> Void) {
        if let today = daily.today { act(self, today) }
    }

    /// Opens the page of the day's album out of its cover, or Discover while there is none.
    func openTodaysAlbum() {
        guard let album = daily.today?.leaf.album else { return tabController?.show(.discover) ?? () }
        discoverActions.open(album) { [weak self] in self?.collectionView.zoomCover(at: self?.dataSource.indexPath(for: .todaysAlbum)) }
    }
}
