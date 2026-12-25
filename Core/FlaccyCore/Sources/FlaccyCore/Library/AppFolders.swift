import Foundation

/// Where Flaccy keeps what must last: the library's database and everything beside it, and the songs themselves.
///
/// tvOS gives an app no lasting storage, only a caches folder it may empty while the app is closed, so on an Apple TV both
/// lie there, and every launch makes the folders anew when they are gone. What an Apple TV holds is a copy of a server's
/// library, and a launch that finds it gone fetches it again.
public enum AppFolders {

    public static let support: URL = folder(.applicationSupportDirectory, onTV: "Support")
    public static let documents: URL = folder(.documentDirectory, onTV: "Music").standardizedFileURL

    private static func folder(_ directory: FileManager.SearchPathDirectory, onTV name: String) -> URL {
        #if os(tvOS)
        let home = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
        #else
        return FileManager.default.urls(for: directory, in: .userDomainMask)[0]
        #endif
    }
}
