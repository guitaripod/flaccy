//! What a card, today's album and an album's page say of an album, put
//! together from what the catalogue, the person and the day know of it.
//! Mirrors `DiscoverCardWords`, `DiscoverTodayWords` and `DiscoverAlbumLines`
//! of the Apple clients.

use std::collections::{BTreeMap, BTreeSet};

use super::album::Album;
use super::copy;
use super::countries;
use super::details::{AlbumDetails, Part};
use super::leaf::Leaf;
use super::person::{Person, Place};
use super::shelves::{Card, Move, ShelfKind};
use super::taste::Day;
use super::world::World;

/// What a card says of an album on a shelf.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CardWords {
    pub title: String,
    pub artist: String,
    /// The line under the artist: why it is here, when it comes, or its year
    /// and its genre.
    pub line: String,
    /// Whether the line speaks of the person's own shelves and not of the
    /// album.
    pub is_about_them: bool,
    /// The whole card in one sentence, for a screen reader.
    pub spoken: String,
}

impl CardWords {
    pub fn new(card: &Card, on: Option<ShelfKind>, world: &World, person: &Person, day: &Day) -> Self {
        let album = world.album(card.album);
        let place = person.place(world, card.album);
        let line = line(card, on, album, world, place, day);
        Self {
            title: album.title.clone(),
            artist: album.credit.clone(),
            is_about_them: card.years.is_none() && (card.shelf.is_some() || speaks_of_them(place)),
            spoken: spoken(card, album, &line, place == Place::Wanted),
            line,
        }
    }

    /// The words of an album the catalogue does not hold.
    pub fn unlisted(album: &Album, place: Place) -> Self {
        let line = facts(album, None);
        Self {
            title: album.title.clone(),
            artist: album.credit.clone(),
            is_about_them: false,
            spoken: spoken(&Card::default(), album, &line, place == Place::Wanted),
            line,
        }
    }
}

/// Whether a card says where the album stands before anything else of it. That
/// it is on the Wantlist is said by its mark alone.
fn speaks_of_them(place: Place) -> bool {
    !matches!(place, Place::Wanted | Place::None)
}

fn line(card: &Card, on: Option<ShelfKind>, album: &Album, world: &World, place: Place, day: &Day) -> String {
    if let Some(years) = card.years {
        return copy::age(years);
    }
    if let Some(standing) = speaks_of_them(place).then(|| copy::standing(place, album.songs)).flatten() {
        return standing;
    }
    if let Some((have, of)) = card.shelf {
        return copy::owned_of(have as usize, of as usize);
    }
    if album.is_coming(day.date) {
        return copy::soon(&album.date, day);
    }
    match (on, card.because) {
        (Some(ShelfKind::ForYou), Some(artist)) => format!("Like {}", world.catalog.artists[artist].name),
        _ => facts(album, Some(world)),
    }
}

/// "2007 · Art Rock".
pub fn facts(album: &Album, world: Option<&World>) -> String {
    let genre = world.and_then(|world| album.genres.first().map(|genre| world.catalog.genres[*genre].name.clone()));
    copy::joined([if album.year() > 0 { album.year().to_string() } else { String::new() }, genre.unwrap_or_default()])
}

fn spoken(card: &Card, album: &Album, line: &str, is_wanted: bool) -> String {
    let mut parts = Vec::new();
    if card.rank > 0 {
        parts.push(format!("Number {}", card.rank));
    }
    parts.push(copy::by(&album.title, &album.credit));
    if !line.is_empty() {
        parts.push(line.to_string());
    }
    if album.score > 0 {
        parts.push(format!("critics {} out of 100", album.score));
    }
    match card.moved {
        Move::Unsaid | Move::Same => {}
        Move::New => parts.push("new on the list".into()),
        Move::Up(places) => parts.push(format!("up {places}")),
        Move::Down(places) => parts.push(format!("down {places}")),
    }
    if is_wanted {
        parts.push(copy::ON_YOUR_WANTLIST.into());
    }
    parts.join(", ")
}

/// How a place in a ranking moved, as a mark: "▲3", "▼1", "●" for a new one
/// and "–" for one that stayed.
pub fn mark(moved: Move) -> String {
    match moved {
        Move::Unsaid => String::new(),
        Move::Same => "\u{2013}".into(),
        Move::New => "\u{25CF}".into(),
        Move::Up(places) => format!("\u{25B2}{places}"),
        Move::Down(places) => format!("\u{25BC}{places}"),
    }
}

/// What one publication made of an album: "Pitchfork" and "9.3/10".
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Verdict {
    pub by: String,
    pub said: String,
}

/// What today's album says of itself.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TodayWords {
    pub title: String,
    pub artist: String,
    /// Why it was picked: "Because you play Thom Yorke".
    pub reason: String,
    /// Whether the person's own music led to it.
    pub is_theirs: bool,
    /// "2007 · Art Rock".
    pub facts: String,
    /// "10 songs · 42 min", as much of it as is known.
    pub length: String,
    /// How its story begins.
    pub story: String,
    pub score: u32,
    /// "31 reviews", empty when there are none.
    pub reviews: String,
    pub verdicts: Vec<Verdict>,
    /// The whole card in one sentence, for a screen reader.
    pub spoken: String,
}

