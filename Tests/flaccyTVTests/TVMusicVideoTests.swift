#if FLACCY_MUSIC_VIDEO
import Foundation
import Testing

@testable import Flaccy

struct TVMusicVideoTests {

    private let cut = VideoTimeline([.init(start: 117.1, offset: -16.5, rate: 0.998), .init(start: 0, offset: 1.9, rate: 1), .init(start: 9.3, offset: -7.2, rate: 1)])

    @Test func aVideoIsWhereItsStretchOfTheSongSays() {
        #expect(abs(cut.videoTime(at: 5) - (6.9)) < 0.0001)
        #expect(abs(cut.videoTime(at: 10) - (2.8)) < 0.0001)
        #expect(abs(cut.videoTime(at: 127.1) - (117.1 - 16.5 + 9.98)) < 0.0001)
        #expect(cut.rate(at: 130) == 0.998)
        #expect(VideoTimeline([]).videoTime(at: 42) == 42)
        #expect(VideoTimeline([.init(start: 20, offset: 3, rate: 1)]).videoTime(at: 4) == 7, "the first stretch reaches back to the beginning")
    }

    @Test func aPictureOnTheBeatIsLeftAlone() {
        var governor = VideoGovernor()
        #expect(governor.step(drift: 0.02, now: 0, base: 1) == nil)
        #expect(governor.step(drift: -0.05, now: 1, base: 1) == nil)
    }

    @Test func aSmallGapIsClosedBySpeedWithinItsLimit() {
        var governor = VideoGovernor()
        guard case .rate(let slower)? = governor.step(drift: 0.3, now: 0, base: 1) else {
            Issue.record("nothing was done")
            return
        }
        #expect(abs(slower - (0.94)) < 0.0001)
        guard case .rate(let faster)? = governor.step(drift: -0.7, now: 1, base: 1) else {
            Issue.record("nothing was done")
            return
        }
        #expect(abs(faster - (1 + VideoGovernor.furthestRate)) < 0.0001)
        #expect(governor.step(drift: 0, now: 2, base: 1) == .rate(1))
    }

    @Test func aLargeGapIsJumpedAndJumpsKeepTheirDistance() {
        var governor = VideoGovernor()
        #expect(governor.step(drift: 3, now: 10, base: 1) == .jump)
        #expect(governor.step(drift: 3, now: 10.5, base: 1) == .rate(1 - VideoGovernor.furthestRate))
        #expect(governor.step(drift: 3, now: 13, base: 1) == .jump)
        #expect(governor.step(drift: 3, now: 13.2, base: 1) != .jump)
        governor.followAtOnce()
        #expect(governor.step(drift: 30, now: 13.4, base: 1) == .jump)
    }

    @Test func aGapClosesForGood() {
        var governor = VideoGovernor()
        var (drift, rate) = (0.5, 1.0)
        for step in 0..<80 {
            if case .rate(let next)? = governor.step(drift: drift, now: Double(step) * 0.2, base: 1.003) { rate = next }
            drift += (rate - 1.003) * 0.2
        }
        #expect(abs(drift) <= VideoGovernor.locked)
    }

    @Test func theServersAnswerIsRead() throws {
        let ready = #"{"status":"ready","revision":1798791617358,"settled":true,"video":{"id":"TAqZb52sgpU","title":"Man in the Box","channel":"Alice","seconds":288.0,"segments":[{"start":0.0,"offset":1.5,"rate":1.0}]}}"#
        let answer = try JSONDecoder().decode(ServerVideoAnswer.self, from: Data(ready.utf8))
        #expect(answer.status == .ready)
        #expect(answer.video?.timeline.videoTime(at: 10) == 11.5)
        let none = try JSONDecoder().decode(ServerVideoAnswer.self, from: Data(#"{"status":"none","revision":2,"settled":true,"reason":"Nothing."}"#.utf8))
        #expect(none.status == .none)
        #expect(none.video == nil)
    }
}
#endif
