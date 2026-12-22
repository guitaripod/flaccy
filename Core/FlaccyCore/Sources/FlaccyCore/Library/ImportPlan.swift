import Foundation

/// What an import copies and where each file lands, decided before a byte
/// moves so every client files a picked folder the same way.
///
/// A picked file lands at the top of the import root under its own name. A
/// picked folder keeps its own name as the top folder with its whole tree
/// beneath it: album credits are resolved per containing folder, so flattening
/// a compilation's folder into one directory would split it back into one
/// album per performer. Lyrics sidecars travel with the music they sit beside,
/// and so does the one picture of a folder that says it is the cover, where a
/// song of the pick may use it (`FolderCovers`). Nothing else does. A file that
/// already lives inside the library is counted, never copied into it a second
/// time.
///
/// Mirrored in Rust as `linux/shared/src/import_plan.rs`; both halves are
/// pinned by tests asserting the same placements. Cloud placeholders are the
/// one Apple-only branch, because only Apple file providers leave them.
public enum ImportPlan {

    public static let lyricsExtensions: Set<String> = ["lrc", "elrc"]

    /// Audio formats people keep music in, whether or not the importing client
    /// plays them, so an import can name what it passed over instead of
    /// reporting that it found nothing.
    public static let recognizedAudioExtensions: Set<String> = [
        "flac", "m4a", "aac", "alac", "mp3", "wav", "aiff", "aif", "aifc", "caf",
        "ogg", "oga", "opus", "ape", "wv", "dsf", "dff", "wma", "mka", "mpc", "tta", "m4p",
    ]

    /// iTunes Store purchases from before 2009, locked to Apple's Music app; an import names them so the person knows why.
    public static let protectedExtension = "m4p"

    /// Archives an album download often arrives in; the music inside is not
    /// reached until the person unpacks it.
    public static let archiveExtensions: Set<String> = ["zip"]

    public enum Kind: Equatable, Sendable {
        case audio
        case lyrics
        /// The front cover lying beside the music. It is never counted, and one that is already there stays.
        case cover
    }

    public struct Item: Equatable, Sendable {
        public let source: URL
        /// Slash-separated path under the import root.
        public let destination: String
        public let kind: Kind
        /// Nil for a cloud placeholder whose bytes are not on this device yet.
        public let size: Int64?

        public init(source: URL, destination: String, kind: Kind, size: Int64?) {
            self.source = source
            self.destination = destination
            self.kind = kind
            self.size = size
        }
    }

    public struct Plan: Equatable, Sendable {
        public let items: [Item]
        /// Audio files among the picked sources that already live inside the library.
        public let alreadyInLibrary: Int
        /// Audio files passed over because this client does not play their format, counted by lowercased extension.
        public let unplayable: [String: Int]
        /// Archives passed over, whose music is not reached until they are unpacked.
        public let archives: Int

        public init(items: [Item], alreadyInLibrary: Int, unplayable: [String: Int] = [:], archives: Int = 0) {
            self.items = items
            self.alreadyInLibrary = alreadyInLibrary
            self.unplayable = unplayable
            self.archives = archives
        }
    }

    public enum Placement: Equatable, Sendable {
        case copy(to: String)
        case alreadyPresent
        /// A newer version of the song already at this path: the picked file overwrites it.
        case replace(at: String)
    }

    public struct Placed: Equatable, Sendable {
        public let item: Item
        public let placement: Placement
        /// For `.alreadyPresent`, the slash-separated path under the import root of the copy that is already there.
        public let presentAt: String?

        public init(item: Item, placement: Placement, presentAt: String? = nil) {
            self.item = item
            self.placement = placement
            self.presentAt = presentAt
        }
    }

