//! What a player's own words become on the wire and back: where a queue came from. Mirrors FlaccyCore `PlayOnPlayback.swift`.

use super::presence::Context;
use crate::home::{ContextKind, PlaybackContext};

impl Context {
    /// What another device is told a queue was started from; `None` for a queue with no name.
    pub fn from_playback(context: &PlaybackContext) -> Option<Context> {
        if context.title.is_empty() {
            return None;
        }
        let kind = match context.kind {
            ContextKind::Album => "album",
            ContextKind::Playlist => "playlist",
            ContextKind::Mix | ContextKind::Radio => "station",
            ContextKind::Queue => "songs",
        };
        Some(Context { kind: kind.to_owned(), title: context.title.clone() })
    }

    /// The context a moved queue plays under here; `None` for an album or a list of songs, which the queue names by itself.
    pub fn playback(&self) -> Option<PlaybackContext> {
        let made = |kind, id: String| PlaybackContext { kind, id, title: self.title.clone(), subtitle: String::new() };
        match self.kind.as_str() {
            "album" | "songs" => None,
            "playlist" => Some(made(ContextKind::Playlist, "playon".to_owned())),
            "station" => Some(made(ContextKind::Radio, "playon".to_owned())),
            kind => Some(made(ContextKind::Mix, format!("playon:{kind}"))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn context(kind: ContextKind, title: &str) -> PlaybackContext {
        PlaybackContext { kind, id: "x".into(), title: title.into(), subtitle: String::new() }
    }

    #[test]
    fn a_queue_is_named_by_the_kind_another_device_shows() {
        let named = |kind| Context::from_playback(&context(kind, "Night Drive")).map(|context| context.kind);
        assert_eq!(named(ContextKind::Album).as_deref(), Some("album"));
        assert_eq!(named(ContextKind::Playlist).as_deref(), Some("playlist"));
        assert_eq!(named(ContextKind::Mix).as_deref(), Some("station"));
        assert_eq!(named(ContextKind::Radio).as_deref(), Some("station"));
        assert_eq!(named(ContextKind::Queue).as_deref(), Some("songs"));
        assert_eq!(Context::from_playback(&context(ContextKind::Playlist, "")), None);
    }

    #[test]
    fn a_moved_queue_keeps_a_name_only_where_its_songs_do_not_give_one() {
        let back = |kind: &str| Context { kind: kind.into(), title: "Night Drive".into() }.playback();
        assert_eq!(back("album"), None);
        assert_eq!(back("songs"), None);
        let playlist = back("playlist").expect("a playlist");
        assert_eq!((playlist.kind, playlist.id.as_str(), playlist.title.as_str()), (ContextKind::Playlist, "playon", "Night Drive"));
        assert_eq!(back("station").map(|context| context.kind), Some(ContextKind::Radio));
        let other = back("genre").expect("a mix");
        assert_eq!((other.kind, other.id.as_str()), (ContextKind::Mix, "playon:genre"));
    }
}
