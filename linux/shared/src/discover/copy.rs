//! The words of Discover on Linux, word for word the Apple clients'
//! (`DiscoverCopy` in `Features/Discover`). Every one of them is pure.

use super::album::{Album, Family, Kind};
use super::countries;
use super::dates;
use super::details::{AlbumDetails, Certification, Honour, Part, Song, StoryKind};
use super::board::Section;
use super::filter::Sort;
use super::person::{Place, Standing};
use super::shelves::{Door, Leads, ShelfKind};
use super::stores::{Gives, Offer};
use super::taste::Day;
use super::world::World;
use crate::dotted_line::dots_kept;
use crate::length_copy;
use crate::load_progress::group_digits;

pub const DISCOVER: &str = "Discover";
pub const CLAIM: &str = "Find what to own next.";
pub const TODAYS_ALBUM: &str = "Today's Album";
/// What Home says of Discover until the first album is picked.
pub const INVITATION: &str = "One album a day, picked on this computer from the music you play.";
pub const ALL: &str = "All";
pub const SEE_ALL: &str = "See All";
pub const BROWSE_ALL: &str = "Browse All";
pub const GET_IT: &str = "Get It";
pub const WANTLIST: &str = "Wantlist";
pub const PLAY: &str = "Play";
pub const NOT_INTERESTED: &str = "Not Interested";
pub const IN_YOUR_LIBRARY: &str = "In Your Library";
pub const NOT_IN_YOUR_LIBRARY: &str = "Not in Your Library";
/// What the main button of an album says once the person marked it as theirs.
pub const OWNED: &str = "Owned";
pub const YOU_OWN_THIS: &str = "You Own This";
pub const ON_YOUR_WANTLIST: &str = "On Your Wantlist";
pub const SEARCH_PROMPT: &str = "Albums and artists";
pub const GO_TO_ALBUM: &str = "Go to Album";
pub const GO_TO_ARTIST: &str = "Go to Artist";
pub const PLAY_PREVIEW: &str = "Play Preview";
pub const PAUSE_PREVIEW: &str = "Pause Preview";
pub const PREVIEW: &str = "Preview";
pub const STOP_PREVIEW: &str = "Stop Preview";
pub const COPY_LINK: &str = "Copy Link";
pub const ADDED: &str = "Added to Wantlist";
pub const REMOVED: &str = "Removed from Wantlist";
pub const OFFERS_NOTE: &str = "Flaccy sells nothing here and takes no part in the sale. When the files are in your library, the album leaves your Wantlist by itself.";
pub const PAGE_SOURCES: &str = "Picked on this device, from the music you play. Nothing you play is sent anywhere for it. The albums and what is said of them come from MusicBrainz, Wikidata, ListenBrainz, Apple and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0.";
pub const ALBUM_SOURCES: &str = "From MusicBrainz, Wikidata and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0. Previews provided courtesy of iTunes.";
pub const PREVIEWS_NOTE: &str = "Previews provided courtesy of iTunes.";

const MONTHS: [&str; 12] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/// What is there of `parts`, with a dot between them that stays beside the part before it.
pub fn joined<const N: usize>(parts: [String; N]) -> String {
    dots_kept(&parts.into_iter().filter(|part| !part.is_empty()).collect::<Vec<_>>().join(" \u{00B7} "))
}

/// What a press of a preview's button does.
pub fn hear(is_playing: bool) -> &'static str {
    if is_playing { PAUSE_PREVIEW } else { PLAY_PREVIEW }
}

pub fn want(is_wanted: bool) -> &'static str {
    if is_wanted { "Remove from Wantlist" } else { "Add to Wantlist" }
}

pub const WANTLIST_NOT_SAVED: &str = "The Wantlist couldn't be saved. Check free disk space and try again.";

/// What marking an album as owned does, under the words that do it.
pub const OWN_LINE: &str = "Discover won't offer it to you again";

/// What tells Flaccy of an album owned elsewhere, and takes that back.
pub fn own(is_held: bool) -> &'static str {
    if is_held { "I Don't Own This" } else { "I Own This" }
}

/// What is said once an album was marked as owned, or no longer is.
pub fn marked(title: &str, is_held: bool) -> String {
    if is_held { format!("“{title}” is marked as owned") } else { format!("“{title}” is no longer marked as owned") }
}

