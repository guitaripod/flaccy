import MidgarCore
#if canImport(AVFoundation)
import AVFoundation
import Foundation

/// Reads embedded metadata + duration from an audio file using AVFoundation.
/// Cross-platform (iOS + watchOS); artwork is returned as raw `Data`.
public enum AudioMetadataReader {

    public struct Result: Sendable {
        public let title: String?
        public let artist: String?
        public let albumTitle: String?
        public let albumArtist: String?
        public let trackNumber: Int
        public let duration: TimeInterval
        public let artworkData: Data?
        public let codec: String?
        public let bitDepth: Int?
        public let sampleRate: Int?
        public let channels: Int?
        /// Nil when the file could not be read as a song, which says nothing about its tags.
        public let details: SongDetails?

        public init(
            title: String?,
            artist: String?,
            albumTitle: String?,
            albumArtist: String? = nil,
            trackNumber: Int,
            duration: TimeInterval,
            artworkData: Data?,
            codec: String? = nil,
            bitDepth: Int? = nil,
            sampleRate: Int? = nil,
            channels: Int? = nil,
            details: SongDetails? = nil
        ) {
            self.title = title
            self.artist = artist
            self.albumTitle = albumTitle
            self.albumArtist = albumArtist
            self.trackNumber = trackNumber
            self.duration = duration
            self.artworkData = artworkData
            self.codec = codec
            self.bitDepth = bitDepth
            self.sampleRate = sampleRate
            self.channels = channels
            self.details = details
        }
    }

    public struct FormatInfo: Sendable {
        public let codec: String?
        public let bitDepth: Int?
        public let sampleRate: Int?
        public let channels: Int?
    }

    /// The metadata items AVFoundation loaded for one asset, handed to the concurrent value lookups. AVFoundation builds
    /// the items immutable and nothing here mutates them, so reading them from several tasks is safe.
    private struct LoadedMetadata: @unchecked Sendable {
        let items: [AVMetadataItem]
    }

    public static func read(from url: URL) async -> Result {
        await read(from: url, wantsArtwork: { _, _ in true })
    }

    /// Reads the file, asking `wantsArtwork` with the album and artist tags
    /// before the picture's bytes are loaded, so a scan that already holds this
    /// album's cover never reads or decodes the same picture again.
    public static func read(
        from url: URL,
        wantsArtwork: @Sendable (_ albumTitle: String?, _ artist: String?) -> Bool
    ) async -> Result {
        let asset = SongAsset.reading(url)
        let duration: TimeInterval
        let metadata: LoadedMetadata

        do {
            let loaded = try await asset.load(.duration, .metadata)
            duration = CMTimeGetSeconds(loaded.0)
            metadata = LoadedMetadata(items: loaded.1)
        } catch {
            MidgarLog.error("Metadata load failed for \(url.lastPathComponent): \(error.localizedDescription)", category: .content)
            return Result(title: nil, artist: nil, albumTitle: nil, albumArtist: nil, trackNumber: 0, duration: 0, artworkData: nil)
        }

        async let namesTask = names(in: metadata)
        async let trackTask = trackNumberValue(from: metadata.items)

        let format = await DiskWork.run { readFormat(from: url) }
        let offered = await namesTask
        let ownTag = await flacTag(of: url, insteadOf: offered)
        let names = ownTag?.names ?? offered
        let texts = tagTexts(names)
        let albumTitle = texts[2]
        let artist = texts[1]
        let offeredTrack = await trackTask
        let trackNumber = offeredTrack > 0 ? offeredTrack : ownTag?.trackNumber ?? 0
        let artwork = wantsArtwork(albumTitle, artist) ? await artworkData(from: metadata.items, of: url) : nil

        return Result(
            title: texts[0].map { TrackTitle.display($0, trackNumber: trackNumber) },
            artist: artist,
            albumTitle: albumTitle,
            albumArtist: texts[3],
            trackNumber: trackNumber,
            duration: duration.isFinite && duration > 0 ? duration : 0,
            artworkData: artwork,
            codec: format.codec,
            bitDepth: format.bitDepth,
            sampleRate: format.sampleRate,
            channels: format.channels,
            details: await details(of: url, in: metadata.items, or: ownTag, beside: names)
        )
    }

