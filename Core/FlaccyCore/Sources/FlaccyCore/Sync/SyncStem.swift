import Foundation

/// The identity of a track across the phone and the watch.
///
/// A track is the same song whatever it is encoded as, so the extension is not
/// part of its identity: a FLAC on the phone and the AAC made from it on the
/// watch share one stem, and the watch holds at most one file per stem.
public enum SyncStem {

    public static let encodedExtension = "m4a"

    /// Ogg files, which a phone plays where `SongAsset.playsOgg` says so and the watch app does not list: they are encoded for
    /// the watch at every quality.
    public static let convertedExtensions: Set<String> = ["ogg", "oga", "opus"]

    /// The canonical relative path without a recognised audio extension.
    public static func of(_ path: String) -> String {
        let canonical = canonicalSyncPath(path)
        let url = URL(fileURLWithPath: canonical)
        let pathExtension = url.pathExtension.lowercased()
        guard LibraryScanner.supportedExtensions.contains(pathExtension) || convertedExtensions.contains(pathExtension)
        else { return canonical }
        return String(canonical.dropLast(url.pathExtension.count + 1))
    }

    /// Where a track lands on the watch: its own path when sent as is, the
    /// stem plus the encoded extension when it was transcoded.
    public static func destinationPath(forSource path: String, encoded: Bool) -> String {
        let canonical = canonicalSyncPath(path)
        return encoded ? "\(of(canonical)).\(encodedExtension)" : canonical
    }

    public static func kind(ofExtension fileExtension: String) -> AudioSourceKind {
        switch fileExtension.lowercased() {
        case "flac", "alac", "wav", "aiff", "aif", "caf": .lossless
        case "mp3", "aac": .lossy
        case let other where convertedExtensions.contains(other): .converted
        default: .unknown
        }
    }
}