/// What the button in a cover's corner does.
pub fn corner(place: Place) -> &'static str {
    match place {
        Place::Owned => PLAY,
        Place::Held => own(true),
        Place::Wanted => want(true),
        Place::Part(_) | Place::None => want(false),
    }
}

pub fn family(family: Family) -> &'static str {
    match family {
        Family::Rock => "Rock",
        Family::Pop => "Pop",
        Family::HipHop => "Hip-Hop",
        Family::Alternative => "Alternative",
        Family::Electronic => "Electronic",
        Family::Soul => "Soul & R&B",
        Family::Metal => "Metal",
        Family::Jazz => "Jazz",
        Family::Folk => "Folk",
        Family::Punk => "Punk",
        Family::Country => "Country",
        Family::Classical => "Classical",
        Family::Latin => "Latin",
        Family::Blues => "Blues",
        Family::Reggae => "Reggae",
        Family::World => "World",
        Family::Soundtrack => "Soundtracks",
    }
}

pub fn kind(kind: Kind) -> &'static str {
    match kind {
        Kind::Album => "Album",
        Kind::Ep => "EP",
        Kind::Live => "Live Album",
        Kind::Compilation => "Compilation",
        Kind::Soundtrack => "Soundtrack",
        Kind::Mixtape => "Mixtape",
        Kind::Remix => "Remix Album",
    }
}

pub fn sort(sort: Sort) -> &'static str {
    match sort {
        Sort::Listed => "Suggested Order",
        Sort::BestReviewed => "Best Reviewed",
        Sort::BestKnown => "Best Known",
        Sort::Newest => "Newest First",
        Sort::Oldest => "Oldest First",
    }
}

/// "The 1970s".
pub fn decade(decade: i32) -> String {
    format!("The {decade}s")
}

fn counted(count: usize, one: &str, many: &str) -> String {
    if count == 1 { format!("1 {one}") } else { format!("{} {many}", group_digits(count)) }
}

pub fn albums(count: usize) -> String {
    counted(count, "album", "albums")
}

pub fn songs(count: usize) -> String {
    counted(count, "song", "songs")
}

pub fn reviews(count: usize) -> String {
    counted(count, "review", "reviews")
}

pub fn plays(count: usize) -> String {
    counted(count, "play", "plays")
}

/// "42 min", "1 hr 12 min", "2 hr", and never less than a minute.
pub fn duration(seconds: u32) -> String {
    length_copy::length((seconds as usize / 60).max(1))
}

/// "10 songs · 42 min", as much of it as is known.
pub fn length(count: usize, seconds: u32) -> String {
    joined([if count > 0 { songs(count) } else { String::new() }, if seconds > 0 { duration(seconds) } else { String::new() }])
}

pub fn owned_of(have: usize, of: usize) -> String {
    format!("You own {} of {}", group_digits(have), group_digits(of))
}

pub fn because(artist: &str) -> String {
    format!("Because you play {artist}")
}

pub fn more_by(artist: &str) -> String {
    format!("More by {artist}")
}

pub fn gives(gives: Gives) -> &'static str {
    match gives {
        Gives::Lossless => "Lossless files",
        Gives::Compressed => "AAC files",
        Gives::Free => "Free and lossless",
        Gives::Discs => "CDs and vinyl",
    }
}

/// "Lossless files", and that the way there is a search when no page of the
/// album's own is known.
pub fn line_of_offer(offer: &Offer) -> String {
    joined([gives(offer.store.gives).to_string(), if offer.is_exact { String::new() } else { "Search".into() }])
}

pub fn shelf_title(kind: ShelfKind, world: &World) -> String {
    match kind {
        ShelfKind::ForYou => "For You".into(),
        ShelfKind::FromYours => "New from Your Artists".into(),
        ShelfKind::Trending => "Trending This Week".into(),
        ShelfKind::Notable => "New and Notable".into(),
        ShelfKind::Because(artist) => format!("Because You Play {}", world.catalog.artists[artist].name),
        ShelfKind::Critics(year) => format!("Critics' Choice {year}"),
        ShelfKind::Soon => "Coming Soon".into(),
        ShelfKind::Missing => "Missing from Your Shelves".into(),
        ShelfKind::BestSellers => "Best Sellers".into(),
        ShelfKind::MostPlayed => "Most Played".into(),
        ShelfKind::Prizes => "Prize Winners".into(),
        ShelfKind::OnThisDay => "Released on This Day".into(),
        ShelfKind::Gems => "Hidden Gems".into(),
        ShelfKind::Decades => "Through the Decades".into(),
    }
}

