//! The cases both halves of Play On replay: Rust writes them to `play-on-golden.json` and checks the stored copy is current, and
//! the Swift tests read the same file.

use std::path::PathBuf;

use serde_json::{json, Value};

use super::board::Board;
use super::command::{Ack, Command, Load, Place, SleepRequest};
use super::presence::{presence_frame, Context, Kind, Now, Presence, Repeat, Sleep, State, NEXT_LIMIT};
use super::roster::{Clock, Device, Roster};
use super::song::Song;
use super::window::{chunks, first_window, start_index, LOAD_BUDGET};

fn song(n: usize) -> Song {
    Song {
        song_key: format!("{n:032x}"),
        title: format!("Song {n}"),
        artist: "Meridian Wolde".into(),
        album: "Parallax Hours".into(),
        duration_ms: 180_000 + n as i64 * 1000,
        mbid: None,
        album_key: Some("parallax hours".into()),
        rel_path: Some(format!("Meridian Wolde/Parallax Hours/{n:02} Song {n}.flac")),
    }
}

fn odd_song() -> Song {
    Song {
        song_key: "k\"ey".into(),
        title: "Tab\there \"quoted\" \\ back".into(),
        artist: "Björk".into(),
        album: "日本語のアルバム".into(),
        duration_ms: 0,
        mbid: Some("0f3e1c2a-9b2d-4f7e-8a51-3c1d2e4f5a6b".into()),
        album_key: None,
        rel_path: None,
    }
}

fn full_now() -> Now {
    Now {
        name: "Marcus's iPhone".into(),
        kind: Some(Kind::Iphone),
        duration_ms: 241_000,
        volume: Some(0.8),
        shuffle: true,
        repeat: Repeat::All,
        queue_id: "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b".into(),
        rev: 3,
        index: 12,
        count: 40,
        next: (13..16).map(song).collect(),
        context: Some(Context { kind: "album".into(), title: "Parallax Hours".into() }),
        format: Some("FLAC · 24/96".into()),
        sleep: Some(Sleep::EndsAt(1_766_160_000_000)),
        caps: vec!["volume".into(), "queue".into(), "sleep".into()],
    }
}

fn describe_presence(presence: &Presence) -> Value {
    json!({
        "device": presence.device,
        "state": presence.state.word(),
        "song": presence.song.as_ref().map(Song::to_value).unwrap_or(Value::Null),
        "positionMs": presence.position_ms,
        "at": presence.at,
        "now": presence.now.as_ref().map(Now::to_value).unwrap_or(Value::Null),
    })
}

fn presences() -> Value {
    let frames = vec![
        json!({ "t": "presence", "device": "d1", "state": "playing", "ref": song(1).to_value(), "positionMs": 61_000, "at": 1_766_000_000_000_i64, "now": full_now().to_value() }),
        json!({ "t": "presence", "device": "d2", "state": "paused", "ref": odd_song().to_value(), "positionMs": 5, "at": 1_766_000_000_100_i64 }),
        json!({ "t": "presence", "device": "d3", "state": "idle", "ref": null, "positionMs": null, "at": 1 }),
        json!({ "t": "presence", "device": "d4", "state": "offline", "ref": null, "positionMs": 0, "at": 2 }),
        json!({ "t": "presence", "device": "d5", "state": "dancing", "ref": { "title": "no key" }, "positionMs": -40, "at": 3,
                "now": { "v": 9, "kind": "toaster", "volume": 7.5, "repeat": "sometimes", "index": -2, "next": [{ "title": "no key" }, song(2).to_value()], "sleep": { "endOfSong": true }, "caps": ["volume", 4] } }),
        json!({ "t": "presence", "device": "d6", "state": "playing", "now": "scalar" }),
    ];
    let mut cases: Vec<Value> = frames
        .into_iter()
        .map(|frame| {
            let parsed = Presence::from_frame(&frame).map(|presence| describe_presence(&presence)).unwrap_or(Value::Null);
            json!({ "frame": frame, "parsed": parsed })
        })
        .collect();
    for frame in [json!({ "t": "presence", "state": "playing" }), json!({ "t": "poke", "head": 3 })] {
        cases.push(json!({ "frame": frame, "parsed": Value::Null }));
    }
    Value::Array(cases)
}

