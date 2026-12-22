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

    private static let oggExtensions: Set<String> = ["ogg", "oga", "opus"]

    public static func file(at url: URL) -> AVURLAsset {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        let precise = wantsPreciseTiming(pathExtension: url.pathExtension, bytes: bytes)
        return AVURLAsset(url: url, options: precise ? [AVURLAssetPreferPreciseDurationAndTimingKey: true] : nil)
    }

    /// Ogg is precise at any size, because its length is a guess too without it.
    public static func wantsPreciseTiming(pathExtension: String, bytes: Int?) -> Bool {
        oggExtensions.contains(pathExtension.lowercased()) || (bytes ?? 0) <= preciseByteLimit
    }
}
#endif