impl TodayWords {
    pub fn new(album: &Album, details: Option<&AlbumDetails>, because: Option<usize>, world: &World, place: Place) -> Self {
        Self::made(album, facts(album, Some(world)), because.map(|artist| world.catalog.artists[artist].name.as_str()), details, place)
    }

    /// The words of the day's album where there is no catalogue to ask.
    pub fn of(leaf: &Leaf, details: Option<&AlbumDetails>, place: Place) -> Self {
        Self::made(&leaf.as_album(), leaf.facts(), Some(leaf.because.as_str()).filter(|artist| !artist.is_empty()), details, place)
    }

    fn made(album: &Album, facts: String, because: Option<&str>, details: Option<&AlbumDetails>, place: Place) -> Self {
        let critics = details.and_then(|details| details.critics.as_ref());
        let listed = details.map_or(0, |details| details.tracks.len());
        let count = critics.map_or(0, |critics| critics.count).max(album.reviews) as usize;
        let reason = because.map_or_else(|| "Trending this week".into(), copy::because);
        let story = details.map(|details| details.about.clone()).unwrap_or_default();
        let mut said = vec![copy::TODAYS_ALBUM.to_string(), copy::by(&album.title, &album.credit), reason.clone()];
        said.extend((!facts.is_empty()).then(|| facts.clone()));
        said.extend((album.score > 0).then(|| format!("critics {} out of 100", album.score)));
        said.extend((place == Place::Wanted).then(|| copy::ON_YOUR_WANTLIST.to_string()));
        said.extend((!story.is_empty()).then(|| story.clone()));
        Self {
            title: album.title.clone(),
            artist: album.credit.clone(),
            reason,
            is_theirs: because.is_some(),
            facts,
            length: copy::length(if listed > 0 { listed } else { album.songs as usize }, details.map_or(0, |details| details.seconds)),
            story,
            score: album.score,
            reviews: if count > 0 { copy::reviews(count) } else { String::new() },
            verdicts: critics
                .map(|critics| critics.reviews.iter().filter(|review| !review.verdict.is_empty()).map(|review| Verdict { by: review.by.clone(), said: review.verdict.clone() }).collect())
                .unwrap_or_default(),
            spoken: said.join(", "),
        }
    }
}

/// A line of a list on an album's page: a name and what goes with it.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Line {
    pub name: String,
    pub value: String,
    /// The artist whose page a press opens, nothing for a line that is only
    /// read.
    pub artist: Option<String>,
    /// Whether the line names the ones under it.
    pub is_group: bool,
}

impl Line {
    fn of(name: impl Into<String>, value: impl Into<String>) -> Self {
        Self { name: name.into(), value: value.into(), ..Self::default() }
    }
}

/// Who made the album: the musicians, the guests and the people behind the
/// desk, each group under its name when there is more than one.
pub fn people(details: &AlbumDetails) -> Vec<Line> {
    let groups: Vec<_> = [Part::Player, Part::Guest, Part::Desk]
        .into_iter()
        .map(|part| (part, details.people.iter().filter(|person| person.part == part).collect::<Vec<_>>()))
        .filter(|(_, people)| !people.is_empty())
        .collect();
    let is_named = groups.len() > 1;
    groups
        .into_iter()
        .flat_map(|(part, people)| {
            let name = is_named.then(|| Line { is_group: true, ..Line::of(copy::credit_part(part), "") });
            name.into_iter().chain(people.into_iter().map(|person| Line { artist: Some(person.name.clone()), ..Line::of(&person.name, &person.did) }))
        })
        .collect()
}

/// Where it charted and what it was certified, country by country, the
/// person's own first and then the best places.
pub fn around_the_world(details: &AlbumDetails, own: &str) -> Vec<Line> {
    let mut peaks: BTreeMap<&str, u32> = BTreeMap::new();
    for peak in &details.charts {
        let best = peaks.entry(&peak.country).or_insert(peak.place);
        *best = (*best).min(peak.place);
    }
    let mut awards: BTreeMap<&str, String> = BTreeMap::new();
    for certification in &details.certifications {
        awards.entry(&certification.country).or_insert_with(|| copy::award(certification));
    }
    let mut countries: Vec<&str> = peaks.keys().chain(awards.keys()).copied().collect::<BTreeSet<_>>().into_iter().collect();
    countries.sort_by_key(|country| (!country.eq_ignore_ascii_case(own), peaks.get(country).copied().unwrap_or(u32::MAX), *country));
    countries
        .into_iter()
        .map(|country| {
            let flag = countries::flag(country);
            let name = if flag.is_empty() { countries::name(country) } else { format!("{flag} {}", countries::name(country)) };
            let place = peaks.get(country).map(|place| format!("No. {place}")).unwrap_or_default();
            Line::of(name, copy::joined([place, awards.get(country).cloned().unwrap_or_default()]))
        })
        .collect()
}

