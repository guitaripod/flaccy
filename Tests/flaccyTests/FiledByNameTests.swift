import FlaccyCore
import Foundation
import Testing
@testable import flaccy

/// A song whose file once stopped the app, or never answered, is filed by what its name says.
struct FiledByNameTests {

    @Test func aSongIsFiledWithoutOpeningItsFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-by-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("03 - Harbour.mp3")
        try TaggedSong.mp3([("TIT2", "Another Name"), ("TPE1", "Somebody Else")], in: .isoLatin1).write(to: file)

        let song = MetadataService.metadataFromPath(of: file)
        #expect(song.title == "Harbour")
        #expect(song.trackNumber == 3)
        #expect(song.codec == "MP3")
        #expect(song.sampleRate == nil, "only the file says this")

        let read = await MetadataService.extractMetadata(from: file)
        #expect(read.song.title == "Another Name")
        #expect(read.song.sampleRate == 44_100)
    }
}
