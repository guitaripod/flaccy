import Foundation
import Testing
@testable import FlaccyResonance

@Suite struct ResonanceAnalyzerTests {
    private static let seconds = 3.0

    private static func tone(_ hertz: Double, rate: Double, loudness: Double = 0.4) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(loudness * sin(2 * .pi * hertz * Double($0) / rate)) }
    }

    /// Clicks with a low body, one at each of `moments`.
    private static func thumps(at moments: [Double], rate: Double) -> [Float] {
        var sound = [Float](repeating: 0, count: Int(seconds * rate))
        for moment in moments {
            let first = Int(moment * rate)
            for offset in 0..<Int(0.25 * rate) where first + offset < sound.count {
                let age = Double(offset) / rate
                sound[first + offset] += Float(0.8 * exp(-age / 0.06) * sin(2 * .pi * 62 * age))
            }
        }
        return sound
    }

    private func stretch(_ left: [Float], _ right: [Float], rate: Double) throws -> ResonanceStretch {
        let analyzer = try #require(ResonanceAnalyzer())
        let reference = analyzer.reference(left: left, right: right, rate: rate) ?? .standard
        return analyzer.stretch(left: left, right: right, rate: rate, origin: 0, firstColumn: 60, columns: 240, reference: reference)
    }

    private func loudestBand(_ stretch: ResonanceStretch, side: Int) -> Int? {
        let column = 120
        let levels = (0..<ResonanceStretch.bandCount).map { stretch.bands[($0 * stretch.columns + column) * 2 + side] }
        guard let most = levels.max(), most > 0 else { return nil }
        let strong = levels.indices.filter { Double(levels[$0]) > Double(most) * 0.97 }
        return Int((Double(strong.reduce(0, +)) / Double(strong.count)).rounded())
    }

    @Test(arguments: [44_100.0, 48_000, 88_200, 96_000, 176_400, 192_000])
    func aToneLandsInItsOwnBandWhateverTheSongsRate(rate: Double) throws {
        for band in rate == 44_100 ? [12, 24, 36, 45, 57, 72, 88] : [20, 88] {
            let sound = Self.tone(ResonanceStretch.hertz(ofBand: band), rate: rate)
            let found = try #require(loudestBand(stretch(sound, sound, rate: rate), side: 0))
            #expect(abs(found - band) <= 1, "band \(band) at \(rate) Hz was found in \(found)")
        }
    }

    @Test func theLeftSideAndTheRightAreToldApart() throws {
        let low = Self.tone(ResonanceStretch.hertz(ofBand: 30), rate: 44_100), high = Self.tone(ResonanceStretch.hertz(ofBand: 70), rate: 44_100)
        let heard = try stretch(low, high, rate: 44_100)
        #expect(abs((loudestBand(heard, side: 0) ?? 0) - 30) <= 1)
        #expect(abs((loudestBand(heard, side: 1) ?? 0) - 70) <= 1)
    }

    @Test(arguments: [44_100.0, 96_000, 192_000])
    func aKickIsFoundOnItsColumn(rate: Double) throws {
        let moments = [0.8, 1.3, 1.8, 2.2]
        let sound = Self.thumps(at: moments, rate: rate)
        let kicks = try stretch(sound, sound, rate: rate).blows.filter { $0.drum == .kick }
        #expect(kicks.count == moments.count)
        for (kick, moment) in zip(kicks, moments) { #expect(abs(Double(kick.column) / 120 - moment) <= 0.017, "at \(moment) found \(kick.column)") }
    }

    @Test func aKicksRingStartsWithItsCrest() throws {
        let sound = Self.thumps(at: [1.5], rate: 44_100)
        let heard = try stretch(sound, sound, rate: 44_100)
        let wave = (0..<heard.columns).map { Int(heard.pulses[$0 * 4]) - Int(ResonanceStretch.atRest) }
        let crest = try #require(wave.indices.max { wave[$0] < wave[$1] })
        #expect(abs(crest + 60 - 180) <= 2)
        #expect(wave[0..<(crest - 8)].allSatisfy { abs($0) < 200 })
    }

    @Test func silenceIsStill() throws {
        let nothing = [Float](repeating: 0, count: 44_100 * 4)
        let analyzer = try #require(ResonanceAnalyzer())
        let heard = analyzer.stretch(left: nothing, right: nothing, rate: 44_100, origin: 0, firstColumn: 0, columns: 240, reference: .standard)
        #expect(heard == .silence(firstColumn: 0, columns: 240))
    }

    @Test func twoStretchesMeetWithoutAStep() throws {
        let rate = 44_100.0
        let sound = (0..<Int(Self.seconds * rate)).map { index -> Float in
            let moment = Double(index) / rate
            return Float(0.3 * sin(2 * .pi * 220 * moment) * (0.6 + 0.4 * sin(2 * .pi * 0.7 * moment)) + 0.2 * sin(2 * .pi * 660 * moment))
        }
        let analyzer = try #require(ResonanceAnalyzer())
        let reference = try #require(analyzer.reference(left: sound, right: sound, rate: rate))
        func heard(_ first: Int, _ columns: Int) -> ResonanceStretch {
            analyzer.stretch(left: sound, right: sound, rate: rate, origin: 0, firstColumn: first, columns: columns, reference: reference)
        }
        let whole = heard(100, 200), second = heard(200, 100)
        let band = 36
        let steps = (20..<100).map { abs(Int(whole.bands[(band * 200 + 100 + $0) * 2]) - Int(second.bands[(band * 100 + $0) * 2])) }
        #expect((steps.max() ?? 0) < 1_800)
    }

    @Test func everyStretchHasItsWholeLength() {
        #expect(ResonanceStretch.silence(columns: 50).bands.count == 50 * 216)
        #expect(ResonanceStretch.breeze(firstColumn: 7, columns: 90).pulses.count == 360)
        let swollen = ResonanceStretch.breeze(firstColumn: 0, columns: 90).swelling(from: 20, over: 22)
        #expect(swollen.pulses[19 * 4 + 3] == 0 && swollen.pulses[60 * 4 + 3] > 20_000)
    }
}
