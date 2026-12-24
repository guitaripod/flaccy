import Testing
@testable import FlaccyCore

struct PlayOnVolumeGlideTests {

    @Test func movesEvenlyAndEndsExactlyWhereItWasSent() {
        for (start, end) in [(Float(1), Float(0.3)), (0, 1), (0.4, 0.4)] {
            var before = PlayOnVolumeGlide.level(from: start, to: end, step: 0)
            #expect(before == start)
            for step in 1...PlayOnVolumeGlide.steps {
                let now = PlayOnVolumeGlide.level(from: start, to: end, step: step)
                #expect(abs(now - before) <= abs(end - start) / Float(PlayOnVolumeGlide.steps) + 1e-5)
                before = now
            }
            #expect(before == end)
        }
        #expect(PlayOnVolumeGlide.level(from: 1, to: 0.3, step: PlayOnVolumeGlide.steps + 5) == 0.3)
    }

    @Test func isOverBeforeTheNextLevelCanArrive() {
        #expect(PlayOnVolumeGlide.stepLength * PlayOnVolumeGlide.steps < .milliseconds(250))
    }
}
