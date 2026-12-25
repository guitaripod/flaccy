#if os(macOS) || os(tvOS)
import AVFoundation
import FlaccyCore
import XCTest
@testable import FlaccyEngine

/// A level another device sends is known at once, reached by the sound in small steps, and dropped when a hand on this
/// device's own slider says otherwise. Runs on the person's own defaults, so it puts the volume back.
final class VolumeGlideTests: XCTestCase {

    @MainActor func testALevelFromAnotherDeviceIsReachedWithoutAStep() async throws {
        let engine = PlaybackEngine()
        let kept = UserDefaults.standard.object(forKey: PlaybackEngine.volumeDefaultsKey)
        defer { UserDefaults.standard.set(kept, forKey: PlaybackEngine.volumeDefaultsKey) }
        engine.player = AVQueuePlayer()
        engine.volume = 1

        engine.glideVolume(to: 0.3)
        XCTAssertEqual(engine.volume, 0.3, accuracy: 0.001)
        XCTAssertEqual(try sound(of: engine), 1, accuracy: 0.001)
        var heard: [Float] = [1]
        for _ in 0..<400 where abs(heard[heard.count - 1] - 0.3) > 0.0001 {
            try await Task.sleep(for: .milliseconds(2))
            heard.append(try sound(of: engine))
        }
        XCTAssertEqual(try sound(of: engine), 0.3, accuracy: 0.0001)
        XCTAssertGreaterThan(Set(heard).count, 5, "it arrived in \(Set(heard).count) levels")
        XCTAssertEqual(heard, heard.sorted(by: >))

        engine.glideVolume(to: 0.9)
        engine.volume = 0.5
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(try sound(of: engine), 0.5, accuracy: 0.0001)
    }

    @MainActor private func sound(of engine: PlaybackEngine) throws -> Float {
        try XCTUnwrap(engine.player).volume
    }
}
#endif