fn outgoing() -> Value {
    let mut long_next = full_now();
    long_next.next = (0..30).map(song).collect();
    let mut heavy = full_now();
    heavy.next = (0..20)
        .map(|n| Song { title: "x".repeat(900), ..song(n) })
        .collect();
    let cases = vec![
        ("playing", presence_frame(State::Playing, Some(&song(1)), 61_000, &full_now())),
        ("long queue", presence_frame(State::Paused, Some(&song(1)), -5, &long_next)),
        ("heavy titles", presence_frame(State::Playing, Some(&song(1)), 0, &heavy)),
        ("idle", presence_frame(State::Idle, None, 0, &Now { name: "Arch".into(), kind: Some(Kind::Linux), ..Now::default() })),
    ];
    Value::Array(
        cases
            .into_iter()
            .map(|(label, frame)| {
                let kept = frame["now"]["next"].as_array().map(Vec::len).unwrap_or(0);
                json!({ "label": label, "frame": frame, "nextKept": kept })
            })
            .collect(),
    )
}

fn commands() -> Value {
    let load = Load {
        transfer: "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b".into(),
        songs: vec![song(1), odd_song()],
        index: 1,
        position_ms: 12_345,
        play: false,
        shuffle: true,
        repeat: Repeat::One,
        context: Some(Context { kind: "playlist".into(), title: "Road Trip".into() }),
        more: true,
    };
    let valid = vec![
        Command::Refresh,
        Command::Play,
        Command::Pause,
        Command::Next,
        Command::Previous,
        Command::Seek { ms: 90_000 },
        Command::Skip { ms: -15_000 },
        Command::Volume { value: 0.3337 },
        Command::Shuffle { on: true },
        Command::Repeat { mode: Repeat::All },
        Command::Jump { index: 4, queue_id: "q".into() },
        Command::Remove { index: 2, queue_id: "q".into() },
        Command::Move { from: 1, to: 5, queue_id: "q".into() },
        Command::ClearUpNext,
        Command::Enqueue { songs: vec![song(3)], place: Place::Next },
        Command::Enqueue { songs: vec![song(4), song(5)], place: Place::Last },
        Command::Load(load),
        Command::Extend { transfer: "t".into(), songs: vec![song(6)], more: false },
        Command::Handoff { to: "d2".into() },
        Command::Sleep(SleepRequest::Minutes(30)),
        Command::Sleep(SleepRequest::EndOfSong),
        Command::Sleep(SleepRequest::Cancel),
        Command::Ack(Ack { transfer: "t".into(), ok: true, reason: None, missing: 2 }),
        Command::Ack(Ack { transfer: "t".into(), ok: false, reason: Some("none".into()), missing: 0 }),
    ];
    let mut cases: Vec<Value> = valid
        .iter()
        .map(|command| {
            let reparsed = Command::parse(command.name(), &command.args()).expect("a command reads back");
            assert_eq!(&reparsed.args(), &command.args(), "{} reads back the same", command.name());
            json!({ "name": command.name(), "args": command.args(), "valid": true, "control": command.is_control() })
        })
        .collect();
    let loose = vec![
        ("playon.volume", json!({ "value": 4 }), json!({ "value": 1.0 })),
        ("playon.seek", json!({ "ms": -9 }), json!({ "ms": 0 })),
        ("playon.load", json!({ "transfer": "t", "refs": [song(1).to_value(), { "title": "no key" }] }), Command::Load(Load {
            transfer: "t".into(), songs: vec![song(1)], index: 0, position_ms: 0, play: true, shuffle: false, repeat: Repeat::Off, context: None, more: false,
        }).args()),
    ];
    for (name, args, normalized) in loose {
        let parsed = Command::parse(name, &args).expect("loose arguments still read");
        assert_eq!(parsed.args(), normalized, "{name} normalizes");
        cases.push(json!({ "name": name, "args": args, "valid": true, "normalized": normalized, "control": parsed.is_control() }));
    }
    let invalid = vec![
        ("playon.seek", json!({})),
        ("playon.volume", json!({ "value": "loud" })),
        ("playon.repeat", json!({ "mode": "twice" })),
        ("playon.jump", json!({ "index": 1 })),
        ("playon.enqueue", json!({ "refs": [], "place": "next" })),
        ("playon.enqueue", json!({ "refs": [song(1).to_value()], "place": "middle" })),
        ("playon.load", json!({ "refs": [song(1).to_value()] })),
        ("playon.handoff", json!({ "to": "" })),
        ("playon.sleep", json!({ "minutes": 0 })),
        ("playon.ack", json!({ "transfer": "t" })),
        ("playon.dance", json!({})),
        ("somethingElse", json!({})),
    ];
    for (name, args) in invalid {
        assert!(Command::parse(name, &args).is_none(), "{name} {args} is refused");
        cases.push(json!({ "name": name, "args": args, "valid": false }));
    }
    Value::Array(cases)
}

