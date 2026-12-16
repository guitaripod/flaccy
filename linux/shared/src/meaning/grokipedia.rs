use super::text::clip;
use crate::lyrics::{clean_title, lead_artist};
use serde::{Deserialize, Serialize};

/// How many search results are weighed before giving up on an article.
pub const SEARCH_LIMIT: usize = 50;
/// UTF-16 units kept of the article's introduction, of each section, and of
/// everything handed to the model as background.
pub const LEAD_LIMIT: usize = 1_500;
pub const SECTION_LIMIT: usize = 2_000;
pub const BACKGROUND_LIMIT: usize = 3_000;
/// The most sections of an article shown beside its introduction.
pub const MOST_SECTIONS: usize = 3;

/// Words in a section heading that promise the song's meaning or making.
const MEANING_WORDS: [&str; 24] = [
    "background",
    "composition",
    "concept",
    "content",
    "inspiration",
    "inspirations",
    "interpretation",
    "interpretations",
    "lyric",
    "lyrical",
    "lyrics",
    "meaning",
    "meanings",
    "message",
    "origin",
    "origins",
    "song",
    "story",
    "subject",
    "theme",
    "themes",
    "writing",
    "written",
    "narrative",
];

/// Words that mark a heading as about the record's life after it was made,
/// which win over a meaning word in the same heading.
const OFF_TOPIC_WORDS: [&str; 30] = [
    "accolades",
    "awards",
    "bibliography",
    "certification",
    "certifications",
    "chart",
    "charts",
    "controversy",
    "cover",
    "covers",
    "credits",
    "critical",
    "culture",
    "format",
    "formats",
    "legacy",
    "links",
    "listing",
    "live",
    "notes",
    "parodies",
    "performances",
    "personnel",
    "reception",
    "references",
    "release",
    "remixes",
    "sales",
    "versions",
    "video",
];

/// One `== Heading ==` part of an article's plain text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Section {
    pub heading: String,
    pub level: usize,
    pub body: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct StorySection {
    pub heading: String,
    pub body: String,
}

/// What Grokipedia says about a song: the introduction and the sections about
/// its meaning and making, cut to size, with where they came from.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SongStory {
    pub article: String,
    pub url: String,
    pub language: String,
    pub lead: String,
    pub sections: Vec<StorySection>,
}

/// The song a recording is a version of, for finding writing about it: a
/// leading track number removed, then the lyrics query's cleaning, then every
/// bracketed group and a dashed suffix ("- Live", "- Radio Edit"). A live take
/// or a remix means what the song means.
pub fn song_title(title: &str) -> String {
    let cleaned = clean_title(strip_track_number(title.trim()));
    let ungrouped = remove_groups(&cleaned);
    let undashed = [" - ", " \u{2013} ", " \u{2014} "]
        .iter()
        .filter_map(|separator| ungrouped.find(separator))
        .min()
        .map_or(ungrouped.as_str(), |index| &ungrouped[..index]);
    let collapsed = undashed.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.is_empty() {
        cleaned
    } else {
        collapsed
    }
}

/// What to search Grokipedia for.
pub fn search_terms(title: &str, artist: &str) -> String {
    format!("{} {} song", song_title(title), lead_artist(artist))
}

/// Whether an article title is the song's own: its title less a trailing
/// disambiguation reads as the song's title, and a qualifier that names
/// another work type is refused.
pub fn title_matches(article: &str, title: &str) -> bool {
    let (base, qualifier) = split_disambiguation(article);
    if tokens(base) != tokens(&song_title(title)) {
        return false;
    }
    let qualifier = tokens(qualifier);
    let about_song = qualifier.iter().any(|word| word == "song" || word == "single");
    let off_topic = qualifier.iter().any(|word| {
        matches!(
            word.as_str(),
            "album" | "book" | "episode" | "ep" | "film" | "game" | "novel" | "series" | "soundtrack"
        )
    });
    !off_topic || about_song
}

/// Whether a parsed article is about a song by `artist`.
pub fn confirms_song(story: &SongStory, artist: &str) -> bool {
    let lead = tokens(&story.lead);
    let wanted = tokens(&lead_artist(artist));
    if wanted.is_empty() {
        return false;
    }
    let song_words = [
        "anthem", "ballad", "composition", "recording", "single", "song", "songs", "track",
        "tune",
    ];
    contains_run(&lead, &wanted) && lead.iter().any(|word| song_words.contains(&word.as_str()))
}

