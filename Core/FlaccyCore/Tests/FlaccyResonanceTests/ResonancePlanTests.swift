import Foundation
import Testing
@testable import FlaccyResonance

@Suite struct ResonancePlanTests {
    /// The plan is told the second by the test, so the clock itself is never asked.
    private struct Clock: ResonanceClock {
        let looseness = 2
        func second(at moment: Double) -> Double? { nil }
    }

    private let song = ResonanceSong(name: "one", file: nil, begins: 0, ends: 30)
    private let other = ResonanceSong(name: "two", file: nil, begins: 0, ends: 40)

    private func score(_ song: ResonanceSong, next: ResonanceSong? = nil) -> ResonanceScore {
        ResonanceScore(song: song, next: next, clock: Clock())
    }

    /// Runs the plan frame by frame and lays what it orders on a tape of names.
    private struct Rig {
        var plan = ResonancePlan()
        var tape: [Int: (song: String, column: Int)?] = [:]
        var orders: [ResonancePlan.Order] = []

        mutating func frame(_ column: Double, second: Double?, score: ResonanceScore?) {
            let asked = plan.orders(at: column, second: second, score: score)
            orders += asked
            for order in asked {
                switch order {
                case .silence(let from, let until):
                    for at in max(from, until - ResonanceTape.columns)..<until { tape[at] = .some(nil) }
                case .sound(let song, let first, let columns, let at, _):
                    for offset in 0..<columns { tape[at + offset] = .some((song.name, first + offset)) }
                }
            }
        }

        func heard(_ column: Int) -> (song: String, column: Int)? { tape[column] ?? nil }
        func isLaid(_ column: Int) -> Bool { tape[column] != nil }
    }

    @Test func theSongLiesOnTheTapeWhereItsClockSaysAndAheadOfEveryFrame() {
        var rig = Rig()
        for frame in 0..<600 {
            let column = 10_000 + Double(frame)
            rig.frame(column, second: 5 + Double(frame) / 120, score: score(song))
            #expect(rig.isLaid(Int(column)) && rig.isLaid(Int(column) + 200))
        }
        for at in stride(from: 10_004, to: 10_590, by: 7) {
            #expect(rig.heard(at)?.song == "one")
            #expect(rig.heard(at)?.column == 600 + at - 10_000)
        }
    }

    @Test func aPlayerThatOpensFindsTheWavesOfTheLastSecondsOnTheWater() {
        var rig = Rig()
        rig.frame(10_000, second: 50, score: score(ResonanceSong(name: "long", file: nil, ends: 400)))
        #expect(rig.heard(9_700)?.column == 5_700)
        #expect(rig.heard(10_000)?.column == 6_000)
        #expect(rig.orders.filter(\.isOpening).count == 1)
    }

    @Test func aPlayerThatOpensOnAPausedSongFindsStillWaterAndTheSongSwellsInLater() {
        var rig = Rig()
        for frame in 0..<50 { rig.frame(10_000 + Double(frame), second: nil, score: nil) }
        #expect(rig.isLaid(9_720) && rig.heard(9_720) == nil && rig.heard(10_200) == nil)
        for frame in 50..<100 { rig.frame(10_000 + Double(frame), second: 1 + Double(frame) / 120, score: score(song)) }
        #expect(rig.orders.filter(\.isOpening).isEmpty && rig.orders.filter(\.isSwelling).count == 1)
        #expect(rig.heard(10_053) == nil && rig.heard(10_054)?.column == 174)
    }

    @Test func aFrameNearlyAlwaysHasNothingToAsk() {
        var plan = ResonancePlan()
        var busy = 0
        for frame in 0..<1_200 where !plan.orders(at: 500 + Double(frame), second: Double(frame) / 120, score: score(song)).isEmpty { busy += 1 }
        #expect(busy <= 7)
    }

