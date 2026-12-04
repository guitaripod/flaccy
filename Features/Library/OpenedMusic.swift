import FlaccyCore
import Foundation
import MidgarCore

/// Music another app handed to Flaccy: a song opened from Files or the Finder, sent by AirDrop, shared from a browser
/// or a chat. It joins the library through the same import as Add Music and then plays, which is what opening a song
/// means.
nonisolated enum OpenedMusic {

    /// The handed-over files in the order they play: by name, the way a folder lists them.
    static func ordered(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The library's songs an import brought in or found already there, in the order they play. The import says
    /// where each one lies, so a song filed beside another of the same name is the one that plays.
    static func tracks(landedBy outcome: LibraryImportOutcome, among tracks: [Track]) -> [Track] {
        Self.tracks(at: outcome.landed.map { LibraryPaths.storedPath($0.path) }, among: tracks)
    }

    /// The library's songs at `paths`, in the order of `paths`.
    static func tracks(at paths: [String], among tracks: [Track]) -> [Track] {
        let place = Dictionary(paths.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return tracks
            .compactMap { track in place[LibraryPaths.relativePath(of: track.fileURL)].map { (place: $0, track: track) } }
            .sorted { $0.place < $1.place }
            .map(\.track)
    }

    /// Removes from `staging` the songs an import says are in the library now, hands the music that is left back to
    /// `inbox` and removes `staging`. A handed-over file is often the only copy on the device, so one the import
    /// refused, failed on or never reached stays where the library and the Files app still find it. Returns where
    /// that music went.
    @discardableResult
    static func settle(_ staging: URL, after outcome: LibraryImportOutcome, handingBackTo inbox: URL) -> [URL] {
        let stagingPath = canonicalPath(staging) + "/"
        for song in outcome.landed where canonicalPath(song.source).hasPrefix(stagingPath) {
            try? FileManager.default.removeItem(at: song.source)
        }
        return handBack(from: staging, to: inbox)
    }

    /// Moves every file or folder that still holds music out of the numbered folders of `staging` into `inbox`,
    /// each under a free name, and removes `staging` with whatever else it held. A move that fails leaves `staging`
    /// in place for the next attempt. Returns where the music went.
    @discardableResult
    static func handBack(from staging: URL, to inbox: URL) -> [URL] {
        let fileManager = FileManager.default
        var returned: [URL] = []
        var everythingMoved = true
        for slot in contents(of: staging) {
            for entry in contents(of: slot) where holdsMusic(entry) {
                do {
                    try fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
                    let destination = freePlace(for: entry.lastPathComponent, in: inbox)
                    try fileManager.moveItem(at: entry, to: destination)
                    returned.append(destination)
                } catch {
                    everythingMoved = false
                    MidgarLog.error("An opened file could not go back to the Inbox: \(error.localizedDescription)", category: .content)
                }
            }
        }
        if everythingMoved { try? fileManager.removeItem(at: staging) }
        return returned
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// Whether `url` is a music file or a folder with one anywhere inside, in a format Flaccy plays or not.
    private static func holdsMusic(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        guard isDirectory.boolValue else { return isMusic(url) }
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return false }
        return files.contains { ($0 as? URL).map(isMusic) ?? false }
    }

    private static func isMusic(_ url: URL) -> Bool {
        ImportPlan.recognizedAudioExtensions.contains(url.pathExtension.lowercased())
    }

    /// `name` in `folder`, or the first `stem_n.ext` nothing lies at.
    private static func freePlace(for name: String, in folder: URL) -> URL {
        let stem = (name as NSString).deletingPathExtension
        let pathExtension = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var counter = 0
        while FileManager.default.fileExists(atPath: candidate.path) {
            counter += 1
            candidate = folder.appendingPathComponent(pathExtension.isEmpty ? "\(stem)_\(counter)" : "\(stem)_\(counter).\(pathExtension)")
        }
        return candidate
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
