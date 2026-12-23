#if DEBUG && os(iOS)
import MidgarCore
import QuartzCore
import UIKit

/// Opens Year in Music over the listening history on the device, for the newest year that has any, the way the
/// Recap tab's button does, then saves what a person sees and what they would share into
/// `Documents/Year In Music Exercise`: the screen once the cards have risen into place, and every card (the five
/// stories and the feed poster) in each theme. Logs the year it drew, the longest frame the main thread missed while
/// the screen opened and how long a card takes: `YEAR IN MUSIC PASSED` when every card rendered at its export size and
/// no frame stalled longer than `stallBudget`, `YEAR IN MUSIC FAILED` otherwise.
///
/// Launch with `--exercise-year-in-music`; the library is left to settle first.
@MainActor
enum YearInMusicExercise {

    static let launchArgument = "--exercise-year-in-music"

    private static let stallBudget: CFTimeInterval = 0.1

    static func runIfRequested(tabs: AppTabBarController) {
        guard CommandLine.arguments.contains(launchArgument) else { return }
        Task { await run(tabs: tabs) }
    }

    private static func run(tabs: AppTabBarController) async {
        await waitForSettledLibrary()
        let year = YearInMusicService.shared.availableYears().max() ?? Calendar.listening.component(.year, from: Date())
        let folder = outputFolder()

        let recorder = FrameGapRecorder { true }
        recorder.start()
        let opened = CACurrentMediaTime()
        let screen = YearInMusicViewController(year: year)
        var top: UIViewController = tabs
        while let presented = top.presentedViewController { top = presented }
        top.present(screen, animated: true)
        try? await Task.sleep(for: .seconds(4))
        recorder.stop()
        let longestGap = recorder.gaps(after: opened).map(\.length).max() ?? 0
        save(snapshot(of: screen.view), named: "Screen", in: folder)

        let data = YearInMusicService.shared.compute(year: year)
        let artwork = StoryArtwork.resolve(for: data)
        var failures: [String] = []
        let rendered = CACurrentMediaTime()
        for theme in StoryTheme.all(for: data, artwork: artwork) {
            for slide in StorySlide.allCases {
                let image = StoryCardRenderer.makeImage(slide: slide, data: data, artwork: artwork, theme: theme)
                if image.map({ $0.size.height * $0.scale }) != 1920 { failures.append("\(theme.name) \(slide.displayName)") }
                save(image, named: "\(theme.name) \(slide.rawValue) \(slide.displayName)", in: folder)
            }
            let poster = StoryCardRenderer.makeImage(slide: .poster, data: data, artwork: artwork, theme: theme, format: .post)
            if poster.map({ $0.size.height * $0.scale }) != 1350 { failures.append("\(theme.name) post") }
            save(poster, named: "\(theme.name) post", in: folder)
        }
        let perCard = (CACurrentMediaTime() - rendered) / Double(max(1, StoryTheme.all(for: data, artwork: artwork).count * 6))

        let summary = "\(year): \(data.totalPlays) plays, \(data.totalMinutes) minutes, \(data.topArtists.count) top artists, "
            + "\(artwork.collage.compactMap { $0 }.count) covers, months \(data.monthlyPlays), "
            + "longest frame gap while opening \(milliseconds(longestGap)) ms, \(milliseconds(perCard)) ms a card"
        let passed = data.hasContent && failures.isEmpty && longestGap < stallBudget
        MidgarLog.info(
            "YEAR IN MUSIC \(passed ? "PASSED" : "FAILED"): \(summary)\(failures.isEmpty ? "" : ", wrong size: \(failures)")",
            category: .performance
        )
    }

    private static func outputFolder() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Year In Music Exercise", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func snapshot(of view: UIView) -> UIImage {
        UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage?, named name: String, in folder: URL) {
        guard let png = image?.pngData() else { return }
        try? png.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private static func waitForSettledLibrary() async {
        var quietTicks = 0
        for _ in 0..<360 {
            let busy = Library.shared.isLoading || Library.shared.albums.isEmpty
            quietTicks = busy ? 0 : quietTicks + 1
            if quietTicks >= 4 { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        MidgarLog.error("YearInMusic: the library never settled", category: .performance)
    }

    private static func milliseconds(_ seconds: CFTimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}
#endif
