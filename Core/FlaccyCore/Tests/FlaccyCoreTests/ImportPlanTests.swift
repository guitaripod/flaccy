import XCTest
@testable import FlaccyCore

/// Mirrored by the tests in `linux/shared/src/import_plan.rs`: same trees,
/// same placements.
final class ImportPlanTests: XCTestCase {

    private var sandbox: URL!
    private var outside: URL!
    private var library: URL!
    private let audio: Set<String> = ["flac", "mp3"]

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-import-\(UUID().uuidString)", isDirectory: true)
        outside = sandbox.appendingPathComponent("outside", isDirectory: true)
        library = sandbox.appendingPathComponent("library", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: sandbox)
    }

    @discardableResult
    private func write(_ path: String, in base: URL, bytes: Int = 4) throws -> URL {
        let url = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func plan(_ picked: [URL]) -> ImportPlan.Plan {
        ImportPlan.plan(picked: picked, libraryRoot: library, audioExtensions: audio)
    }

    private func destinations(_ plan: ImportPlan.Plan) -> [String] {
        plan.items.map(\.destination)
    }

    func testAPickedFileLandsAtTheTopUnderItsOwnName() throws {
        let file = try write("Downloads/song.flac", in: outside)

        let plan = plan([file])

        XCTAssertEqual(destinations(plan), ["song.flac"])
        XCTAssertEqual(plan.items.first?.kind, .audio)
        XCTAssertEqual(plan.items.first?.size, 4)
    }

    func testAPickedFolderKeepsItsNameAndItsTree() throws {
        try write("Score/CD1/01.flac", in: outside)
        try write("Score/CD2/01.flac", in: outside)

        let plan = plan([outside.appendingPathComponent("Score")])

        XCTAssertEqual(destinations(plan), ["Score/CD1/01.flac", "Score/CD2/01.flac"])
    }

    func testOnlyMusicAndItsLyricsTravel() throws {
        for name in ["song.flac", "song.LRC", "song.elrc", "cover.jpg", "notes.txt", ".hidden.flac", ".DS_Store"] {
            try write("Album/\(name)", in: outside)
        }

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(destinations(plan), ["Album/cover.jpg", "Album/song.LRC", "Album/song.elrc", "Album/song.flac"])
        XCTAssertEqual(plan.items.map(\.kind), [.cover, .lyrics, .lyrics, .audio])
    }

    func testOnePictureAFolderTravelsAndOnlyTheCover() throws {
        for name in ["01.flac", "back.jpg", "booklet 01.jpg", "folder.jpg", "front.png", "AlbumArtSmall.jpg"] {
            try write("Album/\(name)", in: outside)
        }
        try write("Loose/02.flac", in: outside)
        try write("Loose/holiday.jpg", in: outside)

        let plan = plan([outside.appendingPathComponent("Album"), outside.appendingPathComponent("Loose")])

        XCTAssertEqual(destinations(plan), ["Album/folder.jpg", "Album/01.flac", "Loose/02.flac"])
    }

    func testAPictureTravelsOnlyWhereASongOfThePickMayUseIt() throws {
        for path in [
            "Artist/folder.jpg", "Artist/Album/cover.jpg", "Artist/Album/01.flac",
            "Artist/Set/cover.jpg", "Artist/Set/CD1/01.flac", "Artist/Scans/cover.jpg",
        ] {
            try write(path, in: outside)
        }

        XCTAssertEqual(
            destinations(plan([outside.appendingPathComponent("Artist")])),
            ["Artist/Album/cover.jpg", "Artist/Album/01.flac", "Artist/Set/cover.jpg", "Artist/Set/CD1/01.flac"]
        )
        XCTAssertEqual(plan([outside.appendingPathComponent("Artist/Album/cover.jpg")]).items, [])
    }

    func testACoverAlreadyThereStaysWhateverItsSize() throws {
        try write("Album/01.flac", in: outside)
        try write("Album/cover.jpg", in: outside, bytes: 9)
        try write("Album/cover.jpg", in: library, bytes: 5)

        let placed = ImportPlan.placements(for: plan([outside.appendingPathComponent("Album")]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.alreadyPresent, .copy(to: "Album/01.flac")])
    }

    func testACoverWaitingInICloudTravelsUnderItsRealName() throws {
        try write("Album/01.flac", in: outside)
        try write("Album/.cover.jpg.icloud", in: outside)

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(destinations(plan), ["Album/cover.jpg", "Album/01.flac"])
        XCTAssertEqual(plan.items.first?.source.lastPathComponent, "cover.jpg")
        XCTAssertNil(plan.items.first?.size)
    }

    func testFormatsThisClientCannotPlayAreCountedByExtension() throws {
        for name in ["01.flac", "02.ogg", "03.OGG", "04.opus", "cover.jpg", "notes.txt"] {
            try write("Album/\(name)", in: outside)
        }

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(destinations(plan), ["Album/cover.jpg", "Album/01.flac"])
        XCTAssertEqual(plan.unplayable, ["ogg": 2, "opus": 1])
        XCTAssertEqual(plan.archives, 0)
    }

    func testProtectedITunesPurchasesAreNamedNotSkippedSilently() throws {
        for name in ["01.m4p", "02.M4P", "03.flac"] {
            try write("iTunes/\(name)", in: outside)
        }

        let plan = plan([outside.appendingPathComponent("iTunes")])

        XCTAssertEqual(destinations(plan), ["iTunes/03.flac"])
        XCTAssertEqual(plan.unplayable, [ImportPlan.protectedExtension: 2])
    }

    func testAZipArchiveIsCountedNotWalked() throws {
        try write("Downloads/Album.zip", in: outside)
        try write("Downloads/Other.ZIP", in: outside)
        try write("Downloads/readme.rar", in: outside)

        let plan = plan([outside.appendingPathComponent("Downloads")])

        XCTAssertEqual(plan.items, [])
        XCTAssertEqual(plan.archives, 2)
        XCTAssertEqual(plan.unplayable, [:])
    }

    func testAPickedFileInAnUnplayableFormatIsCounted() throws {
        let file = try write("song.wv", in: outside)

        let plan = plan([file])

        XCTAssertEqual(plan.items, [])
        XCTAssertEqual(plan.unplayable, ["wv": 1])
    }

    func testAPlaceholderInAnUnplayableFormatIsCountedUnderItsRealExtension() throws {
        try write("Album/.01 Song.dsf.icloud", in: outside)

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(plan.items, [])
        XCTAssertEqual(plan.unplayable, ["dsf": 1])
    }

    func testPassedOverFilesAlreadyInsideTheLibraryAreNotCounted() throws {
        try write("Old/a.wma", in: library)
        try write("Old/b.zip", in: library)

        let plan = plan([library.appendingPathComponent("Old")])

        XCTAssertEqual(plan.unplayable, [:])
        XCTAssertEqual(plan.archives, 0)
    }

    func testAPlayableFormatIsNeverCountedAsPassedOver() throws {
        try write("Album/01.flac", in: outside)
        try write("Album/02.mp3", in: outside)

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(plan.unplayable, [:])
        XCTAssertEqual(plan.archives, 0)
    }

    func testHiddenFoldersAreNotWalked() throws {
        try write("Album/.git/objects/a.flac", in: outside)
        try write("Album/b.flac", in: outside)

        XCTAssertEqual(destinations(plan([outside.appendingPathComponent("Album")])), ["Album/b.flac"])
    }

    func testFoldersASystemKeepsForItselfAreNotWalked() throws {
        try write("Music/$RECYCLE.BIN/S-1-5-21/$RAB12.flac", in: outside)
        try write("Music/#recycle/Album/a.flac", in: outside)
        try write("Music/Album/@eaDir/b.flac/thumb.mp3", in: outside)
        try write("Music/Album/b.flac", in: outside)

        XCTAssertEqual(destinations(plan([outside.appendingPathComponent("Music")])), ["Music/Album/b.flac"])
    }

    func testALyricsFilePickedOnItsOwnIsNotImported() throws {
        let lyrics = try write("song.lrc", in: outside)

        XCTAssertEqual(plan([lyrics]).items, [])
    }

    func testMusicAlreadyInsideTheLibraryIsCountedNotCopied() throws {
        try write("Artist/Album/01.flac", in: library)
        try write("Artist/Album/02.mp3", in: library)
        try write("Artist/Album/02.lrc", in: library)

        let plan = plan([library.appendingPathComponent("Artist")])

        XCTAssertEqual(plan.items, [])
        XCTAssertEqual(plan.alreadyInLibrary, 2)
    }

    func testTheSameFileAtTheSamePathIsAlreadyPresent() throws {
        try write("Album/01.flac", in: outside)
        try write("Album/01.flac", in: library)

        let placed = ImportPlan.placements(for: plan([outside.appendingPathComponent("Album")]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.alreadyPresent])
    }

    func testADifferentFileUnderATakenNameGetsTheNextFreeName() throws {
        try write("Album/01.flac", in: outside, bytes: 9)
        try write("Album/01.flac", in: library, bytes: 4)

        let placed = ImportPlan.placements(for: plan([outside.appendingPathComponent("Album")]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.copy(to: "Album/01_1.flac")])
    }

    func testImportingTheSameFolderTwiceNeverBreedsASecondCopy() throws {
        try write("Album/01.flac", in: outside, bytes: 9)
        try write("Album/01.flac", in: library, bytes: 4)
        try write("Album/01_1.flac", in: library, bytes: 9)

        let placed = ImportPlan.placements(for: plan([outside.appendingPathComponent("Album")]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.alreadyPresent])
    }

    func testTwoPickedFilesThatShareANameDoNotLandOnEachOther() throws {
        let first = try write("a/x.flac", in: outside, bytes: 4)
        let second = try write("b/x.flac", in: outside, bytes: 9)
        let twin = try write("c/x.flac", in: outside, bytes: 4)

        let placed = ImportPlan.placements(for: plan([first, second, twin]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.copy(to: "x.flac"), .copy(to: "x_1.flac"), .alreadyPresent])
        XCTAssertEqual(placed.map(\.presentAt), [nil, nil, "x.flac"])
    }

    func testAFolderReachedTwiceThroughASymlinkIsWalkedOnce() throws {
        try write("Album/01.flac", in: outside)
        try FileManager.default.createSymbolicLink(
            at: outside.appendingPathComponent("Album/loop"),
            withDestinationURL: outside.appendingPathComponent("Album")
        )

        XCTAssertEqual(destinations(plan([outside.appendingPathComponent("Album")])), ["Album/01.flac"])
    }

    func testAnICloudPlaceholderIsPlannedUnderItsRealNameWithNoKnownSize() throws {
        try write("Album/.02 Song.flac.icloud", in: outside)

        let plan = plan([outside.appendingPathComponent("Album")])

        XCTAssertEqual(destinations(plan), ["Album/02 Song.flac"])
        XCTAssertEqual(plan.items.first?.source.lastPathComponent, "02 Song.flac")
        XCTAssertNil(plan.items.first?.size)
    }

    func testAPlaceholderWhoseNameIsTakenIsTreatedAsPresent() throws {
        try write("Album/.01.flac.icloud", in: outside)
        try write("Album/01.flac", in: library)

        let placed = ImportPlan.placements(for: plan([outside.appendingPathComponent("Album")]), in: library)

        XCTAssertEqual(placed.map(\.placement), [.alreadyPresent])
        XCTAssertEqual(placed.map(\.presentAt), ["Album/01.flac"])
    }

    func testPlaceholderNamesAreRecognisedExactly() {
        XCTAssertEqual(ImportPlan.materializedName(ofPlaceholder: ".Song.flac.icloud"), "Song.flac")
        XCTAssertNil(ImportPlan.materializedName(ofPlaceholder: "Song.flac.icloud"))
        XCTAssertNil(ImportPlan.materializedName(ofPlaceholder: ".icloud"))
        XCTAssertNil(ImportPlan.materializedName(ofPlaceholder: ".Song.flac"))
    }

    private func placements(_ picked: [URL], inspector: ImportInspector? = nil) -> [ImportPlan.Placement] {
        ImportPlan.placements(for: plan(picked), in: library, inspector: inspector).map(\.placement)
    }

    func testTheSameAudioAtTheSameSizeIsAlreadyPresent() throws {
        let source = try write("Album/01.flac", in: outside, bytes: 4)
        let target = try write("Album/01.flac", in: library, bytes: 4)
        let inspector = FakeInspector([(source, "f1", "k"), (target, "f1", "k")])

        XCTAssertEqual(placements([outside.appendingPathComponent("Album")], inspector: inspector), [.alreadyPresent])
    }

    func testSameSongWithNewerTagsReplacesTheFile() throws {
        let source = try write("Album/01.flac", in: outside, bytes: 4)
        let target = try write("Album/01.flac", in: library, bytes: 4)
        let inspector = FakeInspector([(source, "f2", "k"), (target, "f1", "k")])

        XCTAssertEqual(
            placements([outside.appendingPathComponent("Album")], inspector: inspector),
            [.replace(at: "Album/01.flac")]
        )
    }

    func testTheSameAudioAtAnotherSizeReplacesTheFile() throws {
        let source = try write("Album/01.flac", in: outside, bytes: 9)
        let target = try write("Album/01.flac", in: library, bytes: 4)
        let inspector = FakeInspector([(source, "f1", "k"), (target, "f1", "k")])

        XCTAssertEqual(
            placements([outside.appendingPathComponent("Album")], inspector: inspector),
            [.replace(at: "Album/01.flac")]
        )
    }

    func testADifferentSongUnderTheSameNameGetsTheNextFreeName() throws {
        let source = try write("Album/01.flac", in: outside, bytes: 4)
        let target = try write("Album/01.flac", in: library, bytes: 4)
        let inspector = FakeInspector([(source, "f2", "k1"), (target, "f1", "k2")])

        XCTAssertEqual(
            placements([outside.appendingPathComponent("Album")], inspector: inspector),
            [.copy(to: "Album/01_1.flac")]
        )
    }

    func testWithoutAnInspectorTheSizeRuleStillDecides() throws {
        try write("Album/01.flac", in: outside, bytes: 4)
        try write("Album/01.flac", in: library, bytes: 4)

        XCTAssertEqual(placements([outside.appendingPathComponent("Album")]), [.alreadyPresent])
    }

    func testASecondPickedFileOfTheSameSizeAsTheClaimIsAlreadyPresent() throws {
        let first = try write("a/x.flac", in: outside, bytes: 4)
        let second = try write("b/x.flac", in: outside, bytes: 4)
        let target = try write("x.flac", in: library, bytes: 2)
        let inspector = FakeInspector([(first, "new", "k"), (second, "newer", "k"), (target, "old", "k")])

        XCTAssertEqual(
            placements([first, second], inspector: inspector),
            [.replace(at: "x.flac"), .alreadyPresent]
        )
    }

    func testTwoPickedNewerVersionsOfOneNameReplaceOnceThenCopy() throws {
        let first = try write("a/x.flac", in: outside, bytes: 4)
        let second = try write("b/x.flac", in: outside, bytes: 9)
        let target = try write("x.flac", in: library, bytes: 2)
        let inspector = FakeInspector([(first, "new", "k"), (second, "newer", "k"), (target, "old", "k")])

        XCTAssertEqual(
            placements([first, second], inspector: inspector),
            [.replace(at: "x.flac"), .copy(to: "x_1.flac")]
        )
    }
}

private struct FakeInspector: ImportInspector {
    let fingerprints: [String: String]
    let songKeys: [String: String]

    init(_ entries: [(url: URL, fingerprint: String, songKey: String)]) {
        fingerprints = Dictionary(uniqueKeysWithValues: entries.map { (Self.key($0.url), $0.fingerprint) })
        songKeys = Dictionary(uniqueKeysWithValues: entries.map { (Self.key($0.url), $0.songKey) })
    }

    /// The plan walks resolved paths, and a temporary folder on the Mac sits behind the `/var` symlink.
    private static func key(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    func audioFingerprint(of url: URL) -> String? {
        fingerprints[Self.key(url)]
    }

    func songKey(of url: URL) -> String? {
        songKeys[Self.key(url)]
    }
}
