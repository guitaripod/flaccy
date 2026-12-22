#if canImport(AVFoundation)
import AVFoundation

/// Opens a song's file for playing so that a seek lands where it was asked to.
///
/// By default AVFoundation guesses a seek's place in a FLAC or MP3 from the bit rate. In a song whose loudness varies
/// the guess is many seconds off while the clock reads the time asked for, so a seek to the end left up to half a
/// minute of music still to play. Precise timing reads the frames up to the place instead, about 60 MB a second and
/// only once per item.
public enum SongAsset {

    /// Past this size the first precise seek would keep the listener waiting for seconds, so an hour-long mix in one
    /// file keeps the quick guess.
    public static let preciseByteLimit = 200 * 1_024 * 1_024

    /// Every format this device plays from a file, by lowercased extension.
    public static let fileExtensions: Set<String> =
        LibraryScanner.supportedExtensions.union(playsOgg ? SyncStem.convertedExtensions : [])

    /// Vorbis and Opus in an Ogg file, as iOS 27 and macOS 27 decode them. The system is asked, because an earlier one may open
    /// such a song without decoding it: on iOS 18.7 Vorbis runs from start to end in silence and Opus comes without its tags.
    public static let playsOgg = ["vorbis", "opus"].allSatisfy {
        AVURLAsset.isPlayableExtendedMIMEType("audio/ogg; codecs=\"\($0)\"")
    }

    /// The formats of `fileExtensions` as a person knows them, in the order they are listed everywhere.
    public static var formatNames: [String] {
        ["FLAC", "ALAC", "MP3", "AAC"] + (playsOgg ? ["Ogg", "Opus"] : []) + ["WAV", "AIFF"]
    }

    public static func file(at url: URL) -> AVURLAsset {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        let precise = wantsPreciseTiming(pathExtension: url.pathExtension, bytes: bytes)
        return AVURLAsset(url: url, options: precise ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
    }

    /// Opens a song's file to read its tags or decode it from start to end, where nothing seeks and precise timing would
    /// only cost a read of the whole file. Ogg has it all the same, for its length.
    public static func reading(_ url: URL) -> AVURLAsset {
        let precise = isOgg(pathExtension: url.pathExtension)
        return AVURLAsset(url: url, options: precise ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
    }

    /// Ogg is precise at any size, because its length is a guess too without it.
    public static func wantsPreciseTiming(pathExtension: String, bytes: Int?) -> Bool {
        isOgg(pathExtension: pathExtension) || (bytes ?? 0) <= preciseByteLimit
    }

    private static func isOgg(pathExtension: String) -> Bool {
        SyncStem.convertedExtensions.contains(pathExtension.lowercased())
    }
}
#endif