pub fn honours(details: &AlbumDetails) -> Vec<Line> {
    details.honours.iter().map(|honour| Line::of(&honour.by, copy::honour_line(honour))).collect()
}

/// The page's details: "Producer" and who.
pub fn details(album: &Album, details: &AlbumDetails, world: &World) -> Vec<Line> {
    let genres: Vec<&str> = album.genres.iter().map(|genre| world.catalog.genres[*genre].name.as_str()).collect();
    [
        ("Released", copy::date(&album.date)),
        ("Genre", genres.join(", ")),
        ("Recorded", details.recorded.clone()),
        ("Studio", details.studios.join("\n")),
        ("Label", details.labels.join(", ")),
        ("Producer", details.producers.join(", ")),
        ("Songwriter", details.songwriters().join(", ")),
        ("Length", if details.seconds > 0 { copy::duration(details.seconds) } else { String::new() }),
        ("Editions", if details.editions > 1 { details.editions.to_string() } else { String::new() }),
    ]
    .into_iter()
    .filter(|(_, value)| !value.is_empty())
    .map(|(name, value)| Line::of(name, value))
    .collect()
}

#[cfg(test)]
mod tests {
    use super::super::details::{Certification, Peak, Person as Credited};
    use super::super::taste::Pick;
    use super::super::world::sample;
    use super::*;

    const DAY: Day = Day { date: "2026-12-24", number: 20_811 };

    #[test]
    fn a_card_says_why_it_is_there_before_what_it_is() {
        let world = sample::world();
        let mut person = Person::default();
        let card = Card { album: 0, because: Some(0), ..Card::default() };
        let artist = &world.catalog.artists[0].name;
        assert_eq!(CardWords::new(&card, Some(ShelfKind::ForYou), &world, &person, &DAY).line, format!("Like {artist}"));
        assert_eq!(CardWords::new(&card, None, &world, &person, &DAY).line, facts(world.album(0), Some(&world)));
        assert_eq!(CardWords::new(&Card { shelf: Some((4, 9)), ..card }, None, &world, &person, &DAY).line, "You own 4 of 9");
        person.owned.insert(0, world.album(0).songs.max(1));
        let words = CardWords::new(&Card { rank: 2, moved: Move::Up(3), ..card }, None, &world, &person, &DAY);
        assert_eq!((words.line.as_str(), words.is_about_them), (copy::IN_YOUR_LIBRARY, true));
        assert!(words.spoken.starts_with("Number 2, ") && words.spoken.ends_with("up 3"), "{}", words.spoken);
        let words = CardWords::new(&Card { years: Some(50), ..card }, None, &world, &person, &DAY);
        assert_eq!((words.line.as_str(), words.is_about_them), ("50 years", false));
    }

    #[test]
    fn the_persons_own_country_comes_first_and_then_the_best_places() {
        let peak = |country: &str, place| Peak { country: country.into(), place };
        let details = AlbumDetails {
            charts: vec![peak("US", 13), peak("FI", 28), peak("GB", 24), peak("GB", 20)],
            certifications: vec![Certification { country: "GB".into(), award: "gold".into(), times: 1 }, Certification { country: "SE".into(), award: "platinum".into(), times: 2 }],
            ..AlbumDetails::default()
        };
        let lines: Vec<String> = around_the_world(&details, "fi").into_iter().map(|line| format!("{}: {}", line.name, line.value)).collect();
        assert_eq!(lines, ["🇫🇮 Finland: No. 28", "🇺🇸 United States: No. 13", "🇬🇧 United Kingdom: No. 20\u{a0}· Gold", "🇸🇪 Sweden: 2× Platinum"]);
    }

    #[test]
    fn the_days_album_says_the_same_without_the_catalogue() {
        let world = sample::world();
        let pick = Pick { album: 0, because: Some(1), score: 0.0 };
        let album = world.album(0);
        let whole = TodayWords::new(album, None, pick.because, &world, Place::Wanted);
        let of_leaf = TodayWords::of(&Leaf::new(&world, pick, 20_810), None, Place::Wanted);
        assert_eq!(of_leaf, TodayWords { length: String::new(), ..whole });
        let nobody = TodayWords::of(&Leaf::new(&world, Pick { because: None, ..pick }, 20_810), None, Place::None);
        assert_eq!((nobody.reason.as_str(), nobody.is_theirs), ("Trending this week", false));
    }

    #[test]
    fn groups_of_people_are_named_when_there_are_several() {
        let credited = |name: &str, part| Credited { name: name.into(), did: "drums".into(), part };
        let mut details = AlbumDetails { people: vec![credited("Ada", Part::Desk), credited("Ivo", Part::Player)], ..AlbumDetails::default() };
        assert_eq!(people(&details).iter().map(|line| line.name.as_str()).collect::<Vec<_>>(), ["Musicians", "Ivo", "Production and Artwork", "Ada"]);
        details.people.pop();
        assert_eq!(people(&details), [Line { artist: Some("Ada".into()), ..Line::of("Ada", "drums") }]);
    }
}
