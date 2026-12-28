import FlaccyCore
import XCTest

final class SoundCheckTests: XCTestCase {

    private func sine(decibels: Double, seconds: Double, rate: Double, channels: Int, frequency: Double = 1_000) -> [Float] {
        let amplitude = pow(10, decibels / 20)
        let frames = Int(seconds * rate)
        var samples = [Float](repeating: 0, count: frames * channels)
        for frame in 0..<frames {
            let value = Float(amplitude * sin(2 * Double.pi * frequency * Double(frame) / rate))
            for channel in 0..<channels { samples[frame * channels + channel] = value }
        }
        return samples
    }

    private func measure(_ parts: [[Float]], rate: Double, channels: Int, chunk: Int = 4_096) -> LoudnessMeter.Result {
        var meter = LoudnessMeter(sampleRate: rate, channels: channels)
        for part in parts {
            var start = 0
            while start < part.count {
                let end = min(start + chunk * channels, part.count)
                meter.feed(Array(part[start..<end]))
                start = end
            }
        }
        return meter.result()
    }

    func testAStereoSineReadsAsItsLevelAtEveryRate() throws {
        for rate in [44_100.0, 48_000, 96_000] {
            let result = measure([sine(decibels: -23, seconds: 20, rate: rate, channels: 2)], rate: rate, channels: 2)
            XCTAssertEqual(try XCTUnwrap(result.lufs), -23, accuracy: 0.1, "at \(rate) Hz")
            XCTAssertEqual(result.peak, pow(10, -23.0 / 20), accuracy: 0.001)
        }
    }

    func testAMonoSineReadsThreeDecibelsUnderTheSameStereoSine() throws {
        let result = measure([sine(decibels: -20, seconds: 10, rate: 48_000, channels: 1)], rate: 48_000, channels: 1)
        XCTAssertEqual(try XCTUnwrap(result.lufs), -23.01, accuracy: 0.1)
    }

    func testQuietPassagesUnderTheRelativeGateDoNotCount() throws {
        let rate = 48_000.0
        let quiet = sine(decibels: -36, seconds: 10, rate: rate, channels: 2)
        let loud = sine(decibels: -23, seconds: 60, rate: rate, channels: 2)
        let result = measure([quiet, loud, quiet], rate: rate, channels: 2)
        XCTAssertEqual(try XCTUnwrap(result.lufs), -23, accuracy: 0.1)
    }

    func testPassagesUnderTheAbsoluteGateDoNotCount() throws {
        let rate = 48_000.0
        let silence = sine(decibels: -72, seconds: 20, rate: rate, channels: 2)
        let loud = sine(decibels: -26, seconds: 20, rate: rate, channels: 2)
        let result = measure([silence, loud, silence], rate: rate, channels: 2)
        XCTAssertEqual(try XCTUnwrap(result.lufs), -26, accuracy: 0.1)
    }

    func testChunkSizeDoesNotChangeTheMeasurement() throws {
        let signal = sine(decibels: -18, seconds: 5, rate: 44_100, channels: 2, frequency: 220)
        let whole = measure([signal], rate: 44_100, channels: 2, chunk: signal.count)
        let pieces = measure([signal], rate: 44_100, channels: 2, chunk: 333)
        XCTAssertEqual(try XCTUnwrap(whole.lufs), try XCTUnwrap(pieces.lufs), accuracy: 1e-9)
    }

    func testSilenceHasNoLoudnessAndNoLevel() {
        let result = measure([[Float](repeating: 0, count: 96_000)], rate: 48_000, channels: 2)
        XCTAssertNil(result.lufs)
        XCTAssertEqual(SoundCheck.tenths(lufs: result.lufs, peak: result.peak), 0)
        XCTAssertNil(LoudnessMeter(sampleRate: 48_000, channels: 2).result().lufs)
    }

    func testASongShorterThanABlockIsStillMeasured() throws {
        let result = measure([sine(decibels: -20, seconds: 0.2, rate: 48_000, channels: 2)], rate: 48_000, channels: 2)
        XCTAssertEqual(try XCTUnwrap(result.lufs), -20, accuracy: 0.3)
    }

    func testARateTooLowForTheShelfStillMeasures() throws {
        let result = measure([sine(decibels: -14, seconds: 10, rate: 1_000, channels: 1, frequency: 230)], rate: 1_000, channels: 1)
        XCTAssertEqual(try XCTUnwrap(result.lufs), -17.7, accuracy: 2.5)
    }

    func testLoudSongsComeDownToTheTarget() {
        XCTAssertEqual(SoundCheck.tenths(lufs: -8, peak: 1), -80)
        XCTAssertEqual(SoundCheck.tenths(lufs: -16, peak: 1), 0)
        XCTAssertEqual(SoundCheck.tenths(lufs: 0, peak: 1), -120)
    }

    func testQuietSongsRiseOnlyAsFarAsTheirPeakAllows() {
        XCTAssertEqual(SoundCheck.tenths(lufs: -22, peak: pow(10, -10.0 / 20)), 60)
        XCTAssertEqual(SoundCheck.tenths(lufs: -22, peak: pow(10, -3.0 / 20)), 30)
        XCTAssertEqual(SoundCheck.tenths(lufs: -22, peak: 1), 0)
        XCTAssertEqual(SoundCheck.tenths(lufs: -40, peak: 0.01), 120)
        XCTAssertEqual(SoundCheck.tenths(lufs: .nan, peak: 0.5), 0)
    }

    func testTheSongsOwnVolumeAddsOnTop() {
        XCTAssertEqual(SoundCheck.combined(songGain: 30, soundCheck: -50), -20)
        XCTAssertEqual(SoundCheck.combined(songGain: 100, soundCheck: 60), 120)
        XCTAssertEqual(SoundCheck.combined(songGain: -100, soundCheck: -60), -120)
    }

    func testAnAlbumsVolumeAddsToTheSongsAndToSoundCheck() {
        XCTAssertEqual(SoundCheck.combined(songGain: 30, albumGain: -20, soundCheck: -50), -40)
        XCTAssertEqual(SoundCheck.combined(songGain: 80, albumGain: 80, soundCheck: 0), 120)
        XCTAssertEqual(SoundCheck.combined(songGain: 80, albumGain: 80, soundCheck: -100), 60)
    }

    func testLoudnessReadsWithATrueMinus() {
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(SoundCheck.label(lufs: -9.84, locale: english), "\u{2212}9.8 LUFS")
        XCTAssertEqual(SoundCheck.label(lufs: -9.84, locale: Locale(identifier: "de_DE")), "\u{2212}9,8 LUFS")
        XCTAssertEqual(SoundCheck.label(lufs: -0.01, locale: english), "0.0 LUFS")
    }
}
