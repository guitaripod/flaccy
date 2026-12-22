import Foundation

/// Which picture lying beside the songs is their album's cover, for an album whose files carry none of their own.
///
/// Rippers and stores write the cover as `cover.jpg` or `folder.jpg` next to the music, and many write it nowhere else. A
/// picture is used only when it says it is a cover (`ArtworkLocalRules.cover(among:)`), and only by the release most of the
/// songs in and under its folder belong to, so one lying in a folder of loose songs lands on none of them. A song looks in
/// its own folder; the folder of one disc of a set looks in the folder around it as well, where a set keeps its one cover.
/// An artist's folder and the top of the library are not asked, because a picture there belongs to no particular release. A
/// folder with discs right in it is a set's own, whatever its name.
///
/// Mirrored in Rust as `linux/shared/src/folder_covers.rs`; both halves are pinned by tests asserting the same answers.
public struct FolderCovers: Sendable {

    private struct Owner {
        let release: String
        let isAlone: Bool
    }

    private let pictures: [String: String]
    private let owners: [String: Owner]

    /// `names` are the pictures found in each folder, by the folder's path under the library root. `songs` are all songs of
    /// that library: the path each lies at and the release it is filed under, however the caller spells one.
    public init(names: [String: [String]], songs: [(path: String, release: String)]) {
        let pictures = names.compactMapValues(ArtworkLocalRules.cover(among:))
        var tallies: [String: [String: Int]] = [:]
        for song in songs {
            var folder = Self.folder(of: song.path)
            while !folder.isEmpty {
                if pictures[folder] != nil { tallies[folder, default: [:]][song.release, default: 0] += 1 }
                folder = Self.folder(of: folder)
            }
        }
        self.pictures = pictures
        owners = tallies.compactMapValues(Self.owner(of:))
    }

    /// The path under the library root of the picture that is the cover of the song at `path`, filed under `release`.
    public func picture(forSongAt path: String, of release: String) -> String? {
        let own = Self.folder(of: path)
        return Self.isDisc(folder: own)
            ? discPicture(own: own, around: Self.folder(of: own), release: release)
            : picture(in: own, of: release)
    }

    /// The folders whose pictures a song at `path` may use, which a caller checks before it gathers every song.
    public static func places(forSongAt path: String) -> [String] {
        let own = folder(of: path)
        guard !own.isEmpty else { return [] }
        let around = folder(of: own)
        return isDisc(folder: own) && !around.isEmpty ? [own, around] : [own]
    }

    /// The set's one cover before the disc's own, unless the folder around holds other releases too: a box of several albums
    /// has a picture of the box there, and each album its own beside its songs.
    private func discPicture(own: String, around: String, release: String) -> String? {
        let shared = picture(in: around, of: release)
        if owners[around]?.isAlone == true, shared != nil { return shared }
        return picture(in: own, of: release) ?? shared
    }

    private func picture(in folder: String, of release: String) -> String? {
        guard let name = pictures[folder], owners[folder]?.release == release else { return nil }
        return "\(folder)/\(name)"
    }

    private static func owner(of tally: [String: Int]) -> Owner? {
        let songs = tally.values.reduce(0, +)
        guard let most = tally.first(where: { $0.value * 2 > songs }) else { return nil }
        return Owner(release: most.key, isAlone: tally.count == 1)
    }

    /// The path of the folder around `path`, empty at the top of the library.
    private static func folder(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }

    /// Whether a folder's name says it holds one disc of a set: `CD1`, `Disc 2`, `disk_03`, `LP 1 (Side A)`.
    private static func isDisc(folder: String) -> Bool {
        let name = folder.split(separator: "/").last.map { $0.lowercased() } ?? ""
        return ["disc", "disk", "cd", "lp"].contains { word in
            guard name.hasPrefix(word) else { return false }
            let rest = name.dropFirst(word.count).drop { " -_.#".contains($0) }
            return rest.first.map { ("0"..."9").contains($0) } ?? false
        }
    }
}
