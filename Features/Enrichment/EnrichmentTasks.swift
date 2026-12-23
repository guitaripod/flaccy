import Foundation
import MidgarCore

/// One unit of enrichment work, named the way `enrichmentState` keys it.
///
/// An AI batch carries its tracks because the batch *is* the tracks: re-reading
/// the whole table once per folder would make a first launch quadratic in the
/// size of the library.
nonisolated enum EnrichmentEntity: Sendable {
    case album(title: String, artist: String)
    case artist(name: String)
    case aiBatch(directory: String, tracks: [TrackRecord])

    var scope: EnrichmentScope {
        switch self {
        case .album: .album
        case .artist: .artist
        case .aiBatch: .aiBatch
        }
    }

    var key: String {
        switch self {
        case .album(let title, let artist): EnrichmentKey.album(title: title, artist: artist)
        case .artist(let name): EnrichmentKey.artist(name)
        case .aiBatch(let directory, _): EnrichmentKey.aiBatch(directory: directory)
        }
    }

    /// What the job reports as `currentTitle` while this entity is in flight.
    var displayTitle: String? {
        switch self {
        case .album(let title, _): title.isEmpty ? nil : title
        case .artist(let name): name.isEmpty ? nil : name
        case .aiBatch(let directory, _): directory.split(separator: "/").last.map(String.init)
        }
    }
}

nonisolated struct EnrichmentTaskOutcome: Sendable {
    let scope: EnrichmentScope
    let key: String
    let title: String?

    /// What this attempt resolved, as handed to `EnrichmentPolicy.apply`.
    let resolved: EnrichmentFields

    /// The part of `resolved` the entity did not already have — the only thing
    /// that means the library on screen is now out of date.
    let gained: EnrichmentFields

    let failure: EnrichmentFailure?
    let status: EnrichmentStatus

    /// Set when the AI proxy stopped the attempt for a reason the job should act
    /// on — sleep until the allowance resets, give the service a breather —
    /// rather than count against the connection.
    let interruption: AIInterruption?

    /// False when the entity was already settled and no source was consulted,
    /// so a run that touches nothing cannot inflate the completion count.
    let attempted: Bool

    var changedLibrary: Bool { !gained.isEmpty }

    /// Whether the entity is done with this run: either the sources answered,
    /// or they answered that they have nothing. A transport or rate-limit
    /// outcome is the job getting nowhere and must not read as progress.
    var settled: Bool { failure == nil || failure == .notFound }
}

/// Runs one entity end to end and routes it to the right task.
nonisolated enum EnrichmentTasks {

    static func run(_ entity: EnrichmentEntity, force: Bool = false) async -> EnrichmentTaskOutcome {
        switch entity {
        case .album: await AlbumEnrichmentTask.run(entity, force: force)
        case .artist: await ArtistEnrichmentTask.run(entity, force: force)
        case .aiBatch: await AIIdentificationTask.run(entity, force: force)
        }
    }

    /// Loads the entity's durable state and folds in what the library already
    /// holds, because an `albumInfo` row written by an import can be ahead of
    /// the record. Satisfaction is always re-derived from fields.
    static func loadRecord(scope: EnrichmentScope, key: String, present: EnrichmentFields) -> EnrichmentRecord {
        var record = (try? DatabaseManager.shared.fetchEnrichmentRecord(scope: scope, key: key))
            ?? EnrichmentRecord(scope: scope, key: key)
        record.fields = record.fields.union(present).settled
        return record
    }

    /// Marks an entity that needed no work as settled at the current producer
    /// version. Without this an album whose cover arrived by some other route
    /// would have no row at all, and `dueAlbumKeys` reports a missing row as due
    /// forever.
    static func settle(_ record: inout EnrichmentRecord, scope: EnrichmentScope) {
        record.version = scope.currentVersion
        if record.fields.isSuperset(of: EnrichmentFields.required(for: scope)) {
            record.status = .satisfied
        }
        record.nextEligibleAt = nil
        record.lastFailure = nil
        try? DatabaseManager.shared.upsertEnrichmentRecord(record)
    }

    static func outcome(
        _ entity: EnrichmentEntity,
        record: EnrichmentRecord,
        resolved: EnrichmentFields = [],
        gained: EnrichmentFields = [],
        failure: EnrichmentFailure? = nil,
        attempted: Bool,
        interruption: AIInterruption? = nil
    ) -> EnrichmentTaskOutcome {
        EnrichmentTaskOutcome(
            scope: entity.scope,
            key: entity.key,
            title: entity.displayTitle,
            resolved: resolved,
            gained: gained,
            failure: failure,
            status: record.status,
            interruption: interruption,
            attempted: attempted
        )
    }
}

