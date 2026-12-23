import FlaccyCore
import Foundation
@testable import flaccy

extension ScanJournal {

    /// Leaves in `home` what a run of `pass` that never finished would have, a mark and a path a line.
    static func leave(_ lines: [(Character, String)], by pass: Pass, in home: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(lines.map { ScanJournalReplay.line($0.0, path: $0.1) }.joined().utf8)
            .write(to: home.appendingPathComponent(pass.rawValue))
    }
}
