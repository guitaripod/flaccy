import UIKit

extension HomeViewController {

    private static let compactInset: CGFloat = 16
    private static let wideInset: CGFloat = 24
    private static let gridSpacing: CGFloat = 10
    private static let columnGap: CGFloat = 20

    func makeLayout() -> UICollectionViewCompositionalLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 0
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, _ in
            guard let self, let id = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            let section = self.layoutSection(for: id, index: index, width: self.contentWidth)
            section.contentInsetsReference = .safeArea
            return section
        }, configuration: configuration)
    }

    /// The width the sections lay out in: the collection's own width less the
    /// side the system bar takes, wherever it sits.
    var contentWidth: CGFloat {
        let insets = collectionView.safeAreaInsets
        return collectionView.bounds.width - insets.left - insets.right
    }

    /// Whether the reader's text is so large that a column half a phone wide holds hardly a word.
    private var readsLarge: Bool { collectionView.traitCollection.preferredContentSizeCategory.isAccessibilityCategory }

    private func inset(for width: CGFloat) -> CGFloat {
        AdaptiveLayout.homeIsWide(contentWidth: width) ? Self.wideInset : Self.compactInset
    }

    private func layoutSection(for id: HomeSectionID, index: Int, width: CGFloat) -> NSCollectionLayoutSection {
        let wide = AdaptiveLayout.homeIsWide(contentWidth: width)
        let pageInset = inset(for: width)
        switch id {
        case .banners: return bannerSection()
        case .hero: return heroSection(pageInset: pageInset)
        case .promoNote: return promoNoteSection(pageInset: pageInset)
        case .promoCard: return promoCardSection(pageInset: pageInset)
        case .heroWithJump:
            let count = dataSource.snapshot().numberOfItems(inSection: id)
            return heroWithJumpSection(itemCount: count, pageInset: pageInset)
        case .jumpBackIn:
            let columns = wide ? AdaptiveLayout.homeWideJumpColumns : AdaptiveLayout.homeJumpColumns(contentWidth: width)
            return jumpSection(columns: readsLarge ? columns - 1 : columns, pageInset: pageInset)
        case .madeForYou:
            let side = readsLarge ? HomeMixCardCell.largeTextArtSide : HomeMixCardCell.artSide
            return shelfSection(width: side, height: side + HomeMixCardCell.wordsHeight, pageInset: pageInset)
        case .recentlyAdded:
            let side = readsLarge ? HomeAlbumCardCell.largeTextArtSide : HomeAlbumCardCell.artSide
            return shelfSection(width: side, height: side + HomeAlbumCardCell.wordsHeight, pageInset: pageInset)
        case .onThisDay, .thisWeek: return glanceSection(columns: 1, pageInset: pageInset)
        case .todaysAlbum: return todaysAlbumSection(pageInset: pageInset)
        case .pair: return glanceSection(columns: readsLarge && !wide ? 1 : 2, pageInset: pageInset)
        case .footer: return footerSection(pageInset: pageInset)
        }
    }

    private func bannerSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(34))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }

    private func heroSection(pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(300))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        let sides = cardInsets(pageInset: pageInset)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: sides.leading, bottom: heroBottomInset, trailing: sides.trailing)
        return section
    }

    /// A line under the hero sits close to it; anything else leaves the usual gap.
    private var heroBottomInset: CGFloat {
        dataSource.snapshot().sectionIdentifiers.contains(.promoNote) ? 8 : 22
    }

    /// The line under the hero, lined up with the hero: under a hero that
    /// stands alone it keeps the hero's own insets.
    private func promoNoteSection(pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(34))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        let heroStandsAlone = dataSource.snapshot().sectionIdentifiers.contains(.hero)
        let sides = heroStandsAlone ? cardInsets(pageInset: pageInset) : (leading: pageInset, trailing: pageInset)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: sides.leading, bottom: 22, trailing: sides.trailing)
        return section
    }

    private static let cardMaximumWidth: CGFloat = 560

    /// The side insets of a card that stands alone in its row (the hero on its
    /// own, the getting-started card, a Flaccy Pro card): the page's width on a
    /// phone, a readable width centred on a wide page, and the leading page
    /// alone when a fold runs down it, so its buttons never sit on the hinge.
    private func cardInsets(pageInset: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
        if let halves = foldHalves(pageInset: pageInset) {
            return (pageInset, pageInset + halves.gap + halves.trailing)
        }
        let available = contentWidth - 2 * pageInset
        guard AdaptiveLayout.homeIsWide(contentWidth: contentWidth), available > Self.cardMaximumWidth else {
            return (pageInset, pageInset)
        }
        let margin = ((available - Self.cardMaximumWidth) / 2).rounded(.down)
        return (pageInset + margin, pageInset + margin)
    }

    private func promoCardSection(pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(280))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        let sides = cardInsets(pageInset: pageInset)
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: sides.leading, bottom: 22, trailing: sides.trailing)
        return section
    }

    /// Where a two-part row meets a fold running down Home, measured inside
    /// the page insets, or nil when no fold runs through the page.
    private func foldHalves(pageInset: CGFloat) -> AdaptiveLayout.FoldHalves? {
        guard let fold = (collectionView as? FoldAwareCollectionView)?.foldSpan else { return nil }
        let insets = collectionView.safeAreaInsets
        let content = (insets.left + pageInset)...(collectionView.bounds.width - insets.right - pageInset)
        return AdaptiveLayout.foldHalves(
            content: content, fold: fold, leadingMinimum: Self.foldHalfMinimum, trailingMinimum: Self.foldHalfMinimum
        )
    }

    private static let foldHalfMinimum: CGFloat = 300

    /// The wide arrangement's first row: the hero on the leading half, Jump
    /// Back In (its title and two columns of tiles, one at the accessibility
    /// text sizes) on the trailing half. With
    /// a fold running down the page the hero ends where it begins and Jump
    /// Back In starts where it ends.
    private func heroWithJumpSection(itemCount: Int, pageInset: CGFloat) -> NSCollectionLayoutSection {
        let half = Self.columnGap / 2
        let halves = foldHalves(pageInset: pageInset)
        let heroItem = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: halves.map { .absolute($0.leading) } ?? .fractionalWidth(0.5), heightDimension: .estimated(300)
        ))
        heroItem.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: halves == nil ? half : 0)

        let tileCount = max(itemCount - 2, 0)
        let across = readsLarge ? 1 : 2
        let rows = (tileCount + across - 1) / across
        let titleHeight: CGFloat = 40
        let tileHeight = HomeJumpTileCell.height(for: collectionView.traitCollection)
        let columnHeight = titleHeight + CGFloat(rows) * (tileHeight + Self.gridSpacing)

        let titleItem = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1), heightDimension: .absolute(titleHeight)
        ))
        let tile = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1 / CGFloat(across)), heightDimension: .absolute(tileHeight)
        ))
        let rowSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(tileHeight))
        let rowGroups = (0..<rows).map { _ -> NSCollectionLayoutGroup in
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: rowSize, repeatingSubitem: tile, count: across)
            row.interItemSpacing = .fixed(Self.gridSpacing)
            return row
        }
        let column = NSCollectionLayoutGroup.vertical(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: halves.map { .absolute($0.trailing) } ?? .fractionalWidth(0.5), heightDimension: .absolute(columnHeight)
            ),
            subitems: [titleItem] + rowGroups
        )
        column.interItemSpacing = .fixed(Self.gridSpacing)
        column.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: halves == nil ? half : 0, bottom: 0, trailing: 0)

        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(300))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [heroItem, column])
        if let halves { group.interItemSpacing = .fixed(halves.gap) }
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: pageInset, bottom: heroBottomInset, trailing: pageInset)
        return section
    }

    private func header() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36))
        return NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size, elementKind: HomeSectionHeaderView.kind, alignment: .top
        )
    }

    private func jumpSection(columns: Int, pageInset: CGFloat) -> NSCollectionLayoutSection {
        let height = NSCollectionLayoutDimension.estimated(HomeJumpTileCell.height(for: collectionView.traitCollection))
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: height)
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Self.gridSpacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Self.gridSpacing
        section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: pageInset, bottom: 20, trailing: pageInset)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    private func shelfSection(width: CGFloat, height: CGFloat, pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = 12
        section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: pageInset, bottom: 20, trailing: pageInset)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// One or two glance cards across the page, a pair as high as the one with
    /// more to say; beside a fold one card stands on each side of it.
    private func glanceSection(columns: Int, pageInset: CGFloat) -> NSCollectionLayoutSection {
        let cardHeight = NSCollectionLayoutDimension.uniformAcrossSiblings(estimate: HomeGlanceCardCell.height)
        let rowHeight = NSCollectionLayoutDimension.estimated(HomeGlanceCardCell.height)
        if columns == 2, let halves = foldHalves(pageInset: pageInset) {
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: rowHeight)
            let cards = [halves.leading, halves.trailing].map {
                NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute($0), heightDimension: cardHeight))
            }
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: cards)
            group.interItemSpacing = .fixed(halves.gap)
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: pageInset, bottom: 20, trailing: pageInset)
            return section
        }
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: cardHeight)
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: rowHeight)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(12)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 12
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: pageInset, bottom: 20, trailing: pageInset)
        return section
    }

    /// Today's album across the page, or on the leading side of a fold, so its words never run over the hinge.
    private func todaysAlbumSection(pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(198))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        let trailing = foldHalves(pageInset: pageInset).map { pageInset + $0.gap + $0.trailing } ?? pageInset
        section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: pageInset, bottom: 20, trailing: trailing)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    private func footerSection(pageInset: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(72))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: pageInset, bottom: 24, trailing: pageInset)
        return section
    }
}