fn weights() -> Value {
    Value::Array(
        [song(1), song(42), odd_song(), Song { song_key: "k".into(), ..Song::default() }]
            .iter()
            .map(|song| {
                let encoded = serde_json::to_vec(&song.to_value()).unwrap().len();
                assert!(song.weight() >= encoded, "a weight never undercounts the JSON");
                json!({ "song": song.to_value(), "weight": song.weight() })
            })
            .collect(),
    )
}

fn windows() -> Value {
    let uniform: Vec<usize> = vec![300; 1000];
    let mixed: Vec<usize> = (0..400).map(|n| 150 + (n * 37) % 900).collect();
    let cases: Vec<(&str, Vec<usize>, usize, usize)> = vec![
        ("empty", vec![], 0, LOAD_BUDGET),
        ("single", vec![200], 0, LOAD_BUDGET),
        ("start of a long queue", uniform.clone(), 0, LOAD_BUDGET),
        ("middle of a long queue", uniform.clone(), 500, LOAD_BUDGET),
        ("near the end", uniform.clone(), 995, LOAD_BUDGET),
        ("index past the end", vec![100, 100, 100], 9, LOAD_BUDGET),
        ("mixed sizes", mixed, 200, LOAD_BUDGET),
        ("tight budget keeps the current song", vec![500, 500, 500, 500], 2, 600),
        ("a song bigger than the budget", vec![100, 9000, 100], 1, 1000),
    ];
    Value::Array(
        cases
            .into_iter()
            .map(|(label, weights, index, budget)| {
                let first = first_window(&weights, index, budget);
                let rest = chunks(&weights, first.end, budget);
                json!({
                    "label": label,
                    "weights": weights,
                    "index": index,
                    "budget": budget,
                    "first": [first.start, first.end],
                    "chunks": rest.iter().map(|range| json!([range.start, range.end])).collect::<Vec<_>>(),
                })
            })
            .collect(),
    )
}

