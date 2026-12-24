import AppKit

/// The two places the words in the search field are looked for: the library, and Discover, which has the music that is not in
/// it. A switch beside the field offers both for as long as there are words in it.
final class SearchScope {

    static let identifier = NSToolbarItem.Identifier("SearchScope")

    let item: NSToolbarItemGroup
    /// The page of the library that was looked at last, for the way back from Discover.
    private var page = SidebarSection.albums
    private var observers: [NSObjectProtocol] = []

    init() {
        item = NSToolbarItemGroup(
            itemIdentifier: Self.identifier, titles: [SidebarSection.albums.groupTitle, DiscoverCopy.discover], selectionMode: .selectOne,
            labels: nil, target: nil, action: #selector(choose)
        )
        item.controlRepresentation = .expanded
        item.target = self
        observers = [.flaccySearchQueryChanged, .flaccySectionDidChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.show() }
            }
        }
        show()
    }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Shows which of the two is being looked through, and neither on a page that has nothing to search.
    private func show() {
        item.isHidden = LibrarySearchState.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let section = ActiveSection.current else { return }
        if section.isOfTheLibrary { page = section }
        item.selectedIndex = section == .discover ? 1 : section.isOfTheLibrary ? 0 : -1
    }

    @objc private func choose() {
        LibraryNavigator.search(in: item.selectedIndex == 1 ? .discover : page)
    }
}
