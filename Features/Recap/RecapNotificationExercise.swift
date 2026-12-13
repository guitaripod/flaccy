#if DEBUG && os(iOS)
import MidgarCore
import QuartzCore
import UIKit
import UserNotifications

/// Times the work a Recap notification refresh does for its story card — the year's play history aggregated, its top
/// covers decoded, and the card drawn and PNG-encoded — and the refresh itself when this device lets notifications be
/// scheduled, and fails when either holds a frame longer than `stallBudget`. Logs `RECAP NOTIFICATION PASSED` with
/// both times and the longest frame gap each left, `RECAP NOTIFICATION FAILED` otherwise.
///
/// Launch with `--exercise-recap-notification` (on a device `FLACCY_ARGS`), then read the app log.
@MainActor
enum RecapNotificationExercise {

    static let launchArgument = "--exercise-recap-notification"

    /// A dropped frame is more than one display refresh missed: two 60 Hz frames, four on a 120 Hz screen.
    private static let stallBudget: CFTimeInterval = 0.034

    static func runIfRequested() {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run() }
    }

    private static func run() async {
        let assertion = UIApplication.shared.beginBackgroundTask(withName: "RecapNotificationExercise")
        defer { UIApplication.shared.endBackgroundTask(assertion) }
        await waitForSettledLibrary()
        let scheduler = RecapNotificationScheduler.shared
        if scheduler.frequency == .off {
            _ = await scheduler.setFrequency(.weekly)
        }

        let recorder = FrameGapRecorder { true }
        recorder.start()
        try? await Task.sleep(for: .milliseconds(250))

        let attachmentStarted = CACurrentMediaTime()
        let attachment = await scheduler.exerciseStoryAttachment()
        let attachmentTime = CACurrentMediaTime() - attachmentStarted
        if let url = attachment?.url { try? FileManager.default.removeItem(at: url) }
        try? await Task.sleep(for: .milliseconds(250))

        let status = await scheduler.authorizationStatus()
        var schedule = ""
        var scheduleGap: CFTimeInterval?
        if status == .authorized || status == .provisional {
            let started = CACurrentMediaTime()
            await scheduler.refreshSchedule(force: true)
            schedule = ", refresh \(milliseconds(CACurrentMediaTime() - started)) ms"
            scheduleGap = recorder.gaps(after: started).map(\.length).max() ?? 0
        }
        try? await Task.sleep(for: .milliseconds(250))
        recorder.stop()

        let attachmentGap = recorder.gaps(after: attachmentStarted).map(\.length).max() ?? 0
        let longest = max(attachmentGap, scheduleGap ?? 0)
        let summary = "story card \(milliseconds(attachmentTime)) ms built\(attachment == nil ? " (none)" : "")"
            + "\(schedule), longest frame gap \(tenths(longest)) ms"
            + (scheduleGap == nil ? " (schedule skipped: notifications not authorized)" : "")
            + " over \(Library.shared.albums.count) albums and \(Library.shared.allTracks.count) tracks"
        let passed = longest < stallBudget
        MidgarLog.info("RECAP NOTIFICATION \(passed ? "PASSED" : "FAILED"): \(summary)", category: .performance)
    }

    private static func waitForSettledLibrary() async {
        var quietTicks = 0
        for _ in 0..<360 {
            let busy = Library.shared.isLoading || Library.shared.albums.isEmpty
            quietTicks = busy ? 0 : quietTicks + 1
            if quietTicks >= 4 { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        MidgarLog.error("RecapNotification: the library never settled", category: .performance)
    }

    private static func milliseconds(_ seconds: CFTimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }

    private static func tenths(_ seconds: CFTimeInterval) -> String {
        String(format: "%.1f", seconds * 1000)
    }
}
#endif