nonisolated enum AlbumEnrichmentTask {

    /// Asks about what the library does not know. No answer takes the place of
    /// a year or a genre the person set or the songs' own tags name.
    static func run(_ entity: EnrichmentEntity, force: Bool) async -> EnrichmentTaskOutcome {
        guard case .album(let title, let artist) = entity else {
            return EnrichmentTasks.outcome(entity, record: EnrichmentRecord(scope: .album, key: entity.key), attempted: false)
        }

        let db = DatabaseManager.shared
        let now = Date()
        let known = present(title: title, artist: artist)
        var record = EnrichmentTasks.loadRecord(scope: .album, key: entity.key, present: known)
        let previous = record.fields

        if previous.isSuperset(of: EnrichmentFields.required(for: .album)) {
            EnrichmentTasks.settle(&record, scope: .album)
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }
        guard force || EnrichmentPolicy.isDue(record, scope: .album, now: now) else {
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }

        let (fields, failure, values) = await MetadataEnrichmentService.shared.enrichAlbum(
            title: title, artist: artist, resolved: previous
        )
        EnrichmentPolicy.apply(to: &record, scope: .album, resolved: fields, failure: failure, now: now)

        do {
            try db.applyAlbumEnrichment(
                title: title,
                artist: artist,
                coverArtURL: values.coverArtURL,
                coverArtData: values.coverArtData,
                musicBrainzID: values.musicBrainzID,
                year: known.contains(.year) ? nil : values.year,
                genre: known.contains(.genre) ? nil : values.genre,
                record: record
            )
        } catch {
            MidgarLog.error(
                "Album enrichment write failed for \(title): \(error.localizedDescription)", category: .database
            )
        }

        return EnrichmentTasks.outcome(
            entity, record: record,
            resolved: fields, gained: fields.subtracting(previous),
            failure: failure, attempted: true
        )
    }

    private static func present(title: String, artist: String) -> EnrichmentFields {
        guard let status = try? DatabaseManager.shared.fetchAlbumInfoStatus(title: title, artist: artist) else {
            return []
        }
        var fields: EnrichmentFields = []
        if status.hasCover { fields.insert(.cover) }
        if status.isYearKnown { fields.insert(.year) }
        if status.isGenreKnown { fields.insert(.genre) }
        if status.mbid != nil { fields.insert(.mbid) }
        return fields
    }
}

nonisolated enum ArtistEnrichmentTask {

    static func run(_ entity: EnrichmentEntity, force: Bool) async -> EnrichmentTaskOutcome {
        guard case .artist(let name) = entity else {
            return EnrichmentTasks.outcome(entity, record: EnrichmentRecord(scope: .artist, key: entity.key), attempted: false)
        }

        let db = DatabaseManager.shared
        let now = Date()
        var record = EnrichmentTasks.loadRecord(scope: .artist, key: entity.key, present: present(name: name))
        let previous = record.fields

        if previous.isSuperset(of: EnrichmentFields.required(for: .artist)) {
            EnrichmentTasks.settle(&record, scope: .artist)
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }
        guard force || EnrichmentPolicy.isDue(record, scope: .artist, now: now) else {
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }

        let (fields, failure, values) = await MetadataEnrichmentService.shared.enrichArtist(
            name: name, resolved: previous
        )
        EnrichmentPolicy.apply(to: &record, scope: .artist, resolved: fields, failure: failure, now: now)

        do {
            let isAnotherPhoto = try db.applyArtistEnrichment(
                name: name,
                bio: values.bio,
                imageURL: values.imageURL,
                hasNoImage: failure == .notFound,
                musicBrainzID: values.musicBrainzID,
                record: record
            )
            if isAnotherPhoto { ArtistImageService.forgetPhoto(of: name) }
        } catch {
            MidgarLog.error(
                "Artist enrichment write failed for \(name): \(error.localizedDescription)", category: .database
            )
        }

        return EnrichmentTasks.outcome(
            entity, record: record,
            resolved: fields, gained: fields.subtracting(previous),
            failure: failure, attempted: true
        )
    }

    /// A photo that may be somebody else's counts as missing until the sources
    /// have answered about it.
    private static func present(name: String) -> EnrichmentFields {
        guard let artist = try? DatabaseManager.shared.fetchArtist(name: name) else { return [] }
        var fields: EnrichmentFields = []
        if artist.bio != nil { fields.insert(.artistBio) }
        if let photo = artist.imageURL, EnrichmentPolicy.isPortraitCertain(photo) { fields.insert(.artistImage) }
        return fields
    }
}

