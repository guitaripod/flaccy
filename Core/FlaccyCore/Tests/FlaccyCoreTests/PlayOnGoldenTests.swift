import FlaccyCore
import Foundation
import XCTest

/// Replays `Fixtures/play-on-golden.json`, which the Rust client writes from its own Play On model
/// (`FLACCY_WRITE_PLAY_ON_GOLDEN=1 cargo test -p flaccy-shared play_on`), so both clients read frames, write commands, cut
/// queues, keep time and order devices alike.
final class PlayOnGoldenTests: XCTestCase {

    private static let golden: PlayOnJSON = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/play-on-golden.json")
        guard let data = try? Data(contentsOf: url), let json = PlayOnJSON.parse(data) else {
            fatalError("play-on-golden.json could not be read")
        }
        return json
    }()

    private func cases(_ key: String) -> [PlayOnJSON] {
        let found = Self.golden[key].array ?? []
        XCTAssertFalse(found.isEmpty, "\(key) has cases")
        return found
    }

    private func describe(_ presence: PlayOn.Presence) -> PlayOnJSON {
        .object([
            "device": .string(presence.device), "state": .string(presence.state.rawValue), "song": presence.song?.json ?? .null,
            "positionMs": .int(presence.positionMs), "at": .int(presence.at), "now": presence.now?.json ?? .null,
        ])
    }

    func testPresenceFramesReadTheSame() {
        for (index, item) in cases("presences").enumerated() {
            let parsed = PlayOn.Presence(frame: item["frame"]).map(describe) ?? .null
            XCTAssertEqual(parsed, item["parsed"], "presence case \(index): \(item["frame"].text)")
        }
    }

    func testOutgoingPresenceIsWrittenTheSame() {
        for item in cases("outgoing") {
            let frame = item["frame"]
            let now = PlayOn.Now(json: frame["now"])
            XCTAssertNotNil(now, item["label"].string ?? "")
            let state = PlayOn.State(word: frame["state"].string ?? "")
            var unfitted = now ?? PlayOn.Now()
            if item["label"].string == "long queue" { unfitted.next = (0..<30).map { Self.song($0) } }
            let written = PlayOn.presenceFrame(
                state: state, song: PlayOnSong(json: frame["ref"]), positionMs: frame["positionMs"].int ?? 0, now: unfitted
            )
            XCTAssertEqual(written, frame, item["label"].string ?? "")
            XCTAssertEqual(Int64(written["now"]["next"].array?.count ?? 0), item["nextKept"].int, item["label"].string ?? "")
        }
    }

    private static func song(_ n: Int) -> PlayOnSong {
        PlayOnSong(
            songKey: String(format: "%032x", n), title: "Song \(n)", artist: "Meridian Wolde", album: "Parallax Hours",
            durationMs: 180_000 + Int64(n) * 1000, albumKey: "parallax hours",
            relPath: "Meridian Wolde/Parallax Hours/\(String(format: "%02d", n)) Song \(n).flac"
        )
    }

    func testCommandsReadAndWriteTheSame() {
        for item in cases("commands") {
            let name = item["name"].string ?? ""
            let command = PlayOn.Command(name: name, args: item["args"])
            guard item["valid"].bool == true else {
                XCTAssertNil(command, "\(name) \(item["args"].text) is refused")
                continue
            }
            guard let command else {
                XCTFail("\(name) \(item["args"].text) reads")
                continue
            }
            XCTAssertEqual(command.name, name)
            let expected = item["normalized"] == .null ? item["args"] : item["normalized"]
            XCTAssertEqual(command.args, expected, "\(name) writes the same arguments")
            XCTAssertEqual(command.isControl, item["control"].bool, name)
            let received = PlayOn.Received(frame: .object([
                "t": .string("command"), "id": .string("i"), "from": .string("f"), "name": .string(name), "args": item["args"],
                "sentAt": .int(7),
            ]))
            XCTAssertEqual(received?.command, command, "\(name) arrives as a command frame")
        }
    }

    func testSongWeightsAgree() {
        for item in cases("weights") {
            let song = PlayOnSong(json: item["song"])
            XCTAssertEqual(song.map { Int64($0.weight) }, item["weight"].int, item["song"].text)
        }
    }

    func testQueuesAreCutAtTheSameSongs() {
        for item in cases("windows") {
            let weights = (item["weights"].array ?? []).compactMap(\.int).map(Int.init)
            let index = Int(item["index"].int ?? 0)
            let budget = Int(item["budget"].int ?? 0)
            let first = PlayOnWindow.firstWindow(weights: weights, index: index, budget: budget)
            XCTAssertEqual([Int64(first.lowerBound), Int64(first.upperBound)], item["first"].array?.compactMap(\.int), item["label"].string ?? "")
            let rest = PlayOnWindow.chunks(weights: weights, from: first.upperBound, budget: budget)
            let expected = (item["chunks"].array ?? []).map { $0.array?.compactMap(\.int) ?? [] }
            XCTAssertEqual(rest.map { [Int64($0.lowerBound), Int64($0.upperBound)] }, expected, item["label"].string ?? "")
        }
    }

    func testPositionsMoveOnTheSame() {
        for item in cases("positions") {
            var now: PlayOn.Now?
            if let duration = item["nowDurationMs"].int {
                now = PlayOn.Now()
                now?.durationMs = duration
            }
            let device = PlayOn.Device(
                id: "d", state: PlayOn.State(word: item["state"].string ?? ""),
                song: PlayOnSong(songKey: "k", durationMs: item["songDurationMs"].int ?? 0),
                positionMs: item["positionMs"].int ?? 0, at: item["at"].int ?? 0, now: now
            )
            XCTAssertEqual(device.position(atServer: item["serverNow"].int ?? 0), item["position"].int, item["label"].string ?? "")
        }
    }

    func testTheServerClockIsReadTheSame() {
        for item in cases("clocks") {
            var clock = PlayOn.Clock()
            for sample in item["samples"].array ?? [] {
                clock.observe(at: sample.array?[0].int ?? 0, receivedMs: sample.array?[1].int ?? 0)
            }
            XCTAssertEqual(clock.serverNow(localMs: item["localNow"].int ?? 0), item["serverNow"].int, item["label"].string ?? "")
        }
    }

    func testTheRosterOrdersDevicesTheSame() {
        for item in cases("rosters") {
            var roster = PlayOn.Roster()
            let steps = item["steps"].array ?? []
            let changed = item["changed"].array ?? []
            let orders = item["orders"].array ?? []
            for (index, step) in steps.enumerated() {
                guard let presence = PlayOn.Presence(frame: step["frame"]) else {
                    XCTFail("step \(index) is a presence frame")
                    continue
                }
                XCTAssertEqual(roster.apply(presence, receivedMs: step["receivedMs"].int ?? 0), changed[index].bool, "step \(index)")
                XCTAssertEqual(roster.ordered.map(\.id), orders[index].array?.compactMap(\.string), "order after step \(index)")
            }
        }
    }

    func testTheListOffersTheSame() {
        for item in cases("boards") {
            let devices = ["a", "b"].map {
                PlayOn.Device(id: $0, state: PlayOn.State(word: item[$0].string ?? ""), song: nil, positionMs: 0, at: 0, now: nil)
            }
            let board = PlayOn.Board(devices: devices, own: PlayOn.State(word: item["own"].string ?? ""), target: item["target"].string)
            XCTAssertEqual(board.lead.rawValue, item["lead"].string, item.text)
            XCTAssertEqual(board.places, item["places"].array?.map(\.string), item.text)
            XCTAssertEqual(board.elsewhere, item["elsewhere"].array?.compactMap(\.string), item.text)
        }
    }

    func testAMovedQueueStartsAtTheSameSong() {
        for item in cases("starts") {
            let found = item["found"].array?.compactMap(\.bool) ?? []
            let start = PlayOnWindow.startIndex(found: found, index: Int(item["index"].int ?? 0))
            XCTAssertEqual(start.map(Int64.init), item["start"].int, item.text)
        }
    }
}
