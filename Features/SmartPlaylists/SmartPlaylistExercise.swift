import MidgarCore
#if DEBUG
import FlaccyCore
import FlaccyEngine
import Foundation
import GRDB
#if canImport(UIKit)
import UIKit
#endif

/// Drives smart playlists over the device's own library and proves the whole path: the editor's form saves a playlist
/// of loved songs that the list counts; an open playlist takes in a love and lets it go again; new rules with a limit
/// rename it and cut it to one song; on the iPhone and iPad its page lists those songs and closes when the playlist is
/// deleted. The love is written to the library only (never to Last.fm) and undone, and the playlist is deleted before it
/// finishes. Launch with `--exercise-smart-playlists` (on a device `FLACCY_ARGS`) and read the app log for
/// `SMART PLAYLIST EXERCISE PASSED`.
@MainActor
enum SmartPlaylistExercise {

    static let launchArgument = "--exercise-smart-playlists"
    private static var failures = 0

    static func runIfRequested() {
        guard CommandLine.arguments.contains(launchArgument)
                || ProcessInfo.processInfo.environment["FLACCY_ARGS"]?.contains(launchArgument) == true
        else { return }
        Task { await run() }
    }

    private static func run() async {
        let ready = await waitUntil(seconds: 60) { !Library.shared.allTracks.isEmpty && !Library.shared.isLoading }
        report("the library loaded (\(Library.shared.allTracks.count) songs)", ready)
        let db = DatabaseManager.shared
        guard ready, let song = Library.shared.allTracks.first(where: { $0.remoteSong == nil }) else {
            report("a song on this device", false)
            return finish()
        }
        let path = LibraryPaths.relativePath(of: song.fileURL)
        let wasLoved = (try? db.fetchLovedFileURLs().contains(path)) ?? false
        if wasLoved { try? db.markLoved(paths: [path], loved: false) }

        var form = SmartPlaylistForm()
        report("a new form cannot save without a name", form.problem == .missingName)
        form.name = "Smart Exercise"
        let row = form.rows[0].id
        form.setField(.loved, row: row)
        report("a loved rule needs nothing more", form.problem == nil)
        let saved = try? SmartPlaylistLibrary.save(form, over: nil)
        report("the form saved a smart playlist", saved != nil)
        guard let id = saved else {
            restore(path: path, loved: wasLoved)
            return finish()
        }

        let loved = (try? db.fetchLovedFileURLs()) ?? []
        let item = await SmartPlaylistLibrary.items().first { $0.id == id }
        report("the list counts \(item?.songCount ?? -1) loved songs of \(loved.count)", item?.songCount == loved.count)

        var seen: [Int] = []
        let token = db.observeSmartPlaylistSongs(id: id) { songs in seen.append(songs?.fileURLs.count ?? -1) }
        _ = await waitUntil(seconds: 5) { !seen.isEmpty }
        let before = seen.last ?? -1
        try? db.markLoved(paths: [path], loved: true)
        report("a love reaches the open playlist", await waitUntil(seconds: 5) { seen.last == before + 1 })
        try? db.markLoved(paths: [path], loved: false)
        report("taking the love back leaves it", await waitUntil(seconds: 5) { seen.last == before })

        var narrowed = SmartPlaylistForm(name: "Smart Exercise One", rules: db.fetchSmartPlaylistOrNil(id: id)?.decodedRules)
        narrowed.setField(.artist, row: narrowed.rows[0].id)
        narrowed.setOperator(.is, row: narrowed.rows[0].id)
        narrowed.setText(song.artist, row: narrowed.rows[0].id)
        narrowed.limited = true
        narrowed.limitCount = "1"
        narrowed.limitBy = .mostPlayed
        _ = try? SmartPlaylistLibrary.save(narrowed, over: id)
        report("new rules with a limit cut it to one song", await waitUntil(seconds: 5) { seen.last == 1 })
        report("the rename was stored", db.fetchSmartPlaylistOrNil(id: id)?.name == "Smart Exercise One")

        #if canImport(UIKit)
        await checkPage(id: id)
        #else
        try? SmartPlaylistLibrary.delete(id: id)
        #endif
        report("deleting it closes the observation", await waitUntil(seconds: 5) { seen.last == -1 })
        token.cancel()
        let gone = await SmartPlaylistLibrary.items().contains { $0.id == id }
        report("the list no longer shows it", !gone)
        restore(path: path, loved: wasLoved)
        finish()
    }

    #if canImport(UIKit)
    /// Opens the playlist's page over the Library, checks it lists the one song, then deletes the playlist and waits
    /// for the page to close.
    private static func checkPage(id: Int64) async {
        guard let tabs = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
            .compactMap(findTabs).first else {
            report("the Library is on screen", false)
            try? SmartPlaylistLibrary.delete(id: id)
            return
        }
        tabs.show(.library)
        let navigation = tabs.libraryNavigation
        let page = SmartPlaylistViewController(playlistID: id, name: "")
        navigation.pushViewController(page, animated: false)
        report("the page lists the song", await waitUntil(seconds: 5) { page.tracks.count == 1 })
        report("the page took the name", page.name == "Smart Exercise One")
        try? SmartPlaylistLibrary.delete(id: id)
        report("deleting the playlist closes its page", await waitUntil(seconds: 5) { !navigation.viewControllers.contains(page) })
    }

    private static func findTabs(_ controller: UIViewController) -> AppTabBarController? {
        if let tabs = controller as? AppTabBarController { return tabs }
        for child in controller.children {
            if let found = findTabs(child) { return found }
        }
        return controller.presentedViewController.flatMap(findTabs)
    }
    #endif

    private static func restore(path: String, loved: Bool) {
        try? DatabaseManager.shared.markLoved(paths: [path], loved: loved)
    }

    private static func finish() {
        MidgarLog.info(
            failures == 0 ? "SMART PLAYLIST EXERCISE PASSED" : "SMART PLAYLIST EXERCISE FAILED (\(failures))", category: .content
        )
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
        MidgarLog.info("SmartPlaylistExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .content)
    }
}

private extension DatabaseManager {

    func fetchSmartPlaylistOrNil(id: Int64) -> SmartPlaylistRecord? {
        (try? fetchSmartPlaylist(id: id)) ?? nil
    }
}
#endif