    /// The year and the genres the file at `url` states, read without its length or its picture for a song that is already in the
    /// library. Nil when the file cannot be read as a song.
    public static func details(of url: URL) async -> SongDetails? {
        guard let items = try? await SongAsset.reading(url).load(.metadata) else { return nil }
        let metadata = LoadedMetadata(items: items)
        let offered = await names(in: metadata)
        let ownTag = await flacTag(of: url, insteadOf: offered)
        return await details(of: url, in: metadata.items, or: ownTag, beside: ownTag?.names ?? offered)
    }

    /// Extracts codec/bit-depth/sample-rate/channels. FLAC says all four in its STREAMINFO block and an Ogg file the three
    /// that apply in its first packet; every other format is read from the source file format.
    /// Returns nil components on any parse failure and never crashes.
    public static func readFormat(from url: URL) -> FormatInfo {
        let ext = url.pathExtension.lowercased()
        var codec = codecName(forExtension: ext)
        var sampleRate: Int?
        var channels: Int?
        var bitDepth: Int?

        if ext == "flac" {
            codec = "FLAC"
            if let stream = parseFLACStreamInfo(url: url) {
                sampleRate = stream.sampleRate
                channels = stream.channels
                bitDepth = stream.bitsPerSample
            }
        } else if SyncStem.convertedExtensions.contains(ext), let stream = OggStreamInfo(of: url) {
            codec = stream.codec
            sampleRate = stream.sampleRate
            channels = stream.channels
        }

        if codec == nil || sampleRate == nil || channels == nil, let file = try? AVAudioFile(forReading: url) {
            let asbd = file.fileFormat.streamDescription.pointee
            if sampleRate == nil, asbd.mSampleRate > 0 { sampleRate = Int(asbd.mSampleRate) }
            if channels == nil, asbd.mChannelsPerFrame > 0 { channels = Int(asbd.mChannelsPerFrame) }
            if bitDepth == nil, asbd.mBitsPerChannel > 0 { bitDepth = Int(asbd.mBitsPerChannel) }
            if codec == nil {
                switch asbd.mFormatID {
                case kAudioFormatAppleLossless: codec = "ALAC"
                case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_LD: codec = "AAC"
                case kAudioFormatMPEGLayer3: codec = "MP3"
                case kAudioFormatLinearPCM: codec = "WAV"
                case kAudioFormatFLAC: codec = "FLAC"
                default: break
                }
            }
        }

        return FormatInfo(codec: codec, bitDepth: bitDepth, sampleRate: sampleRate, channels: channels)
    }

    /// The codec a file with this extension, in small letters, always holds. Nil where the file has to say it.
    public static func codecName(forExtension ext: String) -> String? {
        switch ext {
        case "flac": return "FLAC"
        case "alac": return "ALAC"
        case "mp3": return "MP3"
        case "wav": return "WAV"
        case "aiff", "aif": return "AIFF"
        case "aac": return "AAC"
        default: return nil
        }
    }

    private static func parseFLACStreamInfo(url: URL) -> (sampleRate: Int, channels: Int, bitsPerSample: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 42), header.count >= 42 else { return nil }
        let bytes = [UInt8](header)
        guard bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43 else { return nil }
        guard bytes[4] & 0x7F == 0 else { return nil }

        let base = 8
        let b10 = Int(bytes[base + 10])
        let b11 = Int(bytes[base + 11])
        let b12 = Int(bytes[base + 12])
        let b13 = Int(bytes[base + 13])

