import MidgarCore
#if DEBUG
import FlaccyCore
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Drives the Genres pages over the device's own library and proves the whole
/// path: every tagged album sits under each genre its tag names and untagged
/// ones under none, spellings that differ only in case, accents or punctuation
/// are one genre, the counts add up, the Library's Genres list shows every
/// genre, finds one by name and sorts by album count, and a genre's page lists
/// its albums and songs and the queue Play starts. Nothing is played or
/// written. Launch with `--exercise-genres` (on a device `FLACCY_ARGS`) and read
/// the app log for `GENRES EXERCISE PASSED`.
@MainActor
enum GenresExercise {

    static let launchArgument = "--exercise-genres"
    private static var failures = 0

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument)
                || ProcessInfo.processInfo.environment["FLACCY_ARGS"]?.contains(launchArgument) == true
        else { return }
        Task { await run() }
    }

    private static func run() async {
        let ready = await waitUntil(seconds: 90) { !Library.shared.albums.isEmpty && !Library.shared.isLoading }
        let isEverySongAsked = await Library.shared.settleDiskReading()
        report("every song was asked for its genre first", isEverySongAsked)
        let albums = Library.shared.albums
        report("the library loaded (\(albums.count) albums, \(Library.shared.allTracks.count) songs)", ready)
        guard ready else { return finish() }

        let started = Date()
        let genres = LibraryGenres.items(albums)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let tagged = albums.filter { !($0.genre ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        report("grouped \(tagged.count) tagged albums into \(genres.count) genres in \(elapsed) ms", !genres.isEmpty && elapsed < 2000)
        checkGrouping(albums: albums, genres: genres)
        checkList(genres: genres)
        guard let biggest = genres.max(by: { $0.albumCount < $1.albumCount }) else { return finish() }
        await checkPage(biggest)
        finish()
    }

    /// The shared rules hold over real tags: each genre once, every album under
    /// each genre its tag names, untagged albums nowhere, counts that add up.
    private static func checkGrouping(albums: [Album], genres: [GenreItem]) {
        let keys = genres.map(\.key)
        report("each genre is listed once", Set(keys).count == keys.count)
        report("no genre is blank or a bare number", genres.allSatisfy { !$0.name.isEmpty && Int($0.key) == nil })

        var spellings: [String: Set<String>] = [:]
        var misfiled = 0
        var membership: [String: Set<String>] = [:]
        for genre in genres {
            let members = LibraryGenres.genre(key: genre.key, in: albums)?.albums ?? []
            membership[genre.key] = Set(members.map(\.id))
            if members.count != genre.albumCount || LibraryGenres.tracks(of: members).count != genre.songCount {
                misfiled += 1
            }
        }
        var untaggedFiled = 0
        for album in albums {
            let artists = [album.artist] + album.tracks.map(\.artist)
            let names = Genres.names(in: album.genre, artists: artists)
            if names.isEmpty, membership.values.contains(where: { $0.contains(album.id) }) { untaggedFiled += 1 }
            for name in names {
                let key = Genres.key(name)
                spellings[key, default: []].insert(name)
                if membership[key]?.contains(album.id) != true { misfiled += 1 }
            }
        }
        report("every album sits under each genre its tag names, with matching counts", misfiled == 0)
        report("albums without a genre sit under none (no Unknown Genre bucket)", untaggedFiled == 0)
        let merged = spellings.filter { $0.value.count > 1 }
        let sample = merged.prefix(3).map { $0.value.sorted().joined(separator: " = ") }.joined(separator: "; ")
        report("\(merged.count) genres fold several spellings into one\(sample.isEmpty ? "" : ": \(sample)")", true)
    }

    /// The Library's Genres list as the view model builds it: all of them, a
    /// search by name, and the album-count sort.
    private static func checkList(genres: [GenreItem]) {
        let viewModel = LibraryViewModel()
        let previousSort = viewModel.genreSort
        viewModel.switchSegment(to: .genres)
        viewModel.setGenreSort(.name)
        let listed = viewModel.buildSnapshot().itemIdentifiers.compactMap { item -> GenreItem? in
            if case .genre(let genre) = item { return genre }
            return nil
        }
        report("the Genres list shows all \(genres.count) genres", listed.map(\.key) == genres.map(\.key))
        if let probe = genres.first(where: { $0.name.count > 3 }) {
            let query = LibrarySearch.Query(String(probe.name.lowercased().prefix(4)))
            report("searching \u{201C}\(probe.name.lowercased().prefix(4))\u{201D} finds \(probe.name)", viewModel.matchingGenres(listed, query: query).contains(probe))
        }
        viewModel.setGenreSort(.albumCount)
        let counts = viewModel.sortedGenres.map(\.albumCount)
        report("sorting by album count puts the biggest first (\(counts.first ?? 0) albums)", counts == counts.sorted(by: >))
        viewModel.setGenreSort(previousSort)
    }

    /// How many songs the genre's tile says it has by now. Songs the library holds twice are counted once as soon as the versions
    /// are known, which is a moment after launch.
    private static func songCount(of genre: GenreItem) -> Int? {
        LibraryGenres.genre(key: genre.key, in: Library.shared.albums)?.item.songCount
    }

    #if canImport(UIKit)
    /// Shows the Genres segment, then opens the biggest genre's page over the
    /// Library and checks its albums, songs and Play queue.
    private static func checkPage(_ genre: GenreItem) async {
        guard let tabs = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
            .compactMap(findTabs).first else {
            report("the Library is on screen", false)
            return
        }
        tabs.show(.library)
        let library = tabs.library
        let previous = library.viewModel.currentSegment
        library.select(segment: .genres)
        let shown = await waitUntil(seconds: 5) {
            library.dataSource.snapshot().itemIdentifiers.contains(.genre(genre))
        }
        report("the Genres segment lists \(genre.name)", shown)
        let navigation = tabs.libraryNavigation
        let page = GenreDetailViewController(genreKey: genre.key, name: genre.name)
        navigation.pushViewController(page, animated: false)
        let expected = LibraryGenres.genre(key: genre.key, in: Library.shared.albums)
        let loaded = await waitUntil(seconds: 5) { page.isViewLoaded && page.albums.count == genre.albumCount }
        report("the page lists \(genre.name)'s \(genre.albumCount) albums", loaded)
        let agrees = await waitUntil(seconds: 5) { page.tracks.count == songCount(of: genre) }
        report("the page lists its \(page.tracks.count) songs, as its tile says", !page.tracks.isEmpty && agrees)
        report("Play queues the page's songs album by album", page.tracks == LibraryGenres.tracks(of: expected?.albums ?? []))
        if ProcessInfo.processInfo.environment["FLACCY_GENRES_END"] == nil {
            navigation.popViewController(animated: false)
            library.select(segment: previous)
        }
    }

    private static func findTabs(_ controller: UIViewController) -> AppTabBarController? {
        if let tabs = controller as? AppTabBarController { return tabs }
        for child in controller.children {
            if let found = findTabs(child) { return found }
        }
        return controller.presentedViewController.flatMap(findTabs)
    }
    #else
    /// Builds the biggest genre's page and checks its albums, songs and Play queue.
    private static func checkPage(_ genre: GenreItem) async {
        let page = MacGenreDetailViewController(genreKey: genre.key)
        _ = page.view
        let expected = LibraryGenres.genre(key: genre.key, in: Library.shared.albums)
        report("the page lists \(genre.name)'s \(genre.albumCount) albums", page.albums.count == genre.albumCount)
        report("the page lists its \(page.tracks.count) songs, as its tile says", !page.tracks.isEmpty && page.tracks.count == songCount(of: genre))
        report("Play queues the page's songs album by album", page.tracks == LibraryGenres.tracks(of: expected?.albums ?? []))
        report("the page is titled \(genre.name)", page.name == genre.name)
    }
    #endif

    private static func finish() {
        MidgarLog.info(failures == 0 ? "GENRES EXERCISE PASSED" : "GENRES EXERCISE FAILED (\(failures))", category: .content)
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        if !passed { failures += 1 }
        MidgarLog.info("GenresExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .content)
    }
}
#endif