fn positions() -> Value {
    let base = |state: State, position: i64, duration: i64, now: Option<Now>| Device {
        id: "d".into(),
        state,
        song: Some(Song { duration_ms: duration, ..song(1) }),
        position_ms: position,
        at: 1_000_000,
        now,
    };
    let cases = vec![
        ("playing moves on", base(State::Playing, 60_000, 240_000, None), 1_004_500),
        ("paused stays", base(State::Paused, 60_000, 240_000, None), 1_090_000),
        ("never past the end", base(State::Playing, 239_000, 240_000, None), 1_010_000),
        ("a clock behind the frame does not go back", base(State::Playing, 60_000, 240_000, None), 990_000),
        ("now's duration wins", base(State::Playing, 60_000, 240_000, Some(Now { duration_ms: 61_000, ..Now::default() })), 1_010_000),
        ("no duration known", base(State::Playing, 60_000, 0, None), 1_010_000),
    ];
    Value::Array(
        cases
            .into_iter()
            .map(|(label, device, server_now)| {
                json!({
                    "label": label,
                    "state": device.state.word(),
                    "positionMs": device.position_ms,
                    "at": device.at,
                    "songDurationMs": device.song.as_ref().map(|song| song.duration_ms).unwrap_or(0),
                    "nowDurationMs": device.now.as_ref().map(|now| now.duration_ms),
                    "serverNow": server_now,
                    "position": device.position_at(server_now),
                })
            })
            .collect(),
    )
}

/// A clock case: its label, the server and local times of the samples it took, and the local time it is read at.
type ClockCase = (&'static str, Vec<(i64, i64)>, i64);

fn clocks() -> Value {
    let cases: Vec<ClockCase> = vec![
        ("no samples", vec![], 5_000),
        ("one sample", vec![(10_000, 4_000)], 5_000),
        ("replayed frames are older, the freshest wins", vec![(2_000, 4_000), (9_500, 4_100), (9_900, 4_200)], 5_000),
        ("unstamped frames are ignored", vec![(0, 4_000), (-5, 4_000)], 5_000),
    ];
    Value::Array(
        cases
            .into_iter()
            .map(|(label, samples, local)| {
                let mut clock = Clock::default();
                for (at, received) in &samples {
                    clock.observe(*at, *received);
                }
                json!({ "label": label, "samples": samples, "localNow": local, "serverNow": clock.server_now(local) })
            })
            .collect(),
    )
}

fn rosters() -> Value {
    let named = |device: &str, state: &str, name: &str, at: i64| {
        json!({ "t": "presence", "device": device, "state": state, "ref": null, "positionMs": 0, "at": at,
                "now": Now { name: name.into(), kind: Some(Kind::Mac), ..Now::default() }.to_value() })
    };
    let steps = vec![
        (named("b", "idle", "Studio", 10), 10),
        (named("a", "paused", "kitchen", 11), 11),
        (named("c", "playing", "Arch", 12), 12),
        (named("d", "playing", "arch", 13), 13),
        (named("e", "idle", "Studio", 14), 14),
        (named("b", "paused", "Studio", 5), 20),
        (named("a", "offline", "", 30), 30),
        (named("z", "offline", "", 31), 31),
        (json!({ "t": "presence", "device": "f", "state": "playing", "at": 40 }), 40),
    ];
    let mut roster = Roster::default();
    let mut changed = Vec::new();
    let mut orders = Vec::new();
    for (frame, received) in &steps {
        let presence = Presence::from_frame(frame).expect("a presence frame");
        changed.push(roster.apply(presence, *received));
        orders.push(roster.ordered().iter().map(|device| device.id.clone()).collect::<Vec<_>>());
    }
    json!([{
        "steps": steps.iter().map(|(frame, received)| json!({ "frame": frame, "receivedMs": received })).collect::<Vec<_>>(),
        "changed": changed,
        "orders": orders,
    }])
}

fn boards() -> Value {
    let states = [State::Playing, State::Paused, State::Idle, State::Offline];
    let named = |id: &str, state| Device { id: id.to_owned(), state, song: None, position_ms: 0, at: 0, now: None };
    let mut cases = Vec::new();
    for own in [State::Playing, State::Idle] {
        for first in states {
            for second in [State::Paused, State::Idle] {
                for target in [None, Some("a"), Some("gone")] {
                    let (first, second) = (named("a", first), named("b", second));
                    let board = Board::of(&[&first, &second], own, target);
                    cases.push(json!({
                        "own": own.word(), "target": target, "a": first.state.word(), "b": second.state.word(),
                        "lead": board.lead.word(), "places": board.places, "elsewhere": board.elsewhere,
                    }));
                }
            }
        }
    }
    Value::Array(cases)
}

fn starts() -> Value {
    let cases: Vec<(Vec<bool>, usize)> = vec![
        (vec![true, true, true], 1),
        (vec![true, false, true], 1),
        (vec![false, false, true, true], 0),
        (vec![true, true, false, false], 3),
        (vec![false, false], 0),
        (vec![], 0),
        (vec![true], 5),
    ];
    Value::Array(
        cases
            .into_iter()
            .map(|(found, index)| json!({ "found": found, "index": index, "start": start_index(&found, index) }))
            .collect(),
    )
}

fn golden() -> String {
    let all = json!({
        "nextLimit": NEXT_LIMIT,
        "loadBudget": LOAD_BUDGET,
        "presences": presences(),
        "outgoing": outgoing(),
        "commands": commands(),
        "weights": weights(),
        "windows": windows(),
        "positions": positions(),
        "clocks": clocks(),
        "rosters": rosters(),
        "boards": boards(),
        "starts": starts(),
    });
    let mut text = serde_json::to_string_pretty(&all).expect("the golden file is plain JSON");
    text.push('\n');
    text
}

fn flaccy_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..")
}