    /// Walks every picked source. Hidden files and folders are skipped, a
    /// folder reached twice through a symlink is walked once, and the order is
    /// stable so two runs over the same tree plan the same copies.
    public static func plan(
        picked: [URL],
        libraryRoot: URL,
        audioExtensions: Set<String>,
        fileManager: FileManager = .default
    ) -> Plan {
        var walk = Walk(
            libraryRoot: canonicalPath(libraryRoot),
            audioExtensions: Set(audioExtensions.map { $0.lowercased() }),
            fileManager: fileManager
        )
        for source in picked {
            let name = source.lastPathComponent
            let top = name.isEmpty || name == "/" ? [] : [name]
            if isDirectory(source, fileManager: fileManager) {
                walk.walk(folder: source, components: top)
            } else {
                walk.add(
                    file: source,
                    name: name,
                    components: top,
                    size: size(of: source),
                    allowsLyrics: false,
                    insideLibrary: isInside(canonicalPath(source), walk.libraryRoot)
                )
            }
        }
        return Plan(
            items: walk.items,
            alreadyInLibrary: walk.alreadyInLibrary,
            unplayable: walk.unplayable,
            archives: walk.archives
        )
    }

    /// Where each planned file goes under `importRoot`, in plan order.
    ///
    /// The same relative path at the same size is the same file and is left
    /// alone, which is also what makes an interrupted import resumable: running
    /// it again copies only what is missing. A different file under a taken
    /// name gets the first free `name_n.ext` beside it, and a `name_n` that
    /// already holds this very file counts as present, so importing one folder
    /// twice never breeds a second copy. Destinations claimed earlier in the
    /// same import are taken too, so two picked files that share a name cannot
    /// land on each other.
    ///
    /// With an `inspector`, an audio file that meets a file already on disk at
    /// its own path is judged by what the audio is rather than how big it is.
    /// The same audio fingerprint at another size, or a different fingerprint
    /// with the same song key, is a newer version of that song and becomes
    /// `.replace(at:)`. Audio that is different and of another song takes the
    /// `name_n` candidates as before. A claimed destination is never replaced.
    public static func placements(
        for plan: Plan,
        in importRoot: URL,
        fileManager: FileManager = .default,
        inspector: ImportInspector? = nil
    ) -> [Placed] {
        var claimed: [String: Int64?] = [:]
        return plan.items.map { item in
            let settled = place(
                item,
                in: importRoot,
                claimed: claimed,
                fileManager: fileManager,
                inspector: inspector
            )
            switch settled.placement {
            case .copy(let destination), .replace(at: let destination):
                claimed.updateValue(item.size, forKey: destination)
                return Placed(item: item, placement: settled.placement)
            case .alreadyPresent:
                return Placed(item: item, placement: .alreadyPresent, presentAt: settled.candidate)
            }
        }
    }

    /// `.Song.flac.icloud` is iCloud Drive's stand-in for a `Song.flac` whose
    /// bytes were never downloaded; a coordinated read of the real name fetches it.
    public static func materializedName(ofPlaceholder name: String) -> String? {
        let suffix = ".icloud"
        guard name.hasPrefix("."), name.hasSuffix(suffix), name.count > suffix.count + 1 else { return nil }
        return String(name.dropFirst().dropLast(suffix.count))
    }

    private enum Slot {
        case free
        case claimed(size: Int64?)
        case onDisk(URL)
    }

    private struct Incoming {
        let source: URL
        let inspector: ImportInspector?
        private var resolved: String??

        init(source: URL, inspector: ImportInspector?) {
            self.source = source
            self.inspector = inspector
        }

        mutating func fingerprint() -> String? {
            if let resolved {
                return resolved
            }
            let fingerprint = inspector?.audioFingerprint(of: source)
            resolved = .some(fingerprint)
            return fingerprint
        }
    }