/// The line under a shelf's name; `country` is the one its charts are of.
pub fn shelf_subtitle(kind: ShelfKind, country: &str) -> String {
    match kind {
        ShelfKind::ForYou => "Picked on this device from the music you play".into(),
        ShelfKind::FromYours => "Out now or on the way".into(),
        ShelfKind::Trending => "What people read about on Wikipedia".into(),
        ShelfKind::Notable => "The best of the last sixty days".into(),
        ShelfKind::Because(_) => "Heard with them, best reviewed first".into(),
        ShelfKind::Critics(_) => "The best-reviewed albums of the year".into(),
        ShelfKind::Soon => "Announced albums, the next one first".into(),
        ShelfKind::Missing => "The best you don't have by artists you do".into(),
        ShelfKind::BestSellers => joined(["iTunes Store".into(), countries::name(country).to_string()]),
        ShelfKind::MostPlayed => joined(["Apple Music".into(), countries::name(country).to_string()]),
        ShelfKind::Prizes => "Every winner, the newest first".into(),
        ShelfKind::OnThisDay => "Round birthdays this week".into(),
        ShelfKind::Gems => "Loved by critics, heard by few".into(),
        ShelfKind::Decades => "The best reviewed of each".into(),
    }
}

/// What a door to a prize or a decade is called.
pub fn door_title(leads: Leads, world: &World) -> String {
    match leads {
        Leads::Prize(place) => world.catalog.prizes[place].title.clone(),
        Leads::Decade(first) => decade(first),
    }
}

pub fn door_line(door: &Door) -> String {
    if door.owned > 0 { owned_of(door.owned as usize, door.albums as usize) } else { albums(door.albums as usize) }
}

struct Written {
    year: i32,
    month: Option<usize>,
    day: Option<u32>,
}

/// The parts of "2007-10-10", "2007-10" or "2007".
fn parts(written: &str) -> Option<Written> {
    let mut parts = written.split('-');
    let year = parts.next()?.parse().ok()?;
    let month = parts.next().and_then(|month| month.parse::<usize>().ok()).filter(|month| (1..=12).contains(month));
    let day = month.and_then(|_| parts.next()?.parse().ok());
    Some(Written { year, month: month.map(|month| month - 1), day })
}

fn short(month: usize) -> &'static str {
    &MONTHS[month][..3]
}

/// "October 12, 2007", "October 2007" or "2007", as far as the date is known.
pub fn date(written: &str) -> String {
    match parts(written) {
        Some(Written { year, month: Some(month), day: Some(day) }) => format!("{} {day}, {year}", MONTHS[month]),
        Some(Written { year, month: Some(month), day: None }) => format!("{} {year}", MONTHS[month]),
        _ => written.to_string(),
    }
}

fn is_this_year(written: &str, today: &str) -> bool {
    written.get(..4) == today.get(..4)
}

/// The day an album comes out, said shortly: "Today", "Tomorrow", "Jan 16", or
/// "March" for one that has only a month.
pub fn soon(written: &str, day: &Day) -> String {
    match parts(written) {
        Some(Written { year, month: Some(month), day: Some(of_month) }) => match dates::ahead(written, day.date) {
            Some(0) => "Today".into(),
            Some(1) => "Tomorrow".into(),
            _ if is_this_year(written, day.date) => format!("{} {of_month}", short(month)),
            _ => format!("{} {of_month}, {year}", short(month)),
        },
        Some(Written { month: Some(_), day: None, .. }) => month(written, day),
        _ => written.to_string(),
    }
}

/// The month a date falls in, with its year when that is another one: "March",
/// "January 2027".
pub fn month(written: &str, day: &Day) -> String {
    match parts(written) {
        Some(Written { month: Some(month), .. }) if is_this_year(written, day.date) => MONTHS[month].into(),
        Some(Written { year, month: Some(month), .. }) => format!("{} {year}", MONTHS[month]),
        _ => written.to_string(),
    }
}

