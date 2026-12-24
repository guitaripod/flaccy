//! Reads an album's English Wikipedia article into what its page shows: the
//! facts of its infobox, the critics, the songs with their writers, the people,
//! the charts, the honours and the story.

mod honours;
mod people;
mod story;

use std::sync::LazyLock;

use flaccy_shared::discover::details::{Certification, Critics, Honour, Peak, Person, Song, StoryPart};
use regex::Regex;

use crate::scores;
use crate::wikitext::{self, items, plain_line, sections, template, templates, without_comments, References};
use honours::{certifications, charts, honours};
use people::people;
use story::{about, shortened, story};

static YEAR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\b(1[89]\d\d|20\d\d)\b").unwrap());
static DAY_MONTH: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\b(\d{1,2})(?:st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s+(\d{4})").unwrap());
static MONTH_DAY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})").unwrap());
static MONTH: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s+(\d{4})").unwrap());
static DASHED: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\b(\d{4})-(\d{2})(?:-(\d{2}))?\b").unwrap());

/// What an album article says.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Article {
    /// The infobox's type in lower case: "studio", "ep", "live", "soundtrack".
    pub kind: String,
    pub title: String,
    /// What the opening sets in bold: the title and the other names of the
    /// album, "The White Album", "1987".
    pub names: Vec<String>,
    pub artist: String,
    /// The page the artist's name leads to.
    pub artist_page: String,
    /// As much of a date as is given: "2026-08-14", "2026-08" or "2026".
    pub released: String,
    pub recorded: String,
    pub studios: Vec<String>,
    pub genres: Vec<String>,
    pub seconds: u32,
    pub labels: Vec<String>,
    pub producers: Vec<String>,
    pub critics: Option<Critics>,
    pub tracks: Vec<Song>,
    pub people: Vec<Person>,
    pub charts: Vec<Peak>,
    pub certifications: Vec<Certification>,
    pub honours: Vec<Honour>,
    pub about: String,
    pub story: Vec<StoryPart>,
    /// Whether the article is about something else, such as the film whose
    /// music this is, and has a section on the album.
    pub is_a_part: bool,
}

/// Reads the article, `None` when it has nothing on an album.
pub fn read(wikitext: &str) -> Option<Article> {
    let whole = without_comments(wikitext);
    let infobox = template(&whole, is_an_albums)?;
    let references = References::collect(&whole);
    let part = part_on_it(&whole);
    let text = part.unwrap_or(&whole);
    let sections = sections(text);
    let artist = infobox.get("artist").unwrap_or_default();
    let people = people(&sections);
    Some(Article {
        kind: infobox.get("type").map(|kind| plain_line(kind).to_lowercase()).unwrap_or_default(),
        title: infobox.get("name").map(plain_line).unwrap_or_default(),
        names: sections.first().map(|lead| wikitext::bold(lead.text)).unwrap_or_default(),
        artist: plain_line(artist),
        artist_page: wikitext::link_target(artist).unwrap_or_default(),
        released: infobox.get("released").and_then(date).unwrap_or_default(),
        recorded: infobox.get("recorded").map(|value| items(value).join(", ")).map(|value| shortened(&value, 120)).unwrap_or_default(),
        studios: infobox.get("studio").map(studio_names).unwrap_or_default(),
        genres: infobox.get("genre").map(genre_names).unwrap_or_default(),
        seconds: infobox.get("length").map(|value| seconds(&plain_line(value))).unwrap_or_default(),
        labels: infobox.get("label").map(items).unwrap_or_default(),
        producers: infobox.get("producer").map(producer_names).unwrap_or_default(),
        critics: scores::critics(text, &references),
        tracks: tracks(text, &people),
        people,
        charts: charts(text, &sections),
        certifications: certifications(text),
        honours: honours(&sections),
        about: about(&sections),
        story: story(&sections),
        is_a_part: part.is_some(),
    })
}

fn is_an_albums(infobox: &str) -> bool {
    infobox == "infobox ep" || infobox.starts_with("infobox album")
}

