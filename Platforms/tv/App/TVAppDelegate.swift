import AVFoundation
import FlaccyEngine
import MidgarCore
import MidgarStage
import UIKit

@main
final class TVAppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        FlaccyMidgar.configureLogging()
        FlaccyMidgar.shared.start()
        MidgarHeroRenderer.prepare()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        } catch {
            MidgarLog.error("Audio session category failed: \(error.localizedDescription)", category: .playback)
        }
        LibraryGate.shared.whenOpen(startWithLibrary)
        LibraryGate.shared.open()
        return true
    }

    /// Starts everything that reads or writes the library, once it is open.
    private func startWithLibrary() {
        #if DEBUG
        TVDebugDrive.seedIfRequested()
        TVDebugDrive.startIfRequested()
        #endif
        EqualizerEngine.shared.start()
        SoundCheckStore.shared.start()
        SongVersions.shared.start()
        PurchaseManager.shared.start()
        PlaylistPlayheadRecorder.shared.start()
        ServerSyncLifecycle.shared.launched()
        TVServerKeeper.shared.launched()
        AudioPlayer.shared.restoreQueueState()
        DiskCaches.keepTidy()
        Task {
            await Library.shared.reload()
            await AudioPlayer.shared.retryPendingScrobbles()
            ListenHistorySync.shared.start()
        }
    }
}