/// What a calendar's leaf says: "16" under "Jan", or "Mar" alone when no day
/// is known yet.
pub fn leaf(written: &str) -> Option<(&'static str, Option<u32>)> {
    let written = parts(written)?;
    Some((short(written.month?), written.day))
}

pub fn age(years: u32) -> String {
    if years == 1 { "1 year".into() } else { format!("{years} years") }
}

pub fn section_title(section: Section, album: &Album, artist: Option<&str>) -> String {
    let who = artist.unwrap_or(&album.credit);
    match section {
        Section::You => format!("You and {who}"),
        Section::Critics => "Critics".into(),
        Section::Tracks => "Songs".into(),
        Section::Story => "The Story".into(),
        Section::People => "Who Made It".into(),
        Section::World => "Around the World".into(),
        Section::Honours => "Honors".into(),
        Section::Details => "Details".into(),
        Section::More => more_by(who),
        Section::Near => "Heard With It".into(),
    }
}

/// "October 12, 2007 · Album · 10 songs · 42 min".
pub fn facts(album: &Album, details: Option<&AlbumDetails>) -> String {
    let listed = details.map_or(0, |details| details.tracks.len());
    let count = if listed > 0 { listed } else { album.songs as usize };
    joined([date(&album.date), kind(album.kind).to_string(), length(count, details.map_or(0, |details| details.seconds))])
}

/// Where the album stands with the person: "In Your Library", "You have 4 of
/// 10 songs", "On Your Wantlist".
pub fn standing(place: Place, songs: u32) -> Option<String> {
    match place {
        Place::Owned => Some(IN_YOUR_LIBRARY.into()),
        Place::Held => Some(YOU_OWN_THIS.into()),
        Place::Part(have) => Some(format!("You have {have} of {songs} songs")),
        Place::Wanted => Some(ON_YOUR_WANTLIST.into()),
        Place::None => None,
    }
}

/// "214 plays · 6 of 9 albums in your library".
pub fn history(standing: &Standing, owned: usize, works: usize) -> String {
    joined([
        if standing.plays > 0 { plays(standing.plays as usize) } else { String::new() },
        if works > 0 { format!("{owned} of {works} albums in your library") } else { String::new() },
    ])
}

/// What stands under a song's title: who guests on it, or who wrote it.
pub fn under(song: &Song, names_writers: bool) -> String {
    if !song.credit.is_empty() {
        song.credit.clone()
    } else if names_writers && !song.writers.is_empty() {
        format!("Written by {}", song.writers.iter().map(|name| whole(name)).collect::<Vec<_>>().join(", "))
    } else {
        String::new()
    }
}

/// A name that does not break between its words, unless it is so long that it has to.
fn whole(name: &str) -> String {
    if name.chars().count() > 28 { name.into() } else { name.replace(' ', "\u{a0}") }
}

pub fn story_part(kind: StoryKind) -> &'static str {
    match kind {
        StoryKind::Background => "Background",
        StoryKind::Recording => "Recording",
        StoryKind::Music => "Music",
        StoryKind::Artwork => "Artwork",
        StoryKind::Reception => "Reception",
        StoryKind::Legacy => "Legacy",
    }
}

pub fn credit_part(part: Part) -> &'static str {
    match part {
        Part::Player => "Musicians",
        Part::Guest => "Guests",
        Part::Desk => "Production and Artwork",
    }
}

/// "3× Platinum", "Gold".
pub fn award(certification: &Certification) -> String {
    let mut letters = certification.award.chars();
    let name = letters.next().map_or_else(String::new, |first| first.to_uppercase().chain(letters).collect());
    if certification.times > 1 { format!("{}\u{00D7} {name}", certification.times) } else { name }
}

/// "The 200 Best Albums of the 2000s · No. 4 · 2009".
pub fn honour_line(honour: &Honour) -> String {
    joined([
        honour.what.clone(),
        if honour.place > 0 { format!("No. {}", honour.place) } else { String::new() },
        if honour.what.contains(&honour.year) { String::new() } else { honour.year.clone() },
    ])
}

/// "4:56".
pub fn clock(seconds: u32) -> String {
    let (hours, minutes, seconds) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if hours > 0 { format!("{hours}:{minutes:02}:{seconds:02}") } else { format!("{minutes}:{seconds:02}") }
}