/// The AI identification pass, one directory batch per entity.
///
/// Lifted from `Library.analyzeLibrary`, which walked the whole library on every
/// launch with only an in-memory retry interval to stop it. The batch is now a
/// durable entity: a folder the AI has been through is never sent again, and a
/// folder it could not read backs off on the shared ladder. A folder the pass was
/// interrupted in keeps whatever was identified and stays queued for the rest.
///
/// A folder whose files all carry their own title, artist, album and track
/// number is settled from those tags and never sent: the model is for scrambled
/// file names, and on a library tagged with care it would spend the day's
/// allowance to rewrite what was already right. That check comes before the
/// entitlement, so a library that needs no cleanup is never told cleanup needs
/// a purchase.
nonisolated enum AIIdentificationTask {

    /// A batch that matched anything has retitled albums, and a retitle is a new
    /// album key — so the orphan sweep runs once here, before the record is
    /// settled, or the pre-retitle key keeps its verdict and keeps inflating
    /// what the report says the job gave up on.
    static func run(_ entity: EnrichmentEntity, force: Bool) async -> EnrichmentTaskOutcome {
        guard case .aiBatch(let directory, let tracks) = entity else {
            return EnrichmentTasks.outcome(entity, record: EnrichmentRecord(scope: .aiBatch, key: entity.key), attempted: false)
        }

        let db = DatabaseManager.shared
        let now = Date()
        var record = EnrichmentTasks.loadRecord(scope: .aiBatch, key: entity.key, present: [])

        guard !tracks.isEmpty else {
            record.fields.insert(.identified)
            EnrichmentTasks.settle(&record, scope: .aiBatch)
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }
        guard force || EnrichmentPolicy.isDue(record, scope: .aiBatch, now: now) else {
            return EnrichmentTasks.outcome(entity, record: record, attempted: false)
        }

        if !force, await isFiledFromItsTags(tracks) {
            record.fields.insert(.identified)
            EnrichmentTasks.settle(&record, scope: .aiBatch)
            MidgarLog.info("AI batch \(directory): \(tracks.count) tracks already tagged, not sent", category: .content)
            return EnrichmentTasks.outcome(entity, record: record, resolved: [.identified], attempted: true)
        }

        guard await hasActiveEntitlement() else {
            EnrichmentPolicy.apply(to: &record, scope: .aiBatch, resolved: [], failure: .unauthorized, now: now)
            try? db.upsertEnrichmentRecord(record)
            return EnrichmentTasks.outcome(entity, record: record, failure: .unauthorized, attempted: true)
        }

        let contexts = tracks.map { track in
            TrackContext(
                relativePath: track.fileURL,
                currentTitle: track.title,
                currentArtist: track.artist,
                currentAlbum: track.albumTitle,
                trackNumber: track.trackNumber
            )
        }

        MidgarLog.info("AI batch: \(directory) (\(tracks.count) tracks)", category: .content)

        let analysis = await GroqService.shared.analyzeLibrary(tracks: contexts)
        let matched = if let identified = analysis.music { await apply(identified, to: tracks, in: db) } else { 0 }
        if matched > 0 { try? db.sweepOrphanedAlbumEnrichment() }

        if analysis.interruption == .unavailableInRegion {
            return EnrichmentTasks.outcome(entity, record: record, attempted: false, interruption: .unavailableInRegion)
        }

        if let interruption = analysis.interruption {
            EnrichmentPolicy.apply(to: &record, scope: .aiBatch, resolved: [], failure: .transport, now: now)
            try? db.upsertEnrichmentRecord(record)
            MidgarLog.info(
                "AI batch \(directory): interrupted after \(matched)/\(tracks.count) tracks (\(interruption))",
                category: .content
            )
            return EnrichmentTasks.outcome(
                entity, record: record, gained: matched > 0 ? [.identified] : [],
                failure: .transport, attempted: true, interruption: interruption
            )
        }

        guard analysis.music != nil else {
            EnrichmentPolicy.apply(to: &record, scope: .aiBatch, resolved: [], failure: .transport, now: now)
            try? db.upsertEnrichmentRecord(record)
            return EnrichmentTasks.outcome(entity, record: record, failure: .transport, attempted: true)
        }

        let resolved: EnrichmentFields = matched > 0 ? [.identified] : []
        let failure: EnrichmentFailure? = matched > 0 ? nil : .notFound

        EnrichmentPolicy.apply(to: &record, scope: .aiBatch, resolved: resolved, failure: failure, now: now)
        try? db.upsertEnrichmentRecord(record)

        MidgarLog.info(
            "AI batch \(directory): \(matched)/\(tracks.count) tracks identified", category: .content
        )
        return EnrichmentTasks.outcome(
            entity, record: record, resolved: resolved, gained: resolved, failure: failure, attempted: true
        )
    }

    /// Writes what the AI recognised and returns how many track rows it matched.
    /// A batch that matches nothing is the model answering that it cannot read
    /// these filenames, which is a `.notFound` and costs the folder an attempt.
    /// Its year and genre are kept for an album nobody knows them of: a guess is
    /// worth less than what the person, the songs' tags or a source said.
    private static func apply(
        _ identified: IdentifiedMusic, to tracks: [TrackRecord], in db: DatabaseManager
    ) async -> Int {
        var matched = 0

        for album in identified.albums {
            for identifiedTrack in album.tracks {
                guard let dbTrack = tracks.first(where: { track in
                    let filename = URL(fileURLWithPath: track.fileURL).lastPathComponent
                    return filename.lowercased() == identifiedTrack.filename.lowercased()
                        || track.fileURL.lowercased().hasSuffix(identifiedTrack.filename.lowercased())
                }) else { continue }

                do {
                    let written = try db.applyIdentification(
                        fileURL: dbTrack.fileURL, title: identifiedTrack.title, artist: album.artist,
                        albumTitle: album.album, trackNumber: identifiedTrack.trackNumber
                    )
                    if written { matched += 1 }
                } catch {
                    MidgarLog.error("Track update failed: \(error.localizedDescription)", category: .database)
                }
            }

            do {
                let known = try db.fetchAlbumInfoStatus(title: album.album, artist: album.artist)
                var info = try db.fetchOrCreateAlbumInfo(title: album.album, artist: album.artist)
                if !known.isYearKnown, let year = album.year { info.year = year }
                if !known.isGenreKnown, let genre = album.genre { info.genre = genre }
                try db.updateAlbumInfo(info)
            } catch {
                MidgarLog.error("Album info save failed: \(error.localizedDescription)", category: .database)
            }
        }

        return matched
    }

    /// Whether every file of the folder carries its own title, artist, album and
    /// track number. The tags are read from the files, because a library row no
    /// longer says which of its values came from a tag and which from the file's
    /// name or its folder. The first file that falls short ends the reading, so
    /// a folder of scrambled names costs one read before it goes to the model,
    /// and a file that cannot be read counts as untagged, as does one that once
    /// stopped the app and is never opened again.
    private static func isFiledFromItsTags(_ tracks: [TrackRecord]) async -> Bool {
        let quarantined = ScanJournal.quarantinedPaths()
        guard !tracks.contains(where: { quarantined.contains($0.fileURL) }) else { return false }
        for track in tracks {
            let tags = await AudioMetadataReader.read(
                from: Track.fileURL(forStoredPath: track.fileURL), wantsArtwork: { _, _ in false }
            )
            let complete = TagCompleteness.isComplete(
                title: tags.title, artist: tags.artist, albumTitle: tags.albumTitle, trackNumber: tags.trackNumber
            )
            guard complete else { return false }
        }
        return true
    }

    private static func hasActiveEntitlement() async -> Bool {
        await MainActor.run { PurchaseManager.shared.allowsPlayback }
    }
}
