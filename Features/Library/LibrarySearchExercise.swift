import MidgarCore
#if DEBUG
import FlaccyCore
import UIKit

/// Types an album's title into the Library's search bar on Albums, then picks
/// Songs in the segment picker the way a tap does, and checks that the search
/// ended there: the bar is empty and closed and Songs lists every song. Holds
/// each step `FLACCY_LIBRARY_SEARCH_STEP` seconds (default 2) for a device
/// capture. Logs `LibrarySearchExercise PASS/FAIL` per check and `LIBRARY
/// SEARCH EXERCISE PASSED` or `FAILED`. Launch with `--exercise-library-search`.
@MainActor
enum LibrarySearchExercise {

    static let launchArgument = "--exercise-library-search"

    private static var results: [Bool] = []

    static func runIfRequested(tabs: AppTabBarController) {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        Task { await run(tabs: tabs) }
    }

    private static func run(tabs: AppTabBarController) async {
        guard await libraryArrived(), let album = Library.shared.albums.first else {
            return MidgarLog.error("LIBRARY SEARCH EXERCISE FAILED: the library never loaded", category: .general)
        }
        let step = Duration.seconds(Double(ProcessInfo.processInfo.environment["FLACCY_LIBRARY_SEARCH_STEP"] ?? "") ?? 2)
        let library = tabs.library
        tabs.show(.library)
        try? await Task.sleep(for: .seconds(1))
        library.select(segment: .albums)

        library.searchController.isActive = true
        library.searchController.searchBar.text = album.title
        library.updateSearchResults(for: library.searchController)
        try? await Task.sleep(for: step)
        report("typing filters Albums (\(album.title))", library.viewModel.searchQuery == album.title)

        library.select(segment: .songs)
        try? await Task.sleep(for: step)
        report("Songs is open", library.viewModel.currentSegment == .songs)
        report("picking Songs empties the search bar", (library.searchController.searchBar.text ?? "").isEmpty)
        report("picking Songs closes the search bar", !library.searchController.isActive)
        report("Songs is not filtered", library.viewModel.searchQuery.isEmpty)

        let passed = results.allSatisfy { $0 }
        let line = "LIBRARY SEARCH EXERCISE \(passed ? "PASSED" : "FAILED"): \(results.filter { $0 }.count) of \(results.count)"
        if passed { MidgarLog.info(line, category: .general) } else { MidgarLog.error(line, category: .general) }
    }

    private static func libraryArrived() async -> Bool {
        for _ in 0..<120 {
            if !Library.shared.albums.isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    private static func report(_ expectation: String, _ passed: Bool) {
        results.append(passed)
        let line = "LibrarySearchExercise \(passed ? "PASS" : "FAIL"): \(expectation)"
        if passed { MidgarLog.info(line, category: .general) } else { MidgarLog.error(line, category: .general) }
    }
}
#endif
