use crate::history_sync::group_thousands;
use flaccy_shared::behind_the_song::{Card, CreditRole, CreditValue};
use flaccy_shared::song_listening::Standing;

pub const SECTION_TITLE: &str = "Behind the Song";

/// The heading over each card, word for word the Apple clients'.
pub fn title(card: Card) -> &'static str {
    match card {
        Card::Lyrics => "Lyrics",
        Card::You => "You and This Song",
        Card::Sound => "Signal Path",
        Card::Artist => "About the Artist",
        Card::Credits => "Credits",
        Card::UpNext => "Up Next",
    }
}

pub fn icon(card: Card) -> &'static str {
    match card {
        Card::Lyrics => "flaccy-lyrics-symbolic",
        Card::You => "flaccy-heart-symbolic",
        Card::Sound => "flaccy-sound-symbolic",
        Card::Artist => "flaccy-artists-symbolic",
        Card::Credits => "flaccy-info-symbolic",
        Card::UpNext => "flaccy-queue-symbolic",
    }
}

pub fn plays(plays: i64) -> String {
    match plays {
        1 => "1 play".to_string(),
        plays => format!("{} plays", group_thousands(plays.max(0))),
    }
}

/// The You card's big line about the person and the song.
pub fn headline(standing: Standing, artist: &str) -> String {
    match standing {
        Standing::FirstListen => "Your first listen".to_string(),
        Standing::MostPlayed { .. } => "Your most played song".to_string(),
        Standing::Ranked { rank, .. } => format!("Your #{rank} most played song"),
        Standing::ArtistFavorite { .. } => format!("Your favorite by {artist}"),
        Standing::Played { plays: count } => plays(count),
    }
}

pub const FIRST_LISTEN_DETAIL: &str = "Flaccy counts every play from here on, even offline.";

/// How long the plays add up to: hours and minutes past an hour, else minutes.
pub fn listened(seconds: i64) -> String {
    let hours = seconds / 3600;
    let minutes = (seconds % 3600) / 60;
    match (hours, minutes) {
        (0, minutes) => format!("{} min", minutes.max(1)),
        (hours, 0) => format!("{} hr", group_thousands(hours)),
        (hours, minutes) => format!("{} hr {minutes} min", group_thousands(hours)),
    }
}

/// "12 plays · 48 min listened", or the plays alone under a minute; the time
/// alone when the headline already is the count, and what Flaccy does from
/// here on for a song never played before.
pub fn tally(standing: Standing, count: i64, seconds: i64) -> Option<String> {
    if count <= 0 {
        return Some(FIRST_LISTEN_DETAIL.to_string());
    }
    let time = (seconds >= 60).then(|| format!("{} listened", listened(seconds)));
    if let Standing::Played { .. } = standing {
        return time;
    }
    Some(match time {
        Some(time) => format!("{} \u{00B7} {time}", plays(count)),
        None => plays(count),
    })
}

pub fn first_played(unix: i64) -> String {
    let date = chrono::DateTime::from_timestamp(unix, 0)
        .map(|date| {
            date.with_timezone(&chrono::Local)
                .format("%B %-d, %Y")
                .to_string()
        })
        .unwrap_or_default();
    format!("First played {date}")
}

pub fn last_played(unix: i64, now: i64) -> String {
    format!(
        "Last played {}",
        crate::history_sync::relative_time(unix, now)
    )
}

pub fn peak_year(year: i32) -> String {
    format!("Played most in {year}")
}

pub fn artist_standing(plays_count: i64, rank: Option<usize>) -> Option<String> {
    if plays_count <= 0 {
        return None;
    }
    Some(match rank {
        Some(1) => "Your most played artist".to_string(),
        Some(rank) if rank <= flaccy_shared::artist::listening::NAMED_RANK_LIMIT => {
            format!("Your #{rank} most played artist")
        }
        _ => plays(plays_count),
    })
}

pub fn artist_library(songs: usize, albums: usize, since: Option<i32>) -> Option<String> {
    let mut parts = Vec::new();
    match songs {
        0 => {}
        1 => parts.push("1 song".to_string()),
        songs => parts.push(format!("{} songs", group_thousands(songs as i64))),
    }
    match albums {
        0 => {}
        1 => parts.push("1 album".to_string()),
        albums => parts.push(format!("{albums} albums")),
    }
    if let Some(year) = since {
        parts.push(format!("Since {year}"));
    }
    (!parts.is_empty()).then(|| parts.join(" \u{00B7} "))
}

pub fn more_in_queue(count: usize) -> String {
    format!("{} more in the queue", group_thousands(count as i64))
}

pub fn role(role: CreditRole) -> &'static str {
    match role {
        CreditRole::Performer => "Performed by",
        CreditRole::AlbumArtist => "Album Artist",
        CreditRole::Album => "Album",
        CreditRole::Track => "Track",
        CreditRole::Disc => "Disc",
        CreditRole::Released => "Released",
        CreditRole::Genre => "Genre",
        CreditRole::File => "File",
        CreditRole::Size => "Size",
        CreditRole::Length => "Length",
        CreditRole::Source => "Plays From",
    }
}

