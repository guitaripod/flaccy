import FlaccyCore
import Foundation
import Testing
@testable import flaccy

/// The copying half of an import against real folders.
struct LibraryImporterTests {

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("importer-\(UUID().uuidString)")

    private func run(_ picked: [String]) async throws -> LibraryImportOutcome {
        let library = root.appendingPathComponent("library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        return await LibraryImporter.run(
            picked.map(root.appendingPathComponent), into: library, progress: { _ in }, decideReplacements: { _ in .replace }
        )
    }

    private func write(_ name: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(name.utf8).write(to: root.appendingPathComponent(name))
    }

    @Test func aSongThatWentAwayIsUnreachableAndTheRestComeIn() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("01.flac")
        try write("03.flac")
        let outcome = try await run(["01.flac", "02.flac", "03.flac"])
        #expect(outcome.imported == 2 && outcome.failed == 1)
        #expect(outcome.failure == .unreachable)
    }

    @Test func anImportThatWentWellNamesNoCause() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("01.flac")
        let outcome = try await run(["01.flac"])
        #expect(outcome.imported == 1 && outcome.failure == nil && outcome.shortfall == nil)
    }
}
