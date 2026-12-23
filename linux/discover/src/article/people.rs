//! Reads who made an album and what each of them did.

use std::sync::LazyLock;

use flaccy_shared::discover::details::{Part, Person};
use regex::Regex;

use super::story::shortened;
use crate::wikitext::{self, plain_line, Section};

const MOST_PEOPLE: usize = 36;

/// Who is on the record and what they did, from its personnel lists.
pub fn people(sections: &[Section]) -> Vec<Person> {
    const HEADINGS: &[&str] = &["personnel", "credits", "musicians", "line-up", "lineup", "line up", "contributors"];
    let mut found: Vec<Person> = Vec::new();
    let mut inside = None;
    for section in sections {
        let heading = section.heading.to_lowercase();
        let is_personnel = HEADINGS.iter().any(|word| heading.contains(word));
        match inside {
            Some(level) if section.level <= level && !is_personnel => inside = None,
            None if is_personnel => inside = Some(section.level),
            _ => {}
        }
        if inside.is_none() {
            continue;
        }
        read_people(section.text, part_of(&heading, Part::Player), &mut found);
    }
    found.sort_by_key(|person| match person.part {
        Part::Player => 0,
        Part::Guest => 1,
        Part::Desk => 2,
    });
    found.truncate(MOST_PEOPLE);
    found
}

/// Which part of the work a heading in a personnel list stands over.
fn part_of(heading: &str, current: Part) -> Part {
    const DESK: &[&str] = &["technical", "production", "engineer", "design", "artwork", "visual", "management", "recording", "mixing", "imagery", "crew", "staff", "packaging", "studio"];
    const GUEST: &[&str] = &["additional", "guest", "featured", "featuring", "session", "orchestra", "choir", "string", "horn"];
    const PLAYER: &[&str] = &["band", "musicians", "performers", "performance", "vocals", "personnel", "credits", "members"];
    if DESK.iter().any(|word| heading.contains(word)) {
        Part::Desk
    } else if GUEST.iter().any(|word| heading.contains(word)) {
        Part::Guest
    } else if PLAYER.iter().any(|word| heading.contains(word)) {
        Part::Player
    } else {
        current
    }
}

fn read_people(text: &str, start: Part, found: &mut Vec<Person>) {
    let mut part = start;
    let bare = wikitext::without_references(text);
    for line in bare.lines() {
        let trimmed = line.trim();
        let bullets = trimmed.bytes().take_while(|b| matches!(b, b'*' | b'#')).count();
        if bullets == 0 {
            let words = plain_line(trimmed);
            if !words.is_empty() && words.chars().count() < 60 {
                part = part_of(&words.to_lowercase(), part);
            }
            continue;
        }
        let Some(person) = person(&plain_line(&trimmed[bullets..]), part) else { continue };
        if !found.iter().any(|known| known.name == person.name && known.part == person.part) {
            found.push(person);
        }
    }
}

/// "Marshall Vore – drums, percussion (1, 3)" as a person: the name, and what
/// they did without the numbers of the songs they did it on.
fn person(line: &str, part: Part) -> Option<Person> {
    static SONGS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\s*[\(\[](?:(?:all|tracks?|songs?|on|discs?|except|bonus|side)\b[^)\]]*|[\s\d,.;:\u{2013}\-&]*(?:and|to|except)?[\s\d,.;:\u{2013}\-&]*)[\)\]]").unwrap());
    let (name, did) = [" \u{2013} ", " \u{2014} ", " - ", " \u{2212} ", ": "].iter().filter_map(|dash| line.find(dash).map(|at| (at, dash.len()))).min().map(|(at, length)| (&line[..at], &line[at + length..]))?;
    let name = name.trim().trim_matches('"').trim();
    let length = name.chars().count();
    if !(2..=48).contains(&length) || name.contains(" and ") && length > 40 || !name.chars().next().is_some_and(|c| c.is_uppercase() || !c.is_ascii()) {
        return None;
    }
    let did = SONGS.replace_all(did, "").trim().trim_matches([',', ';', '.']).trim().to_string();
    let part = if part == Part::Player && is_desk_work(&did) { Part::Desk } else { part };
    Some(Person { name: name.to_string(), did: shortened(&did, 90), part })
}

/// Whether everything someone did was behind the desk, for the lists that do
/// not set the players apart.
fn is_desk_work(did: &str) -> bool {
    const WORK: &[&str] = &["produc", "engineer", "mix", "master", "design", "photograph", "art direction", "artwork", "record", "a&r", "liner", "cover", "layout", "compil", "editing", "programm", "arrange", "assistant", "management", "executive", "illustration"];
    const PLAYS: &[&str] = &["vocal", "guitar", "bass", "drum", "piano", "keyboard", "synth", "strings", "violin", "cello", "sax", "trumpet", "percussion", "organ", "flute", "harmonica", "rap", "sing", "turntable", "horn", "programming"];
    let did = did.to_lowercase();
    !did.is_empty() && WORK.iter().any(|word| did.contains(word)) && !PLAYS.iter().any(|word| did.contains(word))
}
