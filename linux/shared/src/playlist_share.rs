//! A playlist as something to send to someone: a readable list and an M3U
//! file, in the one wording every client uses. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Playlists/PlaylistShare.swift`.

#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub title: String,
    pub artist: String,
    pub seconds: f64,
    pub path: String,
}

pub fn text(name: &str, entries: &[Entry]) -> String {
    let mut lines = vec![name.to_owned(), summary(entries), String::new()];
    for (index, entry) in entries.iter().enumerate() {
        lines.push(format!("{}. {} — {}", index + 1, entry.title, entry.artist));
    }
    lines.join("\n")
}

pub fn summary(entries: &[Entry]) -> String {
    let songs = if entries.len() == 1 {
        "1 song".to_owned()
    } else {
        format!("{} songs", entries.len())
    };
    let seconds: f64 = entries.iter().map(|entry| entry.seconds.max(0.0)).sum();
    if seconds <= 0.0 {
        return songs;
    }
    format!("{songs} · {}", span(seconds))
}

pub fn span(seconds: f64) -> String {
    let minutes = ((seconds / 60.0).round() as i64).max(1);
    if minutes < 60 {
        return format!("{minutes} min");
    }
    format!("{} h {} min", minutes / 60, minutes % 60)
}

pub fn m3u(entries: &[Entry]) -> String {
    let mut lines = vec!["#EXTM3U".to_owned()];
    for entry in entries {
        let seconds = entry.seconds.max(0.0).round() as i64;
        lines.push(format!("#EXTINF:{seconds},{} - {}", entry.artist, entry.title));
        lines.push(entry.path.clone());
    }
    lines.join("\n") + "\n"
}

/// A file name for the shared list that no platform refuses.
pub fn file_name(name: &str, kind: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|character| {
            if "/:\\?%*|\"<>".contains(character) {
                '-'
            } else {
                character
            }
        })
        .collect();
    let cleaned = cleaned.trim();
    let base = if cleaned.is_empty() {
        "Playlist".to_owned()
    } else {
        cleaned.chars().take(80).collect()
    };
    format!("{base}.{kind}")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(title: &str, seconds: f64) -> Entry {
        Entry {
            title: title.to_owned(),
            artist: "Artist".to_owned(),
            seconds,
            path: format!("Album/{title}.flac"),
        }
    }

    #[test]
    fn the_list_carries_the_name_the_summary_and_a_numbered_song_on_each_line() {
        let expected = "Night Drive\n2 songs · 7 min\n\n1. A — Artist\n2. B — Artist";
        assert_eq!(text("Night Drive", &[entry("A", 200.0), entry("B", 220.0)]), expected);
    }

    #[test]
    fn an_empty_playlist_still_names_itself() {
        assert_eq!(text("Empty", &[]), "Empty\n0 songs\n");
        assert_eq!(summary(&[]), "0 songs");
    }

    #[test]
    fn the_span_reads_as_people_say_it() {
        assert_eq!(span(30.0), "1 min");
        assert_eq!(span(3_600.0), "1 h 0 min");
        assert_eq!(span(7_920.0), "2 h 12 min");
    }

    #[test]
    fn the_m3u_carries_the_length_and_the_credit_before_each_path() {
        let m3u = m3u(&[entry("A", 200.4), entry("B", 0.0)]);
        assert_eq!(
            m3u,
            "#EXTM3U\n#EXTINF:200,Artist - A\nAlbum/A.flac\n#EXTINF:0,Artist - B\nAlbum/B.flac\n"
        );
    }

    #[test]
    fn a_name_a_file_system_dislikes_is_made_safe() {
        assert_eq!(file_name("AC/DC: Live?", "m3u"), "AC-DC- Live-.m3u");
        assert_eq!(file_name("   ", "m3u"), "Playlist.m3u");
    }
}
