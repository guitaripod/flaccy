import AVFoundation
import FlaccyEngine
import MidgarCore
import MidgarStage
import MidgarUI
import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        if Self.isBeforeFirstUnlock { exit(EXIT_SUCCESS) }
        #if DEBUG
        ScanBench.prepare()
        #endif
        FlaccyMidgar.configureLogging()
        MidgarFilmPace.slowWindows()
        #if DEBUG
        ScanBench.start()
        MidgarFrameWatch.shared.startIfRequested()
        #endif
        FlaccyMidgar.shared.start()
        MidgarHeroRenderer.prepare()
        ReviewPrompt.start()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        } catch {
            MidgarLog.error("Audio session category failed: \(error.localizedDescription)", category: .playback)
        }

        UNUserNotificationCenter.current().delegate = self
        AppCommands.configureMainMenu()
        TextSizeFollower.shared.start()
        ServerSyncBackgroundRefresh.register()
        LibraryGate.shared.whenOpen(startWithLibrary)
        LibraryGate.shared.open()
        return true
    }

    /// Starts everything that reads or writes the library, once it is open.
    private func startWithLibrary() {
        EqualizerEngine.shared.start()
        SoundCheckStore.shared.start()
        InterruptionResumeWatcher.shared.start()
        SongVersions.shared.start()
        if !Self.isScanBench {
            WatchSyncService.shared.activate()
        }
        PurchaseManager.shared.start()
        ShortcutParameterRefresh.shared.start()
        PlaylistPlayheadRecorder.shared.start()
        WidgetShelfPublisher.shared.start()
        ServerSyncLifecycle.shared.launched()
        PlayOnActivityPublisher.shared.start()
        DiskCaches.keepTidy()

        if !Self.isScanBench {
            Task {
                await AudioPlayer.shared.retryPendingScrobbles()
                ListenHistorySync.shared.start()
            }
        }
    }

    /// Whether iOS started Flaccy by itself after a restart, before the device was unlocked once. Nobody is looking and
    /// nothing of the person's can be read, neither the library nor the settings, and a launch that went on would keep the
    /// empty settings it met after the unlock, so it ends and the next one finds everything. A device that is only locked,
    /// as while music plays in a pocket, hands the library over.
    private static var isBeforeFirstUnlock: Bool {
        !UIApplication.shared.isProtectedDataAvailable && DatabaseManager.isLibraryHeldBack
    }

    func applicationWillTerminate(_ application: UIApplication) {
        guard LibraryGate.shared.isOpen else { return }
        WidgetShelfPublisher.shared.markStopped()
    }

    private static var isScanBench: Bool {
        #if DEBUG
        ScanBench.isRunning
        #else
        false
        #endif
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        switch (
            userInfo[RecapNotificationScheduler.destinationUserInfoKey] as? String,
            userInfo[TrialReminderScheduler.destinationUserInfoKey] as? String
        ) {
        case (RecapNotificationScheduler.yearInMusicDestination?, _):
            presentYearInMusic()
        case (_, TrialReminderScheduler.paywallDestination?):
            MidgarLog.info("Trial reminder tapped: \(response.notification.request.identifier)", category: .purchases)
            PurchaseManager.shared.requestPaywall()
        default:
            break
        }
    }

    private func presentYearInMusic() {
        guard LibraryGate.shared.isOpen else { return }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
        guard let root = scene?.keyWindow?.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        guard !(top is YearInMusicViewController) else { return }
        top.present(YearInMusicViewController(), animated: true)
    }
}