    private static func place(
        _ item: Item,
        in importRoot: URL,
        claimed: [String: Int64?],
        fileManager: FileManager,
        inspector: ImportInspector?
    ) -> (placement: Placement, candidate: String) {
        let parent = (item.destination as NSString).deletingLastPathComponent
        let name = (item.destination as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let pathExtension = (name as NSString).pathExtension
        var incoming = Incoming(source: item.source, inspector: item.kind == .audio ? inspector : nil)
        var candidate = item.destination
        var counter = 0
        while true {
            let taken = slot(candidate, in: importRoot, claimed: claimed, fileManager: fileManager)
            if case .free = taken {
                return (.copy(to: candidate), candidate)
            }
            if let placement = occupiedPlacement(
                taken,
                for: item,
                at: candidate,
                counter: counter,
                incoming: &incoming
            ) {
                return (placement, candidate)
            }
            counter += 1
            let renamed = pathExtension.isEmpty ? "\(stem)_\(counter)" : "\(stem)_\(counter).\(pathExtension)"
            candidate = parent.isEmpty ? renamed : "\(parent)/\(renamed)"
        }
    }

    /// The verdict for a candidate that is not free: a placement when it settles
    /// the item, nil when the item must go on to the next `name_n` candidate.
    private static func occupiedPlacement(
        _ slot: Slot,
        for item: Item,
        at candidate: String,
        counter: Int,
        incoming: inout Incoming
    ) -> Placement? {
        guard item.kind != .cover else { return .alreadyPresent }
        switch slot {
        case .free:
            return nil
        case .claimed(let occupant):
            return sizesMatch(item.size, occupant) ? .alreadyPresent : nil
        case .onDisk(let target):
            let occupantSize = size(of: target)
            guard let fingerprint = incoming.fingerprint(),
                  let inspector = incoming.inspector,
                  let occupantFingerprint = inspector.audioFingerprint(of: target) else {
                return sizesMatch(item.size, occupantSize) ? .alreadyPresent : nil
            }
            if fingerprint == occupantFingerprint {
                guard sizesMatch(item.size, occupantSize) else {
                    return counter == 0 ? .replace(at: candidate) : nil
                }
                return .alreadyPresent
            }
            guard counter == 0,
                  let sourceKey = inspector.songKey(of: item.source),
                  sourceKey == inspector.songKey(of: target) else {
                return nil
            }
            return .replace(at: candidate)
        }
    }

    private static func sizesMatch(_ incoming: Int64?, _ occupant: Int64?) -> Bool {
        guard let incoming, let occupant else { return true }
        return incoming == occupant
    }

    private static func slot(
        _ destination: String,
        in importRoot: URL,
        claimed: [String: Int64?],
        fileManager: FileManager
    ) -> Slot {
        if let size = claimed[destination] { return .claimed(size: size) }
        let target = importRoot.appendingPathComponent(destination)
        guard fileManager.fileExists(atPath: target.path) else { return .free }
        return .onDisk(target)
    }

    private struct Walk {
        let libraryRoot: String
        let audioExtensions: Set<String>
        let fileManager: FileManager
        var items: [Item] = []
        var alreadyInLibrary = 0
        var unplayable: [String: Int] = [:]
        var archives = 0
        var visited: Set<String> = []

        init(libraryRoot: String, audioExtensions: Set<String>, fileManager: FileManager) {
            self.libraryRoot = libraryRoot
            self.audioExtensions = audioExtensions
            self.fileManager = fileManager
        }

        mutating func add(
            file: URL,
            name: String,
            components: [String],
            size: Int64?,
            allowsLyrics: Bool,
            insideLibrary: Bool
        ) {
            let pathExtension = (name as NSString).pathExtension.lowercased()
            let kind: Kind
            if audioExtensions.contains(pathExtension) {
                kind = .audio
            } else if allowsLyrics, ImportPlan.lyricsExtensions.contains(pathExtension) {
                kind = .lyrics
            } else {
                if !insideLibrary { notePassedOver(pathExtension) }
                return
            }
            guard !insideLibrary else {
                if kind == .audio { alreadyInLibrary += 1 }
                return
            }
            items.append(Item(source: file, destination: components.joined(separator: "/"), kind: kind, size: size))
        }

        /// Counts a file the import leaves behind when the person would expect
        /// music from it; anything else (scans, logs, cue sheets) is not worth naming.
        mutating func notePassedOver(_ pathExtension: String) {
            if ImportPlan.recognizedAudioExtensions.contains(pathExtension) {
                unplayable[pathExtension, default: 0] += 1
            } else if ImportPlan.archiveExtensions.contains(pathExtension) {
                archives += 1
            }
        }

        /// Files the cover among `pictures`, the images of the folder that lands at `components`, ahead of everything planned
        /// from `start` on, so an import that is stopped has the picture of every album it began. It goes only where a song
        /// planned from that folder down may use it.
        mutating func addCover(among pictures: [String: Item], of components: [String], from start: Int) {
            guard let name = ArtworkLocalRules.cover(among: Array(pictures.keys)), let cover = pictures[name] else { return }
            let folder = components.joined(separator: "/")
            let isUsed = items[start...].contains {
                $0.kind == .audio && FolderCovers.places(forSongAt: $0.destination).contains(folder)
            }
            guard isUsed else { return }
            items.insert(cover, at: start)
        }

        /// Whether a folder sits inside the library is decided once per folder
        /// rather than per file, because resolving a path costs a round trip
        /// per component on a network share.
        mutating func walk(folder: URL, components: [String]) {
            let canonical = ImportPlan.canonicalPath(folder)
            guard visited.insert(canonical).inserted else { return }
            let insideLibrary = ImportPlan.isInside(canonical, libraryRoot)
            let start = items.count
            var pictures: [String: Item] = [:]
            func notePicture(_ file: URL, name: String, size: Int64?) {
                guard !insideLibrary, ArtworkLocalRules.isCandidate(fileName: name),
                      size ?? 0 <= Int64(ArtworkLocalRules.maximumFileBytes) else { return }
                let destination = (components + [name]).joined(separator: "/")
                pictures[name] = Item(source: file, destination: destination, kind: .cover, size: size)
            }
            let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            guard let children = try? fileManager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: []
            ) else { return }
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = child.lastPathComponent
                if let realName = ImportPlan.materializedName(ofPlaceholder: name) {
                    notePicture(folder.appendingPathComponent(realName), name: realName, size: nil)
                    add(
                        file: folder.appendingPathComponent(realName),
                        name: realName,
                        components: components + [realName],
                        size: nil,
                        allowsLyrics: true,
                        insideLibrary: insideLibrary
                    )
                    continue
                }
                guard !name.hasPrefix(".") else { continue }
                if ImportPlan.isDirectory(child, fileManager: fileManager) {
                    if !SystemFolders.contains(name) { walk(folder: child, components: components + [name]) }
                } else {
                    let size = ImportPlan.size(of: child)
                    notePicture(child, name: name, size: size)
                    add(
                        file: child,
                        name: name,
                        components: components + [name],
                        size: size,
                        allowsLyrics: true,
                        insideLibrary: insideLibrary
                    )
                }
            }
            addCover(among: pictures, of: components, from: start)
        }
    }

    /// Reads the values `contentsOfDirectory` already fetched, and only asks
    /// the file system again for a symlink, whose target decides.
    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           values.isSymbolicLink != true,
           let isDirectory = values.isDirectory {
            return isDirectory
        }
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func size(of url: URL) -> Int64? {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
           values.isSymbolicLink != true,
           let size = values.fileSize {
            return Int64(size)
        }
        guard let size = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return nil
        }
        return Int64(size)
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

/// Answers the two audio questions a replacement needs, so the plan itself
/// carries no file-format knowledge. The platform reads a fingerprint and a
/// song key from a file; `ImportPlan` decides what the pair means.
public protocol ImportInspector: Sendable {
    /// The audio's identity from `AudioPayload` and `TrackRevision.fingerprint`, nil when unreadable.
    func audioFingerprint(of url: URL) -> String?
    /// The song's identity across tag edits, nil when the file does not say.
    func songKey(of url: URL) -> String?
}