/// The section with the album's box and all that is under it, in an article
/// that opens with the box of something else. The rest of such an article is
/// not about the album, so none of it is told as its story.
fn part_on_it(text: &str) -> Option<&str> {
    let opening = template(text, |name| name.starts_with("infobox"))?;
    if is_an_albums(&opening.name) {
        return None;
    }
    let sections = sections(text);
    let place = sections.iter().position(|section| template(section.text, is_an_albums).is_some())?;
    let start = section_start(text, &sections[place]);
    let under = if place == 0 { 0 } else { sections[place + 1..].iter().take_while(|below| below.level > sections[place].level).count() };
    let last = &sections[place + under];
    Some(&text[start..section_start(text, last) + last.text.len()])
}

fn section_start(text: &str, section: &wikitext::Section) -> usize {
    section.text.as_ptr() as usize - text.as_ptr() as usize
}

/// The first date a value gives, as far as it goes.
pub fn date(value: &str) -> Option<String> {
    let text = plain_line(value);
    let month = |name: &str| {
        const MONTHS: &[&str] = &["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
        let name = name.to_lowercase();
        MONTHS.iter().position(|known| *known == name).map_or(0, |at| at + 1)
    };
    let full = |year: &str, month: usize, day: &str| day.parse::<u32>().ok().filter(|day| (1..=31).contains(day)).map(|day| format!("{year}-{month:02}-{day:02}"));
    let mut found: Vec<(usize, String)> = Vec::new();
    if let Some(c) = DASHED.captures(&text) {
        found.push((c.get(0)?.start(), c[0].to_string()));
    }
    if let Some(c) = DAY_MONTH.captures(&text) {
        found.extend(full(&c[3], month(&c[2]), &c[1]).map(|date| (c.get(0).map_or(0, |m| m.start()), date)));
    }
    if let Some(c) = MONTH_DAY.captures(&text) {
        found.extend(full(&c[3], month(&c[1]), &c[2]).map(|date| (c.get(0).map_or(0, |m| m.start()), date)));
    }
    if let Some(first) = found.into_iter().min() {
        return Some(first.1);
    }
    if let Some(c) = MONTH.captures(&text) {
        return Some(format!("{}-{:02}", &c[2], month(&c[1])));
    }
    YEAR.find(&text).map(|year| year.as_str().to_string())
}

/// "1:02:03", "62:03" or "3:57" in seconds, 0 for anything else.
pub fn seconds(text: &str) -> u32 {
    let clock: String = text.trim().chars().take_while(|c| c.is_ascii_digit() || matches!(c, ':' | '\u{2236}')).collect();
    let parts: Vec<u32> = clock.replace('\u{2236}', ":").split(':').map(|part| part.parse().unwrap_or(0)).collect();
    match parts.as_slice() {
        [h, m, s] if *m < 60 && *s < 60 => h * 3600 + m * 60 + s,
        [m, s] if *s < 60 && *m < 1000 => m * 60 + s,
        _ => 0,
    }
}

/// Genre names as the infobox lists them, each once, words that are not a
/// genre left out.
fn genre_names(value: &str) -> Vec<String> {
    items(value)
        .iter()
        .flat_map(|name| name.split('/'))
        .map(|name| name.trim_matches(|c: char| !c.is_alphanumeric() && c != ')' && c != '(').to_string())
        .filter(|name| name.chars().count() > 1 && name.chars().count() < 40 && !name.contains(':'))
        .take(6)
        .collect()
}

/// Studio names with the place in brackets after them, "Sound City (Los
/// Angeles)", which an infobox often breaks over two lines.
fn studio_names(value: &str) -> Vec<String> {
    let mut names: Vec<String> = Vec::new();
    for item in split_studios(value) {
        match names.last_mut() {
            Some(last) if item.starts_with('(') => {
                last.push(' ');
                last.push_str(&item);
            }
            _ => names.push(item),
        }
    }
    names.truncate(6);
    names
}

/// The studios of a value, cut at lines, and at commas outside brackets when
/// all of them stand on one line.
fn split_studios(value: &str) -> Vec<String> {
    let text = wikitext::plain(value);
    let lines: Vec<String> = text.lines().map(|line| line.trim_start_matches(['*', '#', ' ']).trim().to_string()).filter(|line| !line.is_empty()).collect();
    if lines.len() != 1 {
        return lines;
    }
    let mut out = vec![String::new()];
    let mut depth = 0;
    for c in lines[0].chars() {
        match c {
            '(' => depth += 1,
            ')' => depth -= 1,
            _ => {}
        }
        if (c == ';' || c == ',') && depth == 0 {
            out.push(String::new());
        } else if let Some(last) = out.last_mut() {
            last.push(c);
        }
    }
    let out: Vec<String> = out.into_iter().map(|name| name.trim().to_string()).filter(|name| !name.is_empty()).collect();
    if out.iter().any(|name| name.contains('(')) || out.len() > 3 { out } else { lines }
}

fn producer_names(value: &str) -> Vec<String> {
    items(value)
        .into_iter()
        .map(|name| name.split(" (").next().unwrap_or_default().trim().to_string())
        .filter(|name| name.chars().count() > 1 && name.chars().count() < 60)
        .take(12)
        .collect()
}

/// The songs of the album as first released, from its track listing templates.
/// Later editions and their extra songs are left out.
fn tracks(text: &str, people: &[Person]) -> Vec<Song> {
    const LATER: &[&str] = &[
        "bonus", "deluxe", "edition", "reissue", "expanded", "remaster", "anniversary", "japan", "target", "itunes", "digital", "extra",
        "disc two of", "dvd", "blu-ray", "limited", "special", "box set", "outtake", "demo", "live", "remix", "instrumental", "additional",
    ];
    let mut songs: Vec<Song> = Vec::new();
    let mut disc = 1;
    for (place, listing) in templates(text, |name| name == "track listing" || name == "tracklist" || name == "track list").iter().enumerate() {
        let headline = listing.get("headline").map(|h| plain_line(h).to_lowercase()).unwrap_or_default();
        if place > 0 && LATER.iter().any(|word| headline.contains(word)) {
            break;
        }
        let first = (1..=60).find(|n| listing.get(&format!("title{n}")).is_some()).unwrap_or(1);
        if place > 0 && first == 1 && !songs.is_empty() && !headline.contains("side") {
            if !(headline.contains("disc") || headline.contains("cd") || headline.contains("disk") || headline.contains("volume") || headline.contains("lp")) {
                break;
            }
            disc += 1;
        }
        let offset = if first == 1 && headline.contains("side") { songs.iter().filter(|song| song.disc == disc).count() as u32 } else { 0 };
        for number in first..=99 {
            let Some(title) = listing.get(&format!("title{number}")) else { break };
            songs.push(song(listing, number, plain_line(title), disc, offset));
        }
    }
    if disc == 1 {
        songs.iter_mut().for_each(|song| song.disc = 0);
    }
    write_names_out(&mut songs, people);
    songs
}

/// Gives a writer named by one word the whole name an earlier song or the list
/// of who made the album gives them: an article names "Stuart Price" once and
/// then "Price". A word that could be two people stays as it is.
fn write_names_out(songs: &mut [Song], people: &[Person]) {
    let mut whole: Vec<String> = Vec::new();
    for person in people {
        if person.name.contains(' ') && !whole.contains(&person.name) {
            whole.push(person.name.clone());
        }
    }
    for song in songs {
        for writer in &mut song.writers {
            if writer.contains(' ') {
                if !whole.contains(writer) {
                    whole.push(writer.clone());
                }
                continue;
            }
            let mut fits = whole.iter().filter(|name| name.rsplit(' ').next() == Some(writer.as_str()));
            if let (Some(name), None) = (fits.next(), fits.next()) {
                *writer = name.clone();
            }
        }
        let mut seen = Vec::new();
        song.writers.retain(|writer| !seen.contains(writer) && { seen.push(writer.clone()); true });
    }
}

/// Adds the people a track listing names as writers. An article also writes
/// there that a song has no words, or which songs somebody else wrote.
fn add_writers(value: &str, writers: &mut Vec<String>) {
    for writer in items(value) {
        let folded = writer.to_lowercase();
        if folded.starts_with("except") || folded.contains("unless") || folded.contains("where noted") {
            break;
        }
        let is_nobody = ["instrumental", "(instrumental)", "none", "n/a", "\u{2014}", "\u{2013}", "-"].contains(&folded.as_str());
        if !is_nobody && !writers.contains(&writer) && writer.chars().count() < 60 {
            writers.push(writer);
        }
    }
}

fn song(listing: &wikitext::Template, number: u32, title: String, disc: u32, offset: u32) -> Song {
    let field = |name: &str| listing.get(&format!("{name}{number}"));
    let mut writers: Vec<String> = Vec::new();
    for value in ["writer", "lyrics", "music"].iter().filter_map(|name| field(name)) {
        add_writers(value, &mut writers);
    }
    if writers.is_empty() {
        for value in ["all_writing", "all_lyrics", "all_music"].iter().filter_map(|name| listing.get(name)) {
            add_writers(value, &mut writers);
        }
    }
    writers.truncate(8);
    let note = field("note").map(plain_line).unwrap_or_default();
    let folded = note.to_lowercase();
    let guest = ["feat", "with ", "ft.", "featuring"].iter().any(|word| folded.starts_with(word));
    Song {
        disc,
        number: number + offset,
        title: title.trim_matches('"').trim().to_string(),
        seconds: field("length").map(|value| seconds(&plain_line(value))).unwrap_or_default(),
        writers,
        credit: if guest { note } else { String::new() },
    }
}

#[cfg(test)]
mod tests {
    use flaccy_shared::discover::details::{Part, StoryKind};

    use super::*;

    const PAGE: &str = r#"{{Use mdy dates}}
{{Infobox album
| name = Lost Weekend
| type = studio
| artist = [[Phoebe Bridgers]]
| released = {{Start date|2026|08|14}}
| recorded = May 2025 – January 2026
| studio = [[Sound City Studios|Sound City]] ([[Van Nuys]], California)
*[[Electric Lady Studios|Electric Lady]] ([[New York City]])
| genre = *[[Indie folk]]<ref name="g">{{cite web|url=https://g.example/x}}</ref>
*[[folktronica]]
| length = {{Duration|m=52|s=26}}
| label = [[Dead Oceans]]
| producer = * Phoebe Bridgers
* [[Ethan Gruska]]
}}

'''''Lost Weekend''''' is the third studio album by [[Phoebe Bridgers]]. It was released on August 14, 2026, through [[Dead Oceans]].

== Background ==
Prior to ''Lost Weekend'', her last solo album was ''[[Punisher]]'', released in 2020 by No. 1 fans of St. Mary. It sold well.

== Critical reception ==
{{Music ratings
| MC = 91/100
| rev1 = ''[[NME]]''
| rev1score = {{Rating|5|5}}
}}
''Lost Weekend'' received acclaim, with an average score of 91, based on 22 critic reviews. Critics praised it.

=== Accolades ===
{| class="wikitable"
! Publication !! List !! Rank
|-
| ''[[NME]]'' || The 50 Best Albums of 2026 || 2
|-
| ''Paste'' || Best of 2026 || {{n/a}}
|}
{| class="wikitable"
! Year !! Award !! Category !! Result
|-
| 2027 || [[Grammy Awards]] || [[Grammy Award for Album of the Year|Album of the Year]] || {{won}}
|-
| 2027 || Grammy Awards || Best Song || {{nom}}
|}

== Track listing ==
{{Track listing
| title1 = The Outside
| writer1 = {{Flatlist|
* [[Phoebe Bridgers]]
* Marshall Vore
}}
| length1 = 3:57
| title2 = [[Lost Boys (song)|Lost Boys]]
| writer2 = Vore
| note2 = featuring [[Alex G]]
| length2 = 4:14
}}
{{Track listing
| headline = Vinyl bonus track
| title3 = Best Dressed
| length3 = 3:52
}}

== Personnel ==
'''Musicians'''
* Phoebe Bridgers – vocals, guitar (tracks 1–3)
* [[Marshall Vore]] – drums (on "The Outside" and "Lost Boys")
'''Technical'''
* [[Tony Berg]] – production
* Jane Doe – mastering

== Charts ==
{{album chart|Austria|6|artist=x|album=y}}
{{album chart|UK2|1|artist=x|album=y}}
{| class="wikitable"
! Chart (2026) !! Peak<br />position
|-
| US ''[[Billboard 200]]'' || 3
|-
| US Folk Albums || 1
|}
{{Certification Table Entry|region=United Kingdom|artist=x|title=y|award=Silver|type=album}}
{{Certification Table Entry|region=United Kingdom|artist=x|title=y|award=Platinum|number=2|type=album}}
{{Certification Table Entry|region=United States|artist=x|title=z|award=Gold|type=single}}
"#;

    #[test]
    fn an_article_gives_everything_its_page_shows() {
        let album = read(PAGE).unwrap();
        assert_eq!((album.kind.as_str(), album.title.as_str(), album.artist.as_str()), ("studio", "Lost Weekend", "Phoebe Bridgers"));
        assert_eq!((album.released.as_str(), album.recorded.as_str(), album.seconds), ("2026-08-14", "May 2025 – January 2026", 3146));
        assert_eq!(album.studios, ["Sound City (Van Nuys, California)", "Electric Lady (New York City)"]);
        assert_eq!(album.genres, ["Indie folk", "folktronica"]);
        assert_eq!((album.labels.as_slice(), album.producers.as_slice()), (&["Dead Oceans".to_string()][..], &["Phoebe Bridgers".to_string(), "Ethan Gruska".to_string()][..]));
        let critics = album.critics.unwrap();
        assert_eq!((critics.score, critics.count), (91, 22));
        assert_eq!(album.tracks.len(), 2);
        assert_eq!(album.tracks[0], Song { number: 1, title: "The Outside".into(), seconds: 237, writers: vec!["Phoebe Bridgers".into(), "Marshall Vore".into()], ..Default::default() });
        assert_eq!(album.tracks[1].credit, "featuring Alex G");
        assert_eq!(album.tracks[1].writers, ["Marshall Vore"]);
        assert_eq!(album.people.iter().map(|p| (p.name.as_str(), p.did.as_str(), p.part)).collect::<Vec<_>>(), [
            ("Phoebe Bridgers", "vocals, guitar", Part::Player),
            ("Marshall Vore", "drums", Part::Player),
            ("Tony Berg", "production", Part::Desk),
            ("Jane Doe", "mastering", Part::Desk),
        ]);
        assert_eq!(album.charts, [Peak { country: "US".into(), place: 3 }, Peak { country: "GB".into(), place: 1 }, Peak { country: "AT".into(), place: 6 }]);
        assert_eq!(album.certifications, [Certification { country: "GB".into(), award: "platinum".into(), times: 2 }]);
        assert_eq!(album.honours, [
            Honour { by: "Grammy Awards".into(), what: "Album of the Year".into(), year: "2027".into(), place: 0 },
            Honour { by: "NME".into(), what: "The 50 Best Albums of 2026".into(), year: String::new(), place: 2 },
        ]);
        assert!(album.about.starts_with("Lost Weekend is the third studio album"));
        assert_eq!(album.story.iter().map(|part| part.kind).collect::<Vec<_>>(), [StoryKind::Background, StoryKind::Reception]);
    }

    #[test]
    fn writers_come_from_the_song_the_whole_list_and_the_people() {
        let page = "{{Infobox album|name=Loveless|type=studio}}\n{{Track listing\n| all_writing = [[Kevin Shields]], except where noted\n\
            | title1 = Only Shallow | lyrics1 = [[Bilinda Butcher]]\n| title2 = Touched | lyrics2 = instrumental | music2 = Colm \u{d3} C\u{ed}os\u{f3}ig\n\
            | title3 = When You Sleep | lyrics3 = Shields\n| title4 = Soon\n}}\n== Personnel ==\n* Kevin Shields \u{2013} guitar\n* Bilinda Butcher \u{2013} vocals\n";
        let tracks = read(page).unwrap().tracks;
        let writers: Vec<String> = tracks.iter().map(|song| song.writers.join(", ")).collect();
        assert_eq!(writers, ["Bilinda Butcher", "Colm \u{d3} C\u{ed}os\u{f3}ig", "Kevin Shields", "Kevin Shields"]);
    }

    #[test]
    fn a_page_without_the_box_is_not_an_album() {
        assert_eq!(read("{{Infobox film|name=X}} words"), None);
    }

    #[test]
    fn an_article_about_a_film_tells_of_its_music_in_one_section() {
        let page = "{{Infobox film|name=Office Party}}\n'''''Office Party''''' is a comedy film about a printer that nobody at the company can mend.\n\
            == Production ==\nIt was filmed in eleven weeks in an office block that stood empty at the time, with a real printer.\n\
            == Soundtrack ==\n{{Infobox album|name=Office Party: The Soundtrack|type=soundtrack|released=1999-02-18}}\nThe soundtrack came out a day before the film, with songs by a dozen different artists on it.\n\
            === Track listing ===\n{{Track listing|title1=Shove It|length1=4:09}}\n\
            === Reception ===\nCritics heard the soundtrack as the better half of the whole undertaking, and a few said so at length.\n\
            == Reception ==\nThe film did badly in cinemas and was seen by a great many people at home in the years after it.\n";
        let album = read(page).unwrap();
        assert!(album.is_a_part);
        assert_eq!((album.title.as_str(), album.tracks.len()), ("Office Party: The Soundtrack", 1));
        assert!(album.about.starts_with("The soundtrack came out"), "{}", album.about);
        assert_eq!(album.story.iter().map(|part| part.text.as_str()).collect::<Vec<_>>(), ["Critics heard the soundtrack as the better half of the whole undertaking, and a few said so at length."]);
        assert!(!read(PAGE).unwrap().is_a_part);
    }

    #[test]
    fn dates_as_far_as_they_go() {
        for (value, wanted) in [
            ("{{Start date|1997|5|21}}<br>(Japan)", "1997-05-21"),
            ("21 May 1997 (Japan), 16 June 1997", "1997-05-21"),
            ("May 21st, 1997", "1997-05-21"),
            ("Spring 1968", "1968"),
            ("March 1968", "1968-03"),
            ("{{Film date|2026|10}}", "2026-10"),
        ] {
            assert_eq!(date(value).as_deref(), Some(wanted), "{value}");
        }
        assert_eq!(date("TBA"), None);
    }

    #[test]
    fn sides_and_discs_number_on() {
        let page = "{{Infobox album|name=A}}{{Track listing|headline=Side one|title1=A|title2=B}}{{Track listing|headline=Side two|title1=C}}";
        assert_eq!(read(page).unwrap().tracks.iter().map(|s| (s.disc, s.number)).collect::<Vec<_>>(), [(0, 1), (0, 2), (0, 3)]);
        let page = "{{Infobox album|name=A}}{{Track listing|headline=Disc one|title1=A}}{{Track listing|headline=Disc two|title1=C}}{{Track listing|headline=Deluxe edition|title1=D}}";
        assert_eq!(read(page).unwrap().tracks.iter().map(|s| (s.disc, s.number)).collect::<Vec<_>>(), [(1, 1), (2, 1)]);
    }
}