/// What to say when there is nothing to show and nothing came; `status` is the
/// server's, when it answered with one.
pub fn nothing(status: Option<u16>) -> (&'static str, String) {
    match status {
        None => ("Discover Needs a Connection", "It comes down once and works offline after that. Connect to the internet and try again.".into()),
        Some(status) => ("Discover Isn't Answering", format!("Its server gave an error ({status}). Try again in a moment.")),
    }
}

/// Why the page is an old one, in a sentence.
pub fn old(made: &str, status: Option<u16>) -> String {
    let date = date(made);
    match status {
        None => format!("No connection. This is Discover from {date}."),
        Some(_) => format!("Discover isn't answering right now. This is from {date}."),
    }
}

/// What stands in place of the personal shelves while there is too little
/// music to go by: `known` of the person's artists are recognised, and it
/// takes `fewest`.
pub fn unknown(known: usize, fewest: usize) -> (&'static str, String) {
    let detail = if known == 0 {
        "Add music, and albums picked from what you play appear here. The picking happens on this device.".into()
    } else {
        format!("Flaccy recognizes {known} of your artists so far. From {fewest} on it picks albums for you, on this device.")
    };
    ("Discover starts with your music", detail)
}

/// "“Kid A” won't be picked for you again".
pub fn dismissed(title: &str) -> String {
    format!("“{title}” won't be picked for you again")
}

pub fn no_preview(title: &str) -> String {
    format!("Apple has no preview of “{title}”")
}

pub fn by(title: &str, credit: &str) -> String {
    format!("{title} by {credit}")
}

#[cfg(test)]
mod tests {
    use super::*;

    const DAY: Day = Day { date: "2026-12-24", number: 20_811 };

    #[test]
    fn dates_are_said_as_far_as_they_are_known() {
        assert_eq!([date("2007-10-10"), date("2007-10"), date("2007"), date("")], ["October 10, 2007", "October 2007", "2007", ""]);
        assert_eq!(["2026-12-24", "2026-12-25", "2026-12-31", "2027-01-08", "2027-03"].map(|written| soon(written, &DAY)), ["Today", "Tomorrow", "Dec 31", "Jan 8, 2027", "March 2027"]);
        assert_eq!((month("2026-12-31", &DAY), month("2027-01-08", &DAY)), ("December".into(), "January 2027".into()));
        assert_eq!((leaf("2027-01-16"), leaf("2027-03"), leaf("2027")), (Some(("Jan", Some(16))), Some(("Mar", None)), None));
    }

    #[test]
    fn counts_are_words() {
        assert_eq!((albums(1), albums(35_199), songs(10)), ("1 album".into(), "35,199 albums".into(), "10 songs".into()));
        assert_eq!([length(10, 2_550), length(0, 30), length(0, 7_230)], ["10 songs · 42 min", "1 min", "2 hr"].map(dots_kept));
        assert_eq!(length(12, 4_350), dots_kept("12 songs · 1 hr 12 min"));
        assert_eq!((clock(296), clock(3_725)), ("4:56".into(), "1:02:05".into()));
        assert_eq!((age(1), age(50)), ("1 year".into(), "50 years".into()));
    }

    #[test]
    fn what_is_not_known_leaves_no_dot_behind() {
        let album = Album { date: "2007".into(), songs: 0, ..Album::default() };
        assert_eq!(facts(&album, None), "2007\u{a0}· Album");
        let honour = Honour { by: "Pitchfork".into(), what: "The 200 Best Albums of the 2000s".into(), year: "2000".into(), place: 4 };
        assert_eq!(honour_line(&honour), dots_kept("The 200 Best Albums of the 2000s · No. 4"));
        assert_eq!(award(&Certification { country: "US".into(), award: "platinum".into(), times: 3 }), "3× Platinum");
        assert_eq!(award(&Certification { country: "US".into(), award: "gold".into(), times: 1 }), "Gold");
    }

    #[test]
    fn a_song_names_its_guest_before_its_writers() {
        let song = Song { writers: vec!["Ada".into(), "Ivo".into()], ..Song::default() };
        assert_eq!((under(&song, true), under(&song, false)), ("Written by Ada, Ivo".into(), String::new()));
        assert_eq!(under(&Song { credit: "feat. Nobody".into(), ..song }, true), "feat. Nobody");
    }
}