/// The article's markdown as the `== Heading ==` plain text the story parser
/// reads: links become their words, citations vanish, and the page title is
/// left out.
pub fn plain_from_markdown(markdown: &str) -> String {
    let mut out = String::new();
    let mut paragraph = String::new();
    for raw in markdown.lines() {
        let line = raw.trim();
        if line.is_empty() {
            flush_paragraph(&mut out, &mut paragraph);
            continue;
        }
        if let Some((level, heading)) = markdown_heading(line) {
            flush_paragraph(&mut out, &mut paragraph);
            if level == 1 {
                continue;
            }
            let heading = clean_inline(heading);
            if heading.is_empty() {
                continue;
            }
            if level == 2 {
                out.push_str(&format!("== {heading} ==\n"));
            } else {
                out.push_str(&heading);
                out.push('\n');
            }
            continue;
        }
        if line.starts_with('|') && line.ends_with('|') {
            flush_paragraph(&mut out, &mut paragraph);
            if let Some(row) = table_row(line) {
                out.push_str(&row);
                out.push('\n');
            }
            continue;
        }
        if let Some(item) = list_item(line) {
            flush_paragraph(&mut out, &mut paragraph);
            let item = clean_inline(item);
            if !item.is_empty() {
                out.push_str(&item);
                out.push('\n');
            }
            continue;
        }
        let cleaned = clean_inline(line);
        if cleaned.is_empty() {
            continue;
        }
        if !paragraph.is_empty() {
            paragraph.push(' ');
        }
        paragraph.push_str(&cleaned);
    }
    flush_paragraph(&mut out, &mut paragraph);
    out
}

fn flush_paragraph(out: &mut String, paragraph: &mut String) {
    if paragraph.is_empty() {
        return;
    }
    out.push_str(paragraph);
    out.push('\n');
    paragraph.clear();
}

fn markdown_heading(line: &str) -> Option<(usize, &str)> {
    let level = line.chars().take_while(|&character| character == '#').count();
    if level == 0 {
        return None;
    }
    let heading = line[level..].strip_prefix(' ')?.trim().trim_end_matches('#').trim();
    (!heading.is_empty()).then_some((level, heading))
}

fn table_row(line: &str) -> Option<String> {
    if line.chars().all(|character| matches!(character, '|' | '-' | ':' | ' ')) {
        return None;
    }
    let cells: Vec<String> = line
        .trim_matches('|')
        .split('|')
        .map(|cell| clean_inline(cell.trim()))
        .filter(|cell| !cell.is_empty())
        .collect();
    if cells.is_empty() {
        None
    } else {
        Some(cells.join(" · "))
    }
}

fn list_item(line: &str) -> Option<&str> {
    for marker in ["- ", "* ", "+ "] {
        if let Some(item) = line.strip_prefix(marker) {
            return Some(item);
        }
    }
    let digits = line.chars().take_while(char::is_ascii_digit).count();
    if digits == 0 {
        return None;
    }
    let rest = &line[digits..];
    rest.strip_prefix(". ").or_else(|| rest.strip_prefix(") "))
}