#[test]
fn the_golden_file_is_what_rust_makes_of_every_case() {
    let path = flaccy_root().join("Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/play-on-golden.json");
    let fresh = golden();
    if std::env::var_os("FLACCY_WRITE_PLAY_ON_GOLDEN").is_some() {
        std::fs::write(&path, &fresh).expect("the golden file can be written");
    }
    let stored = std::fs::read_to_string(&path).unwrap_or_default();
    assert!(
        stored == fresh,
        "{} is out of date: run FLACCY_WRITE_PLAY_ON_GOLDEN=1 cargo test -p flaccy-shared play_on, then the Swift tests",
        path.display()
    );
}

#[test]
fn a_moved_queue_arrives_whole_and_in_order() {
    let weights: Vec<usize> = (0..5000).map(|n| song(n).weight()).collect();
    let first = first_window(&weights, 2500, LOAD_BUDGET);
    assert!(first.contains(&2500) && first.start == 2475, "25 songs of history and the current one");
    let mut covered = first.clone();
    for range in chunks(&weights, first.end, LOAD_BUDGET) {
        assert_eq!(range.start, covered.end, "chunks follow on with no gap");
        assert!(weights[range.clone()].iter().map(|w| w + 1).sum::<usize>() <= LOAD_BUDGET);
        covered.end = range.end;
    }
    assert_eq!(covered.end, 5000);
}

#[test]
fn every_frame_fits_the_server_limits() {
    let mut heavy = full_now();
    heavy.next = (0..20).map(|n| Song { title: "ü".repeat(2000), ..song(n) }).collect();
    let frame = presence_frame(State::Playing, Some(&song(1)), 0, &heavy);
    let now_bytes = serde_json::to_vec(&frame["now"]).unwrap().len();
    assert!(now_bytes <= super::presence::NOW_LIMIT_BYTES, "now is {now_bytes} bytes");
    let songs: Vec<Song> = (0..10_000).map(song).collect();
    let weights: Vec<usize> = songs.iter().map(Song::weight).collect();
    let first = first_window(&weights, 0, LOAD_BUDGET);
    let load = Command::Load(Load {
        transfer: "t".into(),
        songs: songs[first.clone()].to_vec(),
        index: 0,
        position_ms: 0,
        play: true,
        shuffle: false,
        repeat: Repeat::Off,
        context: Some(Context { kind: "album".into(), title: "x".repeat(200) }),
        more: true,
    });
    let bytes = serde_json::to_vec(&load.frame("device")).unwrap().len();
    assert!(bytes < 60 * 1024, "a load frame is {bytes} bytes");
}
