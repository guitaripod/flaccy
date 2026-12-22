import AppKit
import FlaccyServerEmbed
import MidgarCore

/// Takes the library this Mac has just read to the iPhone in one step: Share this Mac's library is turned on and the code
/// Flaccy on the iPhone scans comes up. It asks first with the words Settings uses, because sharing opens the library to
/// the devices on this network.
enum ListenOnIPhone {

    static var title: String { String(localized: "Listen on Your iPhone…") }

    /// Offered while this Mac holds songs of the person's own that no other device can play yet: not for the sample album
    /// or songs that stream from a server, and not once the library is shared, when Settings adds more devices.
    static var isOffered: Bool {
        guard !MacLibrarySharing.shared.isEnabled else { return false }
        let sampleNames = SampleMusicService.sampleFileNames
        return Library.shared.allTracks.contains {
            $0.fileURL.isFileURL && !SampleMusicService.isSample($0.fileURL, among: sampleNames)
        }
    }

    static func start(in window: NSWindow?) {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        MidgarLog.info("Home: share this Mac's library with an iPhone", category: .ui)
        guard !MacLibrarySharing.shared.hasBeenIntroduced, let window else {
            share(in: window)
            return
        }
        let alert = NSAlert()
        alert.messageText = SharingCopy.introTitle
        alert.informativeText = SharingCopy.explanation
        alert.addButton(withTitle: SharingCopy.share)
        alert.addButton(withTitle: SharingCopy.notNow)
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            share(in: window)
        }
    }

    private static func share(in window: NSWindow?) {
        let sharing = MacLibrarySharing.shared
        sharing.hasBeenIntroduced = true
        sharing.setEnabled(true)
        window?.contentViewController?.presentAsSheet(AddDevicePanelViewController(sharing: sharing))
    }
}