    @Test func aPauseLeavesWhatWasHeardAndSilencesTheRest() {
        var rig = Rig()
        for frame in 0..<200 { rig.frame(1_000 + Double(frame), second: 2 + Double(frame) / 120, score: score(song)) }
        for frame in 200..<700 { rig.frame(1_000 + Double(frame), second: nil, score: score(song)) }
        #expect(rig.heard(1_100)?.column == 340)
        #expect(rig.heard(1_200)?.column == 440)
        for at in 1_204..<1_690 { #expect(rig.isLaid(at) && rig.heard(at) == nil) }
    }

    @Test func aPauseAsksForSilenceOnce() {
        var plan = ResonancePlan()
        for frame in 0..<200 { _ = plan.orders(at: 1_000 + Double(frame), second: Double(frame) / 120, score: score(song)) }
        let first = plan.orders(at: 1_200, second: nil, score: score(song))
        #expect(first == [.silence(from: 1_204, until: first.silenceEnd)])
        for frame in 201..<260 { #expect(plan.orders(at: 1_000 + Double(frame), second: nil, score: score(song)).isEmpty) }
    }

    @Test func aSeekLaysTheSongAnewFromThisMomentOnAndKeepsTheWavesAlreadyOut() {
        var rig = Rig()
        for frame in 0..<200 { rig.frame(1_000 + Double(frame), second: 2 + Double(frame) / 120, score: score(song)) }
        for frame in 200..<400 { rig.frame(1_000 + Double(frame), second: 20 + Double(frame) / 120, score: score(song)) }
        #expect(rig.heard(1_150)?.column == 390)
        #expect(rig.heard(1_203)?.column == 443)
        for at in 1_204..<1_390 { #expect(rig.heard(at)?.column == 2_400 + at - 1_000) }
        #expect(rig.orders.filter(\.isSwelling).count == 1)
    }

    @Test func aClockThatTremblesByAColumnIsNoSeek() {
        var plan = ResonancePlan()
        var jumps = 0
        for frame in 0..<900 {
            let tremble = [0, 0.008, -0.008, 0.004][frame % 4]
            jumps += plan.orders(at: 1_000 + Double(frame), second: 2 + Double(frame) / 120 + tremble, score: score(song)).filter(\.isSwelling).count
        }
        #expect(jumps == 0)
    }

    @Test func aClockThatDriftsIsFollowedWithoutASeek() {
        var rig = Rig()
        for frame in 0..<2_000 { rig.frame(1_000 + Double(frame), second: 2 + Double(frame) / 120 * 1.002, score: score(song)) }
        #expect(rig.orders.filter(\.isSwelling).isEmpty)
        let at = 2_990
        let meant = 240 + Int((Double(at - 1_000) * 1.002).rounded())
        #expect(abs((rig.heard(at)?.column ?? 0) - meant) <= 2)
    }

    @Test func theNextSongLiesRightBehindTheEndOfThisOne() {
        var rig = Rig()
        for frame in 0..<440 { rig.frame(1_000 + Double(frame), second: 27 + Double(frame) / 120, score: score(song, next: other)) }
        let end = 1_000 + 3 * 120
        #expect(rig.heard(end - 1)?.song == "one" && rig.heard(end - 1)?.column == 3_599)
        #expect(rig.heard(end)?.song == "two" && rig.heard(end)?.column == 0)
        #expect(rig.heard(end + 100)?.column == 100)
    }

    @Test func aHandoverThatIsReportedLateChangesNothing() {
        var rig = Rig()
        for frame in 0..<350 { rig.frame(1_000 + Double(frame), second: 27 + Double(frame) / 120, score: score(song, next: other)) }
        for frame in 350..<380 { rig.frame(1_000 + Double(frame), second: nil, score: score(song, next: other)) }
        let before = rig.orders.count
        for frame in 380..<400 { rig.frame(1_000 + Double(frame), second: Double(frame - 360) / 120, score: score(other)) }
        #expect(rig.orders.count == before)
        #expect(rig.orders.filter(\.isSwelling).isEmpty)
        for frame in 400..<1_000 { rig.frame(1_000 + Double(frame), second: Double(frame - 360) / 120, score: score(other)) }
        #expect(rig.heard(1_900)?.song == "two" && rig.heard(1_900)?.column == 540)
    }

    @Test func aHandoverThatStartsLateIsLaidAgainWhereItReallyStarts() {
        var rig = Rig()
        for frame in 0..<365 { rig.frame(1_000 + Double(frame), second: min(27 + Double(frame) / 120, 30), score: score(song, next: other)) }
        for frame in 400..<800 { rig.frame(1_000 + Double(frame), second: Double(frame - 400) / 120, score: score(other)) }
        #expect(rig.heard(1_700)?.song == "two" && rig.heard(1_700)?.column == 300)
    }

    @Test func aSongThatRepeatsItselfFollowsItself() {
        var rig = Rig()
        for frame in 0..<355 { rig.frame(1_000 + Double(frame), second: 27 + Double(frame) / 120, score: score(song, next: song)) }
        for frame in 355..<700 { rig.frame(1_000 + Double(frame), second: Double(frame - 360) / 120, score: score(song, next: song)) }
        #expect(rig.heard(1_359)?.column == 3_599)
        #expect(rig.heard(1_360)?.column == 0)
        #expect(rig.heard(1_650)?.column == 290)
        #expect(rig.orders.filter(\.isSwelling).isEmpty)
    }

    @Test func aChangeOfWhatComesNextIsLaidInItsPlace() {
        let third = ResonanceSong(name: "three", file: nil, begins: 0, ends: 50)
        var rig = Rig()
        for frame in 0..<200 { rig.frame(1_000 + Double(frame), second: 27 + Double(frame) / 120, score: score(song, next: other)) }
        #expect(rig.heard(1_400)?.song == "two")
        for frame in 200..<355 { rig.frame(1_000 + Double(frame), second: 27 + Double(frame) / 120, score: score(song, next: third)) }
        #expect(rig.heard(1_359)?.song == "one")
        #expect(rig.heard(1_400)?.song == "three" && rig.heard(1_400)?.column == 40)
    }

    @Test(arguments: [300, 4_800])
    func aStageThatWasHeldLaysTheWaterAnewAsIfItHadMovedAllAlong(held: Int) {
        var rig = Rig()
        for frame in 0..<200 { rig.frame(1_000 + Double(frame), second: 2 + Double(frame) / 120, score: score(song)) }
        let back = 1_200 + held
        for frame in 0..<100 { rig.frame(Double(back + frame), second: 8 + Double(frame) / 120, score: score(song)) }
        #expect(rig.heard(back - 300)?.column == 660)
        #expect(rig.heard(back + 50)?.column == 1_010)
        #expect(rig.orders.filter(\.isOpening).count == 2)
    }

    @Test func aStageThatWasHeldWhileTheSongWasPausedComesBackToStillWater() {
        var rig = Rig()
        for frame in 0..<200 { rig.frame(1_000 + Double(frame), second: 2 + Double(frame) / 120, score: score(song)) }
        for frame in 0..<20 { rig.frame(1_400 + Double(frame), second: nil, score: score(song)) }
        for at in 1_101..<1_404 { #expect(rig.isLaid(at) && rig.heard(at) == nil) }
    }

    @Test func theFirstSongOfACueSheetEndsWhereTheSecondBegins() {
        let first = ResonanceSong(name: "a", file: nil, begins: 100, ends: 110)
        let second = ResonanceSong(name: "b", file: nil, begins: 110, ends: 130)
        var rig = Rig()
        for frame in 0..<240 { rig.frame(3_000 + Double(frame), second: 108 + Double(frame) / 120, score: score(first, next: second)) }
        #expect(rig.heard(3_239)?.column == 13_199)
        #expect(rig.heard(3_240)?.song == "b" && rig.heard(3_240)?.column == 13_200)
    }
}

private extension ResonancePlan.Order {
    var isSwelling: Bool {
        if case .sound(_, _, _, _, .swelling) = self { return true }
        return false
    }
}

private extension [ResonancePlan.Order] {
    var silenceEnd: Int {
        for case .silence(_, let until) in self { return until }
        return 0
    }
}