fn clean_inline(text: &str) -> String {
    let characters: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut index = 0;
    while index < characters.len() {
        if characters[index] == '!' && characters.get(index + 1) == Some(&'[') {
            if let Some((_, end)) = link_at(&characters, index + 1) {
                index = end;
                continue;
            }
        }
        if characters[index] == '[' {
            if let Some((label, end)) = link_at(&characters, index) {
                out.push_str(&clean_inline(&label));
                index = end;
                continue;
            }
        }
        match characters[index] {
            '*' | '`' => {}
            value => out.push(value),
        }
        index += 1;
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn link_at(characters: &[char], open: usize) -> Option<(String, usize)> {
    let mut close = open + 1;
    while close < characters.len() && characters[close] != ']' {
        close += 1;
    }
    if characters.get(close) != Some(&']') || characters.get(close + 1) != Some(&'(') {
        return None;
    }
    let mut depth = 1usize;
    let mut end = close + 2;
    while end < characters.len() {
        match characters[end] {
            '(' => depth += 1,
            ')' => {
                depth -= 1;
                if depth == 0 {
                    let label: String = characters[open + 1..close].iter().collect();
                    return Some((label, end + 1));
                }
            }
            _ => {}
        }
        end += 1;
    }
    None
}

/// Splits the plain text the client builds from an article's markdown into
/// its introduction and its sections, each a list of paragraphs.
pub fn parse_extract(extract: &str) -> (Vec<String>, Vec<Section>) {
    let mut lead = Vec::new();
    let mut sections: Vec<Section> = Vec::new();
    for line in extract.lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some((level, heading)) = heading_of(line) {
            sections.push(Section {
                heading,
                level,
                body: Vec::new(),
            });
            continue;
        }
        match sections.last_mut() {
            Some(section) => section.body.push(line.to_string()),
            None => lead.push(line.to_string()),
        }
    }
    (lead, sections)
}

/// Whether a section heading promises what the song means or how it was made.
pub fn is_meaning_heading(heading: &str) -> bool {
    let words = tokens(heading);
    words.iter().any(|word| MEANING_WORDS.contains(&word.as_str()))
        && !words.iter().any(|word| OFF_TOPIC_WORDS.contains(&word.as_str()))
}

/// The story an article tells: its introduction, and with `with_sections` (an
/// English article, whose headings can be read) up to `MOST_SECTIONS` sections
/// about the song's meaning, each cut to size. `None` when nothing is left.
pub fn story(
    article: &str,
    url: &str,
    language: &str,
    extract: &str,
    with_sections: bool,
) -> Option<SongStory> {
    let (lead, sections) = parse_extract(extract);
    let lead = clip(&as_strs(&lead), LEAD_LIMIT);
    let sections: Vec<StorySection> = if with_sections {
        sections
            .iter()
            .filter(|section| !section.body.is_empty() && is_meaning_heading(&section.heading))
            .take(MOST_SECTIONS)
            .map(|section| StorySection {
                heading: section.heading.clone(),
                body: clip(&as_strs(&section.body), SECTION_LIMIT),
            })
            .filter(|section| !section.body.is_empty())
            .collect()
    } else {
        Vec::new()
    };
    if lead.is_empty() && sections.is_empty() {
        return None;
    }
    Some(SongStory {
        article: article.to_string(),
        url: url.to_string(),
        language: language.to_string(),
        lead,
        sections,
    })
}

/// The story as one passage for the model, sections introduced by their
/// headings, cut to `BACKGROUND_LIMIT`.
pub fn background(story: &SongStory) -> String {
    let mut paragraphs: Vec<String> = story
        .lead
        .split("\n\n")
        .map(str::to_string)
        .collect();
    for section in &story.sections {
        let mut parts = section.body.split("\n\n");
        if let Some(first) = parts.next() {
            paragraphs.push(format!("{}: {first}", section.heading));
        }
        paragraphs.extend(parts.map(str::to_string));
    }
    clip(&as_strs(&paragraphs), BACKGROUND_LIMIT)
}

fn as_strs(paragraphs: &[String]) -> Vec<&str> {
    paragraphs.iter().map(String::as_str).collect()
}

/// `== Heading ==` at any depth, as its depth and text.
fn heading_of(line: &str) -> Option<(usize, String)> {
    let level = line.chars().take_while(|&c| c == '=').count();
    if level < 2 || !line.ends_with(&"=".repeat(level)) || line.chars().count() <= level * 2 {
        return None;
    }
    let inner = line[level..line.len() - level].trim();
    if inner.is_empty() {
        return None;
    }
    Some((level, inner.to_string()))
}

/// Lowercased runs of letters and digits, the way titles and descriptions are
/// compared.
fn tokens(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|part| !part.is_empty())
        .map(str::to_string)
        .collect()
}

fn contains_run(haystack: &[String], needle: &[String]) -> bool {
    !needle.is_empty() && haystack.windows(needle.len()).any(|window| window == needle)
}

/// "Kim (song)" as "Kim" and "song"; a title without a trailing group as
/// itself and nothing.
fn split_disambiguation(title: &str) -> (&str, &str) {
    let trimmed = title.trim();
    if trimmed.ends_with(')') {
        if let Some(open) = trimmed.rfind(" (") {
            return (&trimmed[..open], &trimmed[open + 2..trimmed.len() - 1]);
        }
    }
    (trimmed, "")
}

