import FlaccyCore
import FlaccyEngine
import Foundation
import os
import Testing
import UIKit
@testable import flaccy

/// The pictures lying beside the songs of a real folder, and those inside them, become the covers of a real database.
struct FolderCoverAdoptionTests {

    /// A library folder with its database, and what the screens were told of.
    private final class Shelf: Sendable {

        let root: URL
        let database: DatabaseManager
        private let told = OSAllocatedUnfairLock(initialState: [HoistedAlbumCover]())

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("flaccy-folder-covers-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            database = try DatabaseManager(path: root.appendingPathComponent("library.sqlite").path)
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
        }

        var announced: [HoistedAlbumCover] { told.withLock { $0 } }

        func song(_ path: String, artist: String = "North Window", album: String, picture: Data? = nil) throws {
            try database.insertTracks([TrackRecord(
                fileURL: path, title: path, artist: artist, albumTitle: album, trackNumber: 1,
                duration: 200, artworkData: picture, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
            )])
        }

        func put(_ picture: Data, at path: String, written: Date = .distantPast) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try picture.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)
        }

        /// Looks through the pictures the folder holds, as the library's walk lists them.
        func adopt(atMost limit: Int = .max) async -> [String] {
            let paths = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
            let pictures = Dictionary(grouping: paths.filter(ArtworkLocalRules.isCandidate(fileName:))) {
                ($0 as NSString).deletingLastPathComponent
            }.mapValues { $0.map { ($0 as NSString).lastPathComponent } }
            return await FolderCoverAdoption(adoption: adoption, root: root).run(pictures, atMost: limit)
        }

        func adoptFromInsideTheSongs() async -> Bool {
            await EmbeddedCoverAdoption(adoption: adoption, root: root, records: records).run()
        }

        /// Has the next pass find that the last scan stopped the app at `path`, read on its own.
        func stopTheApp(at path: String) throws {
            try ScanJournal.leave([(ScanJournalReplay.aloneMark, path)], by: .scan, in: records)
            ScanJournal(.scan, paths: [path], in: records).close()
        }

        private var records: URL { root.appendingPathComponent("records", isDirectory: true) }

        private var adoption: CoverAdoption {
            CoverAdoption(database: database) { [told] covers in told.withLock { $0 += covers } }
        }

        func hue(of album: String, by artist: String = "North Window") throws -> CGFloat? {
            guard let data = try database.fetchAlbumArtwork(title: album, artist: artist) else { return nil }
            return UIImage(data: data).flatMap(FolderCoverAdoptionTests.hue(of:))
        }
    }

    /// A plain picture, told from others by its `hue`.
    private static func picture(hue: CGFloat, side: CGFloat = 300) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor(hue: hue, saturation: 1, brightness: 1, alpha: 1).setFill()
            $0.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    /// As much of a FLAC file as is read of it, with `picture` marked as something other than a cover.
    private static func flac(holding picture: Data?) -> Data {
        func number(_ value: Int) -> Data { Data(withUnsafeBytes(of: UInt32(value).bigEndian, Array.init)) }
        func block(_ type: UInt8, _ content: Data) -> Data { Data([type]) + number(content.count).dropFirst() + content }
        let cover = picture.map { number(0) + number(10) + Data("image/jpeg".utf8) + Data(count: 20) + number($0.count) + $0 }
        return Data("fLaC".utf8) + block(0, Data(count: 34)) + (cover.map { block(6, $0) } ?? Data()) + block(0x81, Data(count: 8))
    }

    private static func hue(of image: UIImage) -> CGFloat? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let cover = image.cgImage, let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cover, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var hue: CGFloat = 0
        UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
            .getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return hue
    }

    private func expect(_ hue: CGFloat?, _ expected: CGFloat, _ place: SourceLocation = #_sourceLocation) {
        #expect(hue.map { abs($0 - expected) < 0.03 } == true, "\(String(describing: hue))", sourceLocation: place)
    }

    @Test func anAlbumTakesThePictureBesideItsSongsAndTheScreensHearOfIt() async throws {
        let shelf = try Shelf()
        try shelf.song("Paper Boats/01.flac", album: "Paper Boats")
        try shelf.song("Paper Boats/02.flac", album: "Paper Boats")
        try shelf.put(Self.picture(hue: 0.3), at: "Paper Boats/cover.jpg")
        #expect(await shelf.adopt().isEmpty)
        expect(try shelf.hue(of: "Paper Boats"), 0.3)
        #expect(shelf.announced.map(\.albumTitle) == ["Paper Boats"])
    }

    @Test func aLargePictureIsStoredAtTheSizeCoversAreKeptAt() async throws {
        let shelf = try Shelf()
        try shelf.song("Paper Boats/01.flac", album: "Paper Boats")
        try shelf.put(Self.picture(hue: 0.3, side: 3000), at: "Paper Boats/folder.jpg")
        _ = await shelf.adopt()
        let stored = try #require(try shelf.database.fetchAlbumArtwork(title: "Paper Boats", artist: "North Window"))
        #expect(UIImage(data: stored)?.size.width == 1600)
    }

    @Test func aCoverThatWasFoundOrChosenStays() async throws {
        let shelf = try Shelf()
        try shelf.song("Found/01.flac", album: "Found", picture: Self.picture(hue: 0.6))
        try shelf.song("Chosen/01.flac", album: "Chosen")
        try shelf.database.saveCustomCover(Self.picture(hue: 0.8), forKeys: [("Chosen", "North Window")])
        try shelf.put(Self.picture(hue: 0.3), at: "Found/cover.jpg")
        try shelf.put(Self.picture(hue: 0.3), at: "Chosen/cover.jpg")
        _ = await shelf.adopt()
        expect(try shelf.hue(of: "Found"), 0.6)
        expect(try shelf.hue(of: "Chosen"), 0.8)
        #expect(shelf.announced.isEmpty)
    }

    @Test func aCompilationHasItsPictureUnderEveryPerformerAndItsOwnCredit() async throws {
        let shelf = try Shelf()
        let performers = ["Ada Verse", "Bram Kite", "Cora Lund", "Dov Hale"]
        for (index, artist) in performers.enumerated() {
            try shelf.song("Club Nights/0\(index).flac", artist: artist, album: "Club Nights")
        }
        try shelf.put(Self.picture(hue: 0.3), at: "Club Nights/front.png")
        _ = await shelf.adopt()
        for artist in performers + ["Various Artists"] { expect(try shelf.hue(of: "Club Nights", by: artist), 0.3) }
    }

    @Test func aPictureAmongLooseSongsIsTheCoverOfNone() async throws {
        let shelf = try Shelf()
        for album in ["Album A", "Album B", "Album C"] { try shelf.song("Downloads/\(album).flac", album: album) }
        try shelf.put(Self.picture(hue: 0.3), at: "Downloads/cover.jpg")
        _ = await shelf.adopt()
        for album in ["Album A", "Album B", "Album C"] { #expect(try shelf.hue(of: album) == nil) }
    }

    @Test func aPictureStillBeingCopiedIsWorthAnotherLookAndADamagedOneIsNot() async throws {
        let shelf = try Shelf()
        let whole = Self.picture(hue: 0.3)
        try shelf.song("Arriving/01.flac", album: "Arriving")
        try shelf.song("Damaged/01.flac", album: "Damaged")
        try shelf.put(whole.prefix(whole.count / 2), at: "Arriving/cover.jpg", written: Date())
        try shelf.put(whole.prefix(whole.count / 2), at: "Damaged/cover.jpg", written: Date(timeIntervalSinceNow: -3600))
        #expect(await shelf.adopt() == ["Arriving"])
        #expect(try shelf.hue(of: "Arriving") == nil)
        try shelf.put(whole, at: "Arriving/cover.jpg", written: Date())
        #expect(await shelf.adopt().isEmpty)
        expect(try shelf.hue(of: "Arriving"), 0.3)
        #expect(try shelf.hue(of: "Damaged") == nil)
    }

    @Test func anAlbumReadByAnEarlierBuildTakesThePictureInsideOneOfItsSongs() async throws {
        let shelf = try Shelf()
        for song in ["01.flac", "02.flac"] { try shelf.song("Paper Boats/\(song)", album: "Paper Boats") }
        try shelf.put(Self.flac(holding: nil), at: "Paper Boats/01.flac")
        try shelf.put(Self.flac(holding: Self.picture(hue: 0.3)), at: "Paper Boats/02.flac")
        try shelf.song("Found/01.flac", album: "Found", picture: Self.picture(hue: 0.6))
        try shelf.put(Self.flac(holding: Self.picture(hue: 0.3)), at: "Found/01.flac")
        try shelf.song("Bare/01.flac", album: "Bare")
        #expect(await shelf.adoptFromInsideTheSongs())
        expect(try shelf.hue(of: "Paper Boats"), 0.3)
        expect(try shelf.hue(of: "Found"), 0.6)
        #expect(try shelf.hue(of: "Bare") == nil)
        #expect(shelf.announced.map(\.albumTitle) == ["Paper Boats"])
    }

    @Test func aSongThatOnceStoppedTheAppIsNotOpenedForItsPicture() async throws {
        let shelf = try Shelf()
        try shelf.song("Alone/01.flac", album: "Alone")
        try shelf.put(Self.flac(holding: Self.picture(hue: 0.3)), at: "Alone/01.flac")
        try shelf.stopTheApp(at: "Alone/01.flac")
        #expect(await shelf.adoptFromInsideTheSongs())
        #expect(try shelf.hue(of: "Alone") == nil)
        try shelf.song("Alone/02.flac", album: "Alone")
        try shelf.put(Self.flac(holding: Self.picture(hue: 0.6)), at: "Alone/02.flac")
        #expect(await shelf.adoptFromInsideTheSongs())
        expect(try shelf.hue(of: "Alone"), 0.6)
    }

    @Test func onlyAsManyPicturesAreReadAsAskedForInTheOrderOfTheSongs() async throws {
        let shelf = try Shelf()
        for album in ["C", "A", "B"] {
            try shelf.song("\(album)/01.flac", album: album)
            try shelf.put(Self.picture(hue: 0.3), at: "\(album)/cover.jpg")
        }
        _ = await shelf.adopt(atMost: 2)
        #expect(Set(shelf.announced.map(\.albumTitle)) == ["A", "B"])
        _ = await shelf.adopt()
        #expect(shelf.announced.count == 3)
    }

    @Test func aPickedFoldersCoverComesAlongWithoutBeingCounted() async throws {
        let shelf = try Shelf()
        let picked = shelf.root.appendingPathComponent("Elsewhere/Paper Boats", isDirectory: true)
        let library = shelf.root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try shelf.put(Data(repeating: 7, count: 5), at: "Elsewhere/Paper Boats/01.flac")
        try shelf.put(Self.picture(hue: 0.3), at: "Elsewhere/Paper Boats/cover.jpg")
        try shelf.put(Self.picture(hue: 0.6), at: "Elsewhere/Paper Boats/back.jpg")
        let outcome = await LibraryImporter.run([picked], into: library, progress: { _ in }, decideReplacements: { _ in .keepBoth })
        #expect(outcome.imported == 1)
        #expect(outcome.lyrics == 0)
        let arrived = try FileManager.default.contentsOfDirectory(atPath: library.appendingPathComponent("Paper Boats").path)
        #expect(arrived.sorted() == ["01.flac", "cover.jpg"])
    }
}
