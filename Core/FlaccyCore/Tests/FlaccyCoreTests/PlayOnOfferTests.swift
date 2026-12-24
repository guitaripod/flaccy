import Testing
@testable import FlaccyCore

struct PlayOnOfferTests {

    private func device(_ id: String, _ state: PlayOn.State) -> PlayOn.Device {
        PlayOn.Device(id: id, state: state, song: nil, positionMs: 0, at: 0, now: nil)
    }

    @Test func aQuietDeviceOffersTheMusicThatPlaysElsewhere() {
        let devices = [device("mac", .playing), device("pad", .paused)]
        let offer = PlayOn.Offer()
        #expect(offer.device(among: devices, own: .idle, controls: false) == "mac")
        #expect(offer.device(among: devices, own: .paused, controls: false) == "mac")
        #expect(offer.device(among: [device("pad", .paused)], own: .idle, controls: false) == nil)
    }

    @Test func aDeviceThatPlaysOrControlsAnotherOffersNothing() {
        let devices = [device("mac", .playing)]
        let offer = PlayOn.Offer()
        #expect(offer.device(among: devices, own: .playing, controls: false) == nil)
        #expect(offer.device(among: devices, own: .idle, controls: true) == nil)
    }

    @Test func anOfferPutAwayComesBackOnlyAfterTheMusicStopped() {
        var offer = PlayOn.Offer()
        offer.decline("mac")
        let both = [device("mac", .playing), device("linux", .playing)]
        #expect(offer.device(among: both, own: .idle, controls: false) == "linux")
        offer.settle([])
        offer.settle([device("mac", .playing)])
        #expect(offer.device(among: [device("mac", .playing)], own: .idle, controls: false) == nil)
        offer.settle([device("mac", .paused)])
        #expect(offer.device(among: [device("mac", .playing)], own: .idle, controls: false) == "mac")
    }
}