/// "09 - Song" and "9. Song" as "Song"; a number that is the title's own
/// first word ("99 Problems") stays.
fn strip_track_number(title: &str) -> &str {
    let digits = title.chars().take_while(char::is_ascii_digit).count();
    if digits == 0 || digits > 3 {
        return title;
    }
    let rest = title[digits..].trim_start();
    let Some(after) = rest.strip_prefix(['-', '.']) else {
        return title;
    };
    if !after.starts_with(char::is_whitespace) {
        return title;
    }
    let after = after.trim_start();
    if after.is_empty() {
        title
    } else {
        after
    }
}

/// The text with every top-level `(…)` or `[…]` group removed; a group that
/// never closes is kept as written.
fn remove_groups(text: &str) -> String {
    let characters: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut index = 0;
    while index < characters.len() {
        let character = characters[index];
        if character == '(' || character == '[' {
            if let Some(close) = matching_close(&characters, index) {
                index = close + 1;
                continue;
            }
        }
        out.push(character);
        index += 1;
    }
    out
}

fn matching_close(characters: &[char], open: usize) -> Option<usize> {
    let mut depth = 0i32;
    for (offset, character) in characters[open..].iter().enumerate() {
        match character {
            '(' | '[' => depth += 1,
            ')' | ']' => {
                depth -= 1;
                if depth == 0 {
                    return Some(open + offset);
                }
            }
            _ => {}
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_recording_is_searched_for_as_the_song_it_is_a_version_of() {
        assert_eq!(song_title("Smells Like Teen Spirit (Remastered 2021)"), "Smells Like Teen Spirit");
        assert_eq!(song_title("When I'm Gone (Album Version (Explicit))"), "When I'm Gone");
        assert_eq!(song_title("09 - Flashing Lights feat. Dwele"), "Flashing Lights");
        assert_eq!(song_title("9. Breed"), "Breed");
        assert_eq!(song_title("A Small Victory (Live In Munich 1992)"), "A Small Victory");
        assert_eq!(song_title("Play - INFANCTUS Remix"), "Play");
        assert_eq!(song_title("99 Problems"), "99 Problems");
        assert_eq!(song_title("1-800-273-8255"), "1-800-273-8255");
        assert_eq!(song_title("(Untitled)"), "(Untitled)");
    }

    #[test]
    fn the_search_names_the_song_its_lead_artist_and_the_word_song() {
        assert_eq!(
            search_terms("Mo Money Mo Problems (Feat. Mase & Puff Daddy)", "The Notorious B.I.G. feat. Mase"),
            "Mo Money Mo Problems The Notorious B.I.G. song"
        );
    }

    #[test]
    fn a_title_match_welcomes_a_song_and_refuses_another_work_type() {
        assert!(title_matches("Smells Like Teen Spirit", "Smells Like Teen Spirit"));
        assert!(title_matches("Kim (song)", "Kim"));
        assert!(title_matches("Nightmare (Avenged Sevenfold song)", "Nightmare"));
        assert!(!title_matches("Nightmare (Avenged Sevenfold album)", "Nightmare"));
        assert!(!title_matches("Smells Like Nirvana", "Smells Like Teen Spirit"));
        assert!(!title_matches("Half-Breed (song)", "Breed"));
    }

    #[test]
    fn a_song_must_name_the_artist_and_a_song_word_in_its_lead() {
        let story = |lead: &str| SongStory {
            article: "Breed".into(),
            url: "u".into(),
            language: "en".into(),
            lead: lead.into(),
            sections: Vec::new(),
        };
        assert!(confirms_song(&story("\"Breed\" is a song by Nirvana."), "Nirvana"));
        assert!(!confirms_song(&story("\"Breed\" is a song by Nirvana."), "Pearl Jam"));
        assert!(!confirms_song(&story("Breed is an album by Nirvana."), "Nirvana"));
        assert!(confirms_song(&story("\"Yesterday\" is a ballad by the Beatles."), "The Beatles"));
    }

    #[test]
    fn markdown_becomes_plain_story_text_without_links_or_citations() {
        let markdown = "# Breed (song)\n\n\"Breed\" is a song by [Nirvana](/page/Nirvana).[](https://example.com/a_(b))\n\n## Writing and recording\n\n### Early development\n\nIt began at [Smart Studios](/page/Smart_Studios).\n\n- First item\n- Second item\n\n| Col | Other |\n|-----|-------|\n| A | B |\n";
        let plain = plain_from_markdown(markdown);
        assert!(plain.contains("\"Breed\" is a song by Nirvana."));
        assert!(plain.contains("== Writing and recording =="));
        assert!(plain.contains("Early development"));
        assert!(plain.contains("It began at Smart Studios."));
        assert!(plain.contains("First item"));
        assert!(plain.contains("A · B"));
        assert!(!plain.contains("example.com"));
        assert!(!plain.contains("(/page/"));
        assert!(!plain.contains("# Breed (song)"));
    }

    const EXTRACT: &str = "\"Breed\" is a song by Nirvana.\nIt was written by Kurt Cobain.\n\n\n== Early history ==\nOriginally titled \"Imodium\".\n\n\n== Composition ==\n\n\n=== Music ===\nA driving riff.\n\n\n=== Lyrics ===\nThe lyrics mock suburban conformity.\nCobain called it a joke.\n\n\n== Release and reception ==\nIt charted.\n\n\n== Song meaning ==\nA second take.\n\n\n== Themes ==\nA third.\n\n\n== Lyrical content ==\nA fourth that is never shown.\n\n\n== References ==\n";

    #[test]
    fn an_extract_splits_into_its_introduction_and_sections() {
        let (lead, sections) = parse_extract(EXTRACT);
        assert_eq!(lead, vec!["\"Breed\" is a song by Nirvana.", "It was written by Kurt Cobain."]);
        let headings: Vec<(&str, usize)> = sections
            .iter()
            .map(|section| (section.heading.as_str(), section.level))
            .collect();
        assert_eq!(
            headings,
            vec![
                ("Early history", 2),
                ("Composition", 2),
                ("Music", 3),
                ("Lyrics", 3),
                ("Release and reception", 2),
                ("Song meaning", 2),
                ("Themes", 2),
                ("Lyrical content", 2),
                ("References", 2),
            ]
        );
        assert_eq!(sections[3].body, vec!["The lyrics mock suburban conformity.", "Cobain called it a joke."]);
        assert!(sections[1].body.is_empty());
    }

    #[test]
    fn headings_about_meaning_are_kept_and_the_records_afterlife_is_not() {
        for heading in ["Background", "Writing and recording", "Lyrics and interpretation", "Song", "Composition and lyrics"] {
            assert!(is_meaning_heading(heading), "{heading}");
        }
        for heading in ["Music video", "Release and reception", "Charts", "Live performances", "Covers of the song", "Music", "In popular culture"] {
            assert!(!is_meaning_heading(heading), "{heading}");
        }
    }

    #[test]
    fn a_story_keeps_the_introduction_and_the_first_three_meaning_sections_with_text() {
        let story = story("Breed (song)", "https://grokipedia.com/page/Breed_(song)", "en", EXTRACT, true)
            .expect("a story");
        assert_eq!(story.lead, "\"Breed\" is a song by Nirvana.\n\nIt was written by Kurt Cobain.");
        let headings: Vec<&str> = story.sections.iter().map(|section| section.heading.as_str()).collect();
        assert_eq!(headings, vec!["Lyrics", "Song meaning", "Themes"]);
        assert_eq!(story.sections[0].body, "The lyrics mock suburban conformity.\n\nCobain called it a joke.");
    }

    #[test]
    fn a_story_without_sections_is_the_introduction_alone() {
        let story = story("Breed", "u", "de", EXTRACT, false).expect("a story");
        assert!(story.sections.is_empty());
        assert!(super::story("x", "u", "en", "== Only ==\n", true).is_none());
    }

    #[test]
    fn the_background_names_each_section_and_stays_within_its_limit() {
        let story = story("Breed", "u", "en", EXTRACT, true).expect("a story");
        assert_eq!(
            background(&story),
            "\"Breed\" is a song by Nirvana.\n\nIt was written by Kurt Cobain.\n\nLyrics: The lyrics mock suburban conformity.\n\nCobain called it a joke.\n\nSong meaning: A second take.\n\nThemes: A third."
        );
        let long = SongStory {
            article: "a".into(),
            url: "u".into(),
            language: "en".into(),
            lead: "word ".repeat(1_000),
            sections: Vec::new(),
        };
        assert!(super::super::utf16_len(&background(&long)) <= BACKGROUND_LIMIT);
    }

    #[test]
    fn a_story_round_trips_through_json() {
        let story = story("Breed", "u", "en", EXTRACT, true).expect("a story");
        let json = serde_json::to_string(&story).expect("encodes");
        assert_eq!(serde_json::from_str::<SongStory>(&json).expect("decodes"), story);
    }
}
