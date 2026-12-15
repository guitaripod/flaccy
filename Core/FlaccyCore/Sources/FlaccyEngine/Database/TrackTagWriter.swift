import FlaccyCore
import Foundation

/// A local FLAC file whose tags could not be rewritten during a Get Info save or revert. Remote rows and files that
/// are not FLAC are skipped, so they never appear here.
public struct TrackTagWriteFailure: Sendable, Equatable {
    public let path: String
    public let error: FlacTagError

    public init(path: String, error: FlacTagError) {
        self.path = path
        self.error = error
    }
}

/// Writes Get Info changes back into the library's FLAC files, mirroring `tag_write` in `linux/library/src/tag_write.rs`.
public enum TrackTagWriter {

    /// The Vorbis comments that bring `after`'s edited details into `before`'s file, plus an album's year and genre
    /// changes for every song. `.some(nil)` clears the comment, nil leaves it.
    public static func changes(
        from before: TrackInfoValues, to after: TrackInfoValues, year: String?? = nil, genre: String?? = nil
    ) -> [FlacTagKey: String?] {
        var changes = fieldChanges(TrackInfoEdit.between(before, after).fields, values: after)
        if let year { changes.updateValue(tagText(year), forKey: .date) }
        if let genre { changes.updateValue(tagText(genre), forKey: .genre) }
        return changes
    }

    /// The Vorbis comments that put a reverted song's original values back for the fields Revert changed.
    public static func revertChanges(fields: TrackInfoField, source: TrackInfoValues) -> [FlacTagKey: String?] {
        fieldChanges(fields, values: source)
    }

    /// Writes a Get Info save's changes into every local FLAC file in `snapshots`, skipping remote songs and files that
    /// are not FLAC. Returns the files whose tags could not be rewritten.
    public static func applySave(
        snapshots: [TrackInfoSnapshot], edit: TrackInfoEdit, year: String??, genre: String??, libraryRoot: URL
    ) -> [TrackTagWriteFailure] {
        guard !edit.isEmpty || year != nil || genre != nil else { return [] }
        var failures: [TrackTagWriteFailure] = []
        for snapshot in snapshots {
            guard !RemoteTrackPath.isRemote(snapshot.fileURL) else { continue }
            let after = edit.applied(to: snapshot.values)
            let changes = changes(from: snapshot.values, to: after, year: year, genre: genre)
            write(changes, to: snapshot.fileURL, libraryRoot: libraryRoot, failures: &failures)
        }
        return failures
    }

    /// Writes the original values of reverted songs back into their local FLAC files. Remote songs and files that are
    /// not FLAC are skipped.
    public static func applyRevert(_ restored: [TrackInfoRestored], libraryRoot: URL) -> [TrackTagWriteFailure] {
        var failures: [TrackTagWriteFailure] = []
        for entry in restored {
            guard !RemoteTrackPath.isRemote(entry.fileURL) else { continue }
            let changes = revertChanges(fields: entry.fields, source: entry.source)
            write(changes, to: entry.fileURL, libraryRoot: libraryRoot, failures: &failures)
        }
        return failures
    }

    private static func fieldChanges(_ fields: TrackInfoField, values: TrackInfoValues) -> [FlacTagKey: String?] {
        var changes: [FlacTagKey: String?] = [:]
        if fields.contains(.title) { changes.updateValue(tagText(values.title), forKey: .title) }
        if fields.contains(.artist) { changes.updateValue(tagText(values.artist), forKey: .artist) }
        if fields.contains(.albumTitle) { changes.updateValue(tagText(values.albumTitle), forKey: .album) }
        if fields.contains(.albumArtist) { changes.updateValue(tagText(values.albumArtist), forKey: .albumArtist) }
        if fields.contains(.trackNumber) { changes.updateValue(numberText(values.trackNumber), forKey: .trackNumber) }
        if fields.contains(.discNumber) {
            changes.updateValue(values.discNumber.flatMap { numberText($0) }, forKey: .discNumber)
        }
        return changes
    }

    private static func tagText(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func numberText(_ value: Int?) -> String? {
        guard let value, value > 0 else { return nil }
        return String(value)
    }

    private static func write(
        _ changes: [FlacTagKey: String?], to path: String, libraryRoot: URL, failures: inout [TrackTagWriteFailure]
    ) {
        guard !changes.isEmpty else { return }
        let url = libraryRoot.appendingPathComponent(path)
        do {
            try FlacTag.write(changes, to: url)
        } catch let error as FlacTagError {
            guard error != .notFlac else { return }
            failures.append(TrackTagWriteFailure(path: path, error: error))
        } catch {
            failures.append(TrackTagWriteFailure(path: path, error: .unwritable))
        }
    }
}