pub fn value(value: &CreditValue) -> String {
    match value {
        CreditValue::Text(text) => text.clone(),
        CreditValue::Position {
            number,
            of: Some(total),
        } => format!("{number} of {total}"),
        CreditValue::Position { number, of: None } => number.to_string(),
        CreditValue::Year(year) => year.to_string(),
        CreditValue::File {
            codec,
            bit_depth,
            sample_rate,
            channels,
        } => {
            let mut parts = vec![codec.clone()];
            if let Some(bits) = bit_depth {
                parts.push(format!("{bits}-bit"));
            }
            if let Some(rate) = sample_rate {
                parts.push(kilohertz(*rate));
            }
            if let Some(channels) = channels {
                parts.push(channel_name(*channels));
            }
            parts.join(" \u{00B7} ")
        }
        CreditValue::Bytes(bytes) => {
            crate::ui::prefs_sound::format_decimal_bytes((*bytes).max(0) as u64)
        }
        CreditValue::Seconds(seconds) => length(*seconds),
    }
}

/// "3:07" under an hour, "1:02:07" past one.
pub fn length(seconds: i64) -> String {
    let seconds = seconds.max(0);
    match seconds / 3600 {
        0 => format!("{}:{:02}", seconds / 60, seconds % 60),
        hours => format!("{hours}:{:02}:{:02}", (seconds % 3600) / 60, seconds % 60),
    }
}

/// "44.1 kHz", "96 kHz": a decimal only when the rate has one, and a
/// no-break space so a narrow card never parts the number from its unit.
pub fn kilohertz(hertz: i64) -> String {
    let value = flaccy_shared::behind_the_song::kilohertz(hertz);
    if value.fract() == 0.0 {
        format!("{value:.0}\u{a0}kHz")
    } else {
        format!("{value:.1}\u{a0}kHz")
    }
}

pub fn channel_name(channels: i64) -> String {
    match channels {
        1 => "Mono".to_string(),
        2 => "Stereo".to_string(),
        channels => format!("{channels} channels"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn headlines_name_the_standing_the_way_the_apple_clients_do() {
        assert_eq!(
            headline(Standing::FirstListen, "Sigur Rós"),
            "Your first listen"
        );
        assert_eq!(
            headline(Standing::MostPlayed { plays: 40 }, "Sigur Rós"),
            "Your most played song"
        );
        assert_eq!(
            headline(Standing::Ranked { rank: 7, plays: 9 }, "Sigur Rós"),
            "Your #7 most played song"
        );
        assert_eq!(
            headline(Standing::ArtistFavorite { plays: 3 }, "Sigur Rós"),
            "Your favorite by Sigur Rós"
        );
        assert_eq!(
            headline(Standing::Played { plays: 1 }, "Sigur Rós"),
            "1 play"
        );
        assert_eq!(
            headline(Standing::Played { plays: 1200 }, "Sigur Rós"),
            "1,200 plays"
        );
    }

    #[test]
    fn the_tally_reads_plays_then_time_listened() {
        let ranked = Standing::Ranked { rank: 3, plays: 12 };
        assert_eq!(
            tally(Standing::FirstListen, 0, 0).as_deref(),
            Some(FIRST_LISTEN_DETAIL)
        );
        assert_eq!(tally(ranked, 1, 30).as_deref(), Some("1 play"));
        assert_eq!(
            tally(ranked, 12, 48 * 60).as_deref(),
            Some("12 plays · 48 min listened")
        );
        assert_eq!(
            tally(ranked, 90, 4 * 3600 + 12 * 60).as_deref(),
            Some("90 plays · 4 hr 12 min listened")
        );
    }

    #[test]
    fn the_tally_leaves_the_count_to_a_headline_that_is_the_count() {
        let played = Standing::Played { plays: 14 };
        assert_eq!(
            tally(played, 14, 76 * 60).as_deref(),
            Some("1 hr 16 min listened")
        );
        assert_eq!(tally(played, 14, 40), None);
        assert_eq!(listened(7200), "2 hr");
    }

    #[test]
    fn credit_values_read_as_on_the_apple_clients() {
        assert_eq!(
            value(&CreditValue::Position {
                number: 3,
                of: Some(12)
            }),
            "3 of 12"
        );
        assert_eq!(
            value(&CreditValue::Position {
                number: 3,
                of: None
            }),
            "3"
        );
        assert_eq!(
            value(&CreditValue::File {
                codec: "FLAC".into(),
                bit_depth: Some(24),
                sample_rate: Some(96_000),
                channels: Some(2),
            }),
            "FLAC · 24-bit · 96\u{a0}kHz · Stereo"
        );
        assert_eq!(kilohertz(44_100), "44.1\u{a0}kHz");
        assert_eq!(channel_name(6), "6 channels");
        assert_eq!(length(187), "3:07");
        assert_eq!(length(3727), "1:02:07");
    }

    #[test]
    fn the_artist_lines_name_rank_and_library() {
        assert_eq!(artist_standing(0, None), None);
        assert_eq!(
            artist_standing(80, Some(1)).as_deref(),
            Some("Your most played artist")
        );
        assert_eq!(
            artist_standing(80, Some(4)).as_deref(),
            Some("Your #4 most played artist")
        );
        assert_eq!(artist_standing(3, Some(400)).as_deref(), Some("3 plays"));
        assert_eq!(
            artist_library(1, 1, Some(2011)).as_deref(),
            Some("1 song · 1 album · Since 2011")
        );
        assert_eq!(artist_library(0, 0, None), None);
    }
}
