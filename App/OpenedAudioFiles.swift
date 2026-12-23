import MidgarCore
import UIKit

/// Songs another app hands to Flaccy ("Open in Flaccy" in Files, AirDrop, a share sheet) join the library through the
/// same import as the Files picker and then play. A file opened in place is read where it lies. A copy the system left
/// in `Documents/Inbox` sits inside the library folder, where the next scan would index it under that folder's name,
/// so it is moved out first and imported once under its own name like any picked file. That copy is often the only
/// one on the device: it leaves its waiting place only by landing in the library, and otherwise goes back to the Inbox.
/// No scan takes a playlist for a song, so one is read where it lies.
final class OpenedAudioFiles {

    private weak var library: LibraryViewController?
    private weak var host: UIView?

    /// The waiting folders of imports still running, which the sweep for stranded files leaves alone.
    private static var running: Set<String> = []

    init(library: LibraryViewController, host: UIView) {
        self.library = library
        self.host = host
        Self.handBackStranded()
    }

    func open(_ urls: [URL]) {
        guard let library, !urls.isEmpty else { return }
        let staging = Self.stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        Self.running.insert(staging.lastPathComponent)
        let files = OpenedMusic.ordered(
            urls.enumerated().map {
                PlaylistImporter.isPlaylist($1) ? $1 : Self.movedOutOfInbox($1, to: staging.appendingPathComponent(String($0)))
            }
        )
        MidgarLog.info("Opened from another app: \(files.count) file(s)", category: .content)
        library.importFiles(at: files, reportingIn: host) { outcome in
            let returned = OpenedMusic.settle(staging, after: outcome, handingBackTo: Self.inbox)
            Self.running.remove(staging.lastPathComponent)
            if !returned.isEmpty {
                MidgarLog.notice("\(returned.count) opened file(s) the import did not take went back to the Inbox", category: .content)
            }
            Self.removeInboxIfEmpty()
            let tracks = OpenedMusic.tracks(landedBy: outcome, among: Library.shared.allTracks)
            guard !tracks.isEmpty else { return }
            MidgarLog.info("Playing \(tracks.count) opened song(s)", category: .content)
            AudioPlayer.local.play(tracks, startingAt: 0)
        }
    }

    private static var inbox: URL {
        LibraryPaths.root.appendingPathComponent("Inbox", isDirectory: true)
    }

    /// Where a delivery waits while its import runs: outside the library folder, so no scan indexes it there, and
    /// outside the temporary folder, which the system may empty while the app is not running.
    private static var stagingRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenedAudio", isDirectory: true)
    }

    /// Hands back what an import that never finished left waiting, because the app was closed or stopped while it
    /// ran. The next scan finds those songs in the Inbox.
    private static func handBackStranded() {
        let sessions = (try? FileManager.default.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil)) ?? []
        for session in sessions where !running.contains(session.lastPathComponent) {
            let returned = OpenedMusic.handBack(from: session, to: inbox)
            guard !returned.isEmpty else { continue }
            MidgarLog.notice("\(returned.count) opened file(s) from an import that never finished went back to the Inbox", category: .content)
        }
    }

    /// The file itself unless the system delivered it into the Inbox; from there it is renamed into `folder`, which
    /// costs nothing on the same volume. A move that fails leaves the file where it is, and the import then finds it
    /// already inside the library and plays it from there.
    private static func movedOutOfInbox(_ url: URL, to folder: URL) -> URL {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        guard parent == inbox.resolvingSymlinksInPath().path else { return url }
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            MidgarLog.error("An opened file stayed in the Inbox: \(error.localizedDescription)", category: .content)
            return url
        }
    }

    private static func removeInboxIfEmpty() {
        guard let left = try? FileManager.default.contentsOfDirectory(atPath: inbox.path), left.isEmpty else { return }
        try? FileManager.default.removeItem(at: inbox)
    }
}
