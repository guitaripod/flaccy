import Foundation
import Testing
@testable import FlaccyCore

struct WristRemoteTests {

    private let mac = WristRemote.Device(
        id: "mac", name: "MacBook", kind: .mac, hasMusic: true, isPlaying: true, title: "Song", artist: "Artist",
        positionMs: 10_000, durationMs: 60_000, volume: 0.5
    )

    @Test func requestsAndStatesSurviveTheTripBetweenTheDevices() throws {
        let actions: [WristRemote.Action] = [
            .look, .play, .pause, .next, .previous, .seek(ms: 4_000), .volume(0.25), .move(to: "phone"),
        ]
        for action in actions {
            let request = WristRemote.Request(action, device: "mac")
            #expect(WristRemote.decode(WristRemote.Request.self, from: WristRemote.encode(request)) == request)
        }
        let state = WristRemote.State(devices: [mac], problem: .didNotMove)
        #expect(WristRemote.decode(WristRemote.State.self, from: WristRemote.encode(state)) == state)
        #expect(WristRemote.decode(WristRemote.State.self, from: nil) == nil)
        #expect(WristRemote.decode(WristRemote.State.self, from: "words") == nil)
    }

    @Test func wordsFromANewerPhoneAreTakenForWhatTheyAreClosestTo() {
        let state = Data(#"{"devices":[],"problem":"eclipse"}"#.utf8)
        #expect(WristRemote.decode(WristRemote.State.self, from: state)?.problem == .failed)
        var toaster = mac
        toaster.kindWord = "toaster"
        #expect(toaster.kind == .other)
    }

    @Test func aPlayingSongMovesOnAndNeverPassesItsEnd() {
        #expect(mac.position(after: 5_000) == 15_000)
        #expect(mac.position(after: -5_000) == 10_000)
        #expect(mac.position(after: 90_000) == 60_000)
        #expect(mac.expecting(.pause).position(after: 5_000) == 10_000)
    }

    @Test func aPressShowsAtOnce() {
        let state = WristRemote.State(devices: [mac, WristRemote.Device(id: "pad", name: "iPad", kind: .ipad)])
        #expect(state.expecting(.pause, of: "mac")["mac"]?.isPlaying == false)
        #expect(state.expecting(.next, of: "mac")["mac"]?.positionMs == 0)
        #expect(state.expecting(.seek(ms: 42_000), of: "mac")["mac"]?.positionMs == 42_000)
        #expect(state.expecting(.volume(1.4), of: "mac")["mac"]?.volume == 1)
        #expect(state.expecting(.volume(0.4), of: "pad")["pad"]?.volume == nil)
        #expect(state.expecting(.play, of: "pad")["pad"]?.isPlaying == false)
        #expect(state.expecting(.pause, of: "mac")["pad"] == state["pad"])
    }

    @Test func aChannelLetGoOnPurposeKeepsOnlyTheControlledDevice() {
        var roster = PlayOn.Roster()
        for id in ["mac", "pad"] {
            let frame: PlayOnJSON = .object([
                "t": .string("presence"), "device": .string(id), "state": .string("playing"), "at": .int(5_000),
            ])
            if let presence = PlayOn.Presence(frame: frame) { roster.apply(presence, receivedMs: 1_000) }
        }
        #expect(roster.ordered.count == 2)
        roster.keep(only: "mac")
        #expect(roster.ordered.map(\.id) == ["mac"])
        #expect(roster.clock.serverNow(localMs: 1_000) == 5_000)
    }
}
