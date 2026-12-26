#if DEBUG && os(iOS)
import MidgarCore
import QuartzCore
import UIKit

/// Walks the open player between the cover, the lyrics and the queue over whatever the device already has queued, the
/// way taps on its buttons do, and times the main thread through every move: how long the tap itself held it, and the
/// longest gap between two frames until the move had settled. The first round, which may build what the later ones
/// reuse, is reported apart. Logs a line a move and `PLAYER PAGES PASSED` when no move held the main thread longer than
/// `tapBudget` or dropped a frame longer than `gapBudget`, `PLAYER PAGES FAILED` otherwise.
///
/// Launch with `--exercise-player-pages` (on a device `FLACCY_ARGS=--exercise-player-pages`).
@MainActor
enum PlayerPagesExercise {

    static let launchArgument = "--exercise-player-pages"

    private static let tapBudget: CFTimeInterval = 0.018
    private static let gapBudget: CFTimeInterval = 0.034
    private static let settle: Duration = .milliseconds(900)
    private static let rounds = 4
    private static let walk: [NowPlayingViewController.CenterState] = [.lyrics, .queue, .lyrics, .artwork, .queue, .artwork]

    private struct Move {
        let round: Int
        let name: String
        let tap: CFTimeInterval
        let gap: CFTimeInterval
        let late: Int
    }

    static func runIfRequested(player: PlayerContainerViewController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(player: player) }
    }

    private static func run(player: PlayerContainerViewController) async {
        guard await waitForQueue() else {
            MidgarLog.info("PLAYER PAGES SKIPPED: nothing in the queue", category: .performance)
            return
        }
        try? await Task.sleep(for: .seconds(3))
        if player.isDocked { player.expand() }
        try? await Task.sleep(for: .seconds(4))
        let screen = player.debugNowPlayingController
        let recorder = FrameGapRecorder { false }
        recorder.start()
        try? await Task.sleep(for: .seconds(1))
        var moves: [Move] = []
        for round in 0..<rounds {
            for state in walk {
                let from = screen.centerState
                let tapped = CACurrentMediaTime()
                screen.setCenterState(state)
                let held = CACurrentMediaTime() - tapped
                try? await Task.sleep(for: settle)
                let gaps = recorder.gaps(after: tapped).map(\.length)
                let frame = median(of: gaps)
                moves.append(Move(
                    round: round, name: "\(from) -> \(state)", tap: held, gap: gaps.max() ?? 0,
                    late: gaps.filter { $0 > frame * 1.5 }.count
                ))
            }
        }
        recorder.stop()
        report(moves)
    }

    private static func report(_ moves: [Move]) {
        for move in moves {
            MidgarLog.info(
                "Player pages round \(move.round) \(move.name): tap held \(text(move.tap)) ms, longest gap \(text(move.gap)) ms, "
                    + "\(move.late) late frames",
                category: .performance
            )
        }
        let first = moves.filter { $0.round == 0 }, later = moves.filter { $0.round > 0 }
        let passed = moves.allSatisfy { $0.tap <= tapBudget && $0.gap <= gapBudget }
        MidgarLog.info(
            "PLAYER PAGES \(passed ? "PASSED" : "FAILED"): first round tap \(worst(first, \.tap)) ms gap \(worst(first, \.gap)) ms; "
                + "later rounds tap \(worst(later, \.tap)) ms, median \(text(median(of: later.map(\.tap)))) ms, "
                + "gap \(worst(later, \.gap)) ms, late frames \(later.map(\.late).reduce(0, +)) in \(later.count) moves",
            category: .performance
        )
    }

    private static func worst(_ moves: [Move], _ part: KeyPath<Move, CFTimeInterval>) -> String {
        text(moves.map { $0[keyPath: part] }.max() ?? 0)
    }

    private static func text(_ seconds: CFTimeInterval) -> String {
        String(format: "%.1f", seconds * 1_000)
    }

    private static func median(of values: [CFTimeInterval]) -> CFTimeInterval {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    private static func waitForQueue() async -> Bool {
        for _ in 0..<120 {
            if AudioPlayer.shared.currentTrack != nil, !Library.shared.isLoading { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }
}
#endif