        let sampleRate = (b10 << 12) | (b11 << 4) | (b12 >> 4)
        let channels = ((b12 >> 1) & 0x07) + 1
        let bitsPerSample = (((b12 & 0x01) << 4) | (b13 >> 4)) + 1
        guard sampleRate > 0 else { return nil }
        return (sampleRate, channels, bitsPerSample)
    }

    /// The title, artist, album and album artist as the tag gives them.
    private static func names(in metadata: LoadedMetadata) async -> [String?] {
        async let title = stringValue(for: .commonIdentifierTitle, in: metadata.items)
        async let artist = stringValue(for: .commonIdentifierArtist, in: metadata.items)
        async let album = stringValue(for: .commonIdentifierAlbumName, in: metadata.items)
        async let albumArtist = albumArtistValue(from: metadata.items)
        return [await title, await artist, await album, await albumArtist]
    }

    /// The tag of the FLAC file at `url` as Flaccy reads it, when AVFoundation `offered` no name of the song at all: on
    /// tvOS 18 it plays a FLAC file and says nothing about its tags.
    private static func flacTag(of url: URL, insteadOf offered: [String?]) async -> FlacSongTag? {
        guard url.pathExtension.lowercased() == "flac", offered.allSatisfy({ $0 == nil }) else { return nil }
        return await DiskWork.run { FlacSongTag(of: url) }
    }

    private static let id3Extensions: Set<String> = ["mp3", "aac"]

    /// What the tag of the song at `url` states about its year and genres. An MP3's tag is read from the file itself
    /// (`ID3Details`), every other from what AVFoundation found in it, or from `ownTag` where it found nothing. A genre is put back into its script together with the
    /// `names` beside it, which the same tagger wrote.
    private static func details(
        of url: URL, in metadata: [AVMetadataItem], or ownTag: FlacSongTag?, beside names: [String?]
    ) async -> SongDetails {
        let isID3 = id3Extensions.contains(url.pathExtension.lowercased())
        let tag = isID3 ? await DiskWork.run { ID3Details(of: url)?.fields } : ownTag?.fields
        var fields = tag ?? []
        if tag == nil {
            for item in metadata {
                guard let name = await fieldName(of: item), SongDetails.Meaning(of: name) != nil,
                      let text = await fieldText(of: item) else { continue }
                fields.append(SongDetails.Field(name: name, text: text))
            }
        }
        for (index, text) in LegacyTagText.repaired(names + fields.map(\.text)).dropFirst(names.count).enumerated() {
            fields[index].text = text ?? fields[index].text
        }
        return SongDetails.stated(in: fields)
    }

    /// The name an item has in its tag. iTunes numbers its own fields and puts its name before those of others, ID3 keeps the
    /// name a tagger chose beside the text, and the fields of a WAV come with a word before them.
    private static func fieldName(of item: AVMetadataItem) async -> String? {
        switch item.identifier {
        case .iTunesMetadataUserGenre?, .iTunesMetadataPredefinedGenre?: return "GENRE"
        case .iTunesMetadataReleaseDate?: return "DATE"
        case .id3MetadataUserText?: return try? await item.load(.extraAttributes)?[.info] as? String
        default: break
        }
        guard let name = item.key as? String else { return nil }
        let wrapping = ["com.apple.iTunes.", "info-"].first(where: name.hasPrefix) ?? ""
        return String(name.dropFirst(wrapping.count))
    }

    private static func fieldText(of item: AVMetadataItem) async -> String? {
        guard item.identifier == .iTunesMetadataPredefinedGenre else { return try? await item.load(.stringValue) }
        return (try? await item.load(.dataValue)).flatMap(SongDetails.genreText(ofPredefined:))
    }

    /// The title, artist, album and album artist as the tag gave them, put back into the script they were written in
    /// and then trimmed. The repair comes first because a trim can cut a two-byte character in half: the second
    /// byte of a Shift-JIS «あ» reads as a no-break space.
    private static func tagTexts(_ raw: [String?]) -> [String?] {
        LegacyTagText.repaired(raw).map { text in
            guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
    }

    /// The tag's text as stored, untrimmed, or nil when it is absent or blank.
    private static func stringValue(
        for identifier: AVMetadataIdentifier,
        in metadata: [AVMetadataItem]
    ) async -> String? {
        let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier)
        guard let item = items.first, let value = try? await item.load(.stringValue) else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    /// The `ALBUMARTIST` tag under every spelling AVFoundation exposes it.
    ///
    /// There is no common identifier for it, and Vorbis comments surface as raw
    /// string keys the way `TRACKNUMBER` does, so the raw keys are read first
    /// and the container-specific identifiers (`aART` on MP4, `TPE2` on ID3)
    /// stand in for the formats that do carry one. An album with no tag at all
    /// is not a failure — `AlbumCredit` derives a credit from the release
    /// instead, which is the case most rips in the wild land in.
    private static func albumArtistValue(from metadata: [AVMetadataItem]) async -> String? {
        let keys: Set<String> = ["ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST", "BAND"]
        for item in metadata {
            guard let key = item.key as? String, keys.contains(key.uppercased()) else { continue }
            if let value = try? await item.load(.stringValue),
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }

        let identifiers: [AVMetadataIdentifier] = [.iTunesMetadataAlbumArtist, .id3MetadataBand]
        for identifier in identifiers {
            if let value = await stringValue(for: identifier, in: metadata) {
                return value
            }
        }
        return nil
    }

    /// The song's place on its release from the first tag that names one: a
    /// Vorbis `TRACKNUMBER` or ID3 `TRCK` as text (`7/12`), an MP4 `trkn` as
    /// its binary pair, and whatever number AVFoundation offers last.
    private static func trackNumberValue(from metadata: [AVMetadataItem]) async -> Int {
        for item in metadata {
            if let key = item.key as? String, key.uppercased() == "TRACKNUMBER",
               let value = try? await item.load(.stringValue),
               case let number = TrackNumberTag.number(fromText: value), number > 0 {
                return number
            }
        }

        for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .id3MetadataTrackNumber) {
            if let value = try? await item.load(.stringValue),
               case let number = TrackNumberTag.number(fromText: value), number > 0 {
                return number
            }
        }

        for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .iTunesMetadataTrackNumber) {
            if let data = try? await item.load(.dataValue),
               case let number = TrackNumberTag.number(fromMP4Pair: data), number > 0 {
                return number
            }
        }

        let identifiers: [AVMetadataIdentifier] = [.id3MetadataTrackNumber, .iTunesMetadataTrackNumber]
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier) {
                if let value = try? await item.load(.numberValue), value.intValue > 0 {
                    return value.intValue
                }
            }
        }
        return 0
    }

    /// The song's cover among the pictures AVFoundation offers, or the one it keeps to itself (`EmbeddedPicture`).
    private static func artworkData(from metadata: [AVMetadataItem], of url: URL) async -> Data? {
        let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
        var kinds: [Int] = []
        for item in items { kinds.append(items.count > 1 ? await pictureKind(of: item) : EmbeddedPicture.Kind.frontCover) }
        guard let cover = EmbeddedPicture.cover(ofKinds: kinds) else { return EmbeddedPicture.cover(in: url) }
        return try? await items[cover].load(.dataValue)
    }

    /// What an ID3 picture is of, which AVFoundation tells by the name the ID3 standard gives it. The pictures of every other
    /// format come without one and with the cover first.
    private static func pictureKind(of item: AVMetadataItem) async -> Int {
        guard let extra = try? await item.load(.extraAttributes),
              let name = extra[AVMetadataExtraAttributeKey(rawValue: "pictureType")] as? String else { return EmbeddedPicture.Kind.frontCover }
        return switch name {
        case "Cover (front)": EmbeddedPicture.Kind.frontCover
        case "Other": EmbeddedPicture.Kind.other
        case "Cover (back)": EmbeddedPicture.Kind.backCover
        case _ where name.contains("file icon"): EmbeddedPicture.Kind.icon
        default: EmbeddedPicture.Kind.leaflet
        }
    }
}

#endif
