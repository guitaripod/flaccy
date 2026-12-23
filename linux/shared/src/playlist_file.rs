//! A playlist another player wrote: its name and its songs, in the order it
//! keeps them.
//!
//! Reads M3U and M3U8, which list one path a line, often below an `#EXTINF`
//! line that says how long the song plays and what it is called, and PLS, which
//! numbers its paths, names and lengths. What the file is called does not
//! matter, only what it holds. Mirrors
//! `Core/FlaccyCore/Sources/FlaccyCore/Playlists/PlaylistFile.swift`; both
//! halves replay `Fixtures/playlist-file-golden.json`.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use crate::remote::percent_decode;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlaylistFile {
    pub name: String,
    pub entries: Vec<Entry>,
}

/// One song of the list: where the other player had it, what it called it and
/// how many seconds it plays. The path is empty for a song the file names
/// without saying where it is.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Entry {
    pub path: String,
    pub label: Option<String>,
    pub seconds: Option<i64>,
}

impl Entry {
    /// The name of the song's file without its extension, and the folder it lies
    /// in.
    fn file(&self) -> (String, Option<String>) {
        let spelled = decoded(&self.path).unwrap_or_else(|| self.path.clone());
        let mut parts = spelled.split(['/', '\\']).filter(|part| !["", ".", ".."].contains(part));
        let name = without_extension(parts.next_back().unwrap_or(&spelled)).to_owned();
        (name, parts.next_back().filter(|folder| !folder.ends_with(':')).map(str::to_owned))
    }
}

/// What to call each of `entries` that a library does not have: its label, or
/// its file's name. A name that is only a number, or that another of the files
/// has too, comes with the folder it lies in: "CD2/01 Intro".
pub fn shown_names(entries: &[&Entry]) -> Vec<String> {
    let mut places: HashMap<String, &str> = HashMap::new();
    let mut shared = HashSet::new();
    for entry in entries.iter().filter(|entry| entry.label.is_none()) {
        let (name, _) = entry.file();
        if places.get(&name).is_some_and(|place| *place != entry.path) {
            shared.insert(name);
        } else {
            places.insert(name, &entry.path);
        }
    }
    let named = |entry: &&Entry| match (&entry.label, entry.file()) {
        (Some(label), _) => label.clone(),
        (None, (name, Some(folder))) if shared.contains(&name) || !name.contains(char::is_alphabetic) => {
            format!("{folder}/{name}")
        }
        (None, (name, _)) => name,
    };
    entries.iter().map(named).collect()
}

/// `path` with its `%20`s read, or `None` when it holds none or is no address.
pub fn decoded(path: &str) -> Option<String> {
    path.contains('%').then(|| percent_decode(path)).flatten()
}

/// What the files it reads are called.
pub const EXTENSIONS: [&str; 3] = ["m3u", "m3u8", "pls"];

/// No list of songs comes near this many bytes, so a file that is larger was
/// picked by mistake.
pub const LARGEST_FILE: usize = 16 << 20;

/// Every way to read the file, the likeliest first: one for text in Unicode,
/// which is what players write today, and one for each code page an older player
/// may have used, because such a file does not say which and only the right one
/// finds its songs. None when the file is no playlist.
pub fn readings(data: &[u8], file_name: &str) -> Vec<PlaylistFile> {
    if data.len() > LARGEST_FILE {
        return Vec::new();
    }
    texts(data).iter().filter_map(|text| read(text, file_name)).collect()
}

/// The list in `text`, or `None` for text that is something else: a web page, an
/// XSPF or iTunes library in XML, or JSON.
fn read(text: &str, file_name: &str) -> Option<PlaylistFile> {
    let lines: Vec<&str> = text.split(['\n', '\r']).map(str::trim).filter(|line| !line.is_empty()).collect();
    let Some(first) = lines.first() else {
        return Some(PlaylistFile { name: name_of_file(file_name), entries: Vec::new() });
    };
    if first.starts_with(['<', '{']) {
        return None;
    }
    if dropping("[playlist]", first).is_some() {
        return Some(PlaylistFile { name: name_of_file(file_name), entries: numbered(&lines) });
    }
    let (name, entries) = listed(&lines);
    Some(PlaylistFile { name: name.unwrap_or_else(|| name_of_file(file_name)), entries })
}

/// The songs of an M3U: each line that is no comment is a path, described by the
/// `#EXTINF` line above it. An `#EXTINF` that no path follows still names a song,
/// as a player that writes "#1 Crush.mp3" under one means to.
fn listed(lines: &[&str]) -> (Option<String>, Vec<Entry>) {
    let mut name = None;
    let mut entries = Vec::new();
    let mut described = Entry::default();
    let mut settle = |path: &str, described: Entry| {
        if !path.is_empty() || described.label.is_some() {
            entries.push(Entry { path: path.to_owned(), ..described });
        }
    };
    for line in lines {
        if let Some(info) = dropping("#EXTINF:", line) {
            settle("", std::mem::take(&mut described));
            described = Entry { path: String::new(), label: label(info), seconds: seconds(info) };
        } else if let Some(title) = dropping("#PLAYLIST:", line) {
            name = if title.is_empty() { name } else { Some(shortened(title)) };
        } else if !line.starts_with('#') {
            settle(line, std::mem::take(&mut described));
        }
    }
    settle("", described);
    (name, entries)
}

/// The songs of a PLS: `File1`, `Title1` and `Length1` belong together, whatever
/// order the lines come in.
fn numbered(lines: &[&str]) -> Vec<Entry> {
    let mut paths: BTreeMap<i64, &str> = BTreeMap::new();
    let mut labels: BTreeMap<i64, &str> = BTreeMap::new();
    let mut lengths: BTreeMap<i64, &str> = BTreeMap::new();
    for line in lines {
        let Some((key, value)) = line.split_once('=').map(|(key, value)| (key.trim(), value.trim())) else {
            continue;
        };
        for (word, values) in [("File", &mut paths), ("Title", &mut labels), ("Length", &mut lengths)] {
            let number = dropping(word, key).and_then(|number| number.parse().ok());
            if let Some(number) = number.filter(|_| !value.is_empty()) {
                values.insert(number, value);
            }
        }
    }
    let numbers: BTreeSet<i64> = paths.keys().chain(labels.keys()).copied().collect();
    let owned = |value: Option<&&str>| value.map(|text| text.to_string());
    numbers
        .iter()
        .map(|number| Entry {
            path: owned(paths.get(number)).unwrap_or_default(),
            label: owned(labels.get(number)),
            seconds: lengths.get(number).and_then(|length| seconds(length)),
        })
        .collect()
}

/// What follows the comma that ends the length and its attributes (`215
/// group="A, B",Artist - Title`), or `None` for nothing. A quotation mark that
/// never closes hides no comma.
fn label(info: &str) -> Option<String> {
    let mut is_quoted = false;
    let comma = info
        .find(|c| {
            is_quoted ^= c == '"';
            c == ',' && !is_quoted
        })
        .or_else(|| info.find(','))?;
    let label = info[comma + 1..].trim();
    (!label.is_empty()).then(|| label.to_owned())
}

/// The whole seconds `text` begins with, or `None` for the 0 and -1 that players
/// write when they do not know.
fn seconds(text: &str) -> Option<i64> {
    let digits = text.bytes().take_while(u8::is_ascii_digit).count();
    text[..digits].parse().ok().filter(|seconds| *seconds > 0)
}

/// `text` without `start`, trimmed, or `None` when it begins with something
/// else. Capitals do not matter.
fn dropping<'t>(start: &str, text: &'t str) -> Option<&'t str> {
    let (head, rest) = text.split_at_checked(start.len())?;
    head.eq_ignore_ascii_case(start).then(|| rest.trim())
}

fn name_of_file(file_name: &str) -> String {
    let name = without_extension(file_name).trim();
    if name.is_empty() {
        "Playlist".to_owned()
    } else {
        shortened(name)
    }
}

/// A name no longer than a person would give a playlist.
fn shortened(name: &str) -> String {
    name.chars().take(200).collect()
}

/// `file` without its extension: two to five letters and digits after the last
/// dot, one of them a letter, so "Mr. Brightside" and "Vol. 2" keep all of
/// theirs.
pub fn without_extension(file: &str) -> &str {
    match file.rsplit_once('.') {
        Some((name, ending))
            if !name.is_empty()
                && (2..=5).contains(&ending.len())
                && ending.bytes().all(|byte| byte.is_ascii_alphanumeric())
                && ending.bytes().any(|byte| byte.is_ascii_alphabetic()) =>
        {
            name
        }
        _ => file,
    }
}

/// The file as text in every way it may be meant. Bytes that are no UTF-8 are
/// read in each code page; a file with a zero byte that no byte order mark
/// explains is no text.
fn texts(bytes: &[u8]) -> Vec<String> {
    match bytes {
        [0xEF, 0xBB, 0xBF, text @ ..] => vec![String::from_utf8_lossy(text).into_owned()],
        [0xFF, 0xFE, text @ ..] => vec![utf16(text, u16::from_le_bytes)],
        [0xFE, 0xFF, text @ ..] => vec![utf16(text, u16::from_be_bytes)],
        _ if bytes.contains(&0) => Vec::new(),
        _ => match std::str::from_utf8(bytes) {
            Ok(text) => vec![text.to_owned()],
            Err(_) => CODE_PAGES.iter().map(|page| in_code_page(bytes, page)).collect(),
        },
    }
}

fn utf16(bytes: &[u8], unit: fn([u8; 2]) -> u16) -> String {
    let units: Vec<u16> = bytes.chunks_exact(2).map(|pair| unit([pair[0], pair[1]])).collect();
    String::from_utf16_lossy(&units)
}

fn in_code_page(bytes: &[u8], page: &str) -> String {
    let upper: Vec<char> = page.chars().collect();
    bytes
        .iter()
        .map(|&byte| if byte < 0x80 { char::from(byte) } else { upper[usize::from(byte) - 0x80] })
        .collect()
}

/// The upper halves of the code pages older players wrote in: Windows in Western
/// Europe, the classic Mac, which iTunes kept to, and Windows in Cyrillic.
const CODE_PAGES: [&str; 3] = [
    concat!(
        "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8D}Ž\u{8F}\u{90}‘’“”•–—˜™š›œ\u{9D}žŸ\u{A0}¡¢£¤¥¦§¨©ª«¬\u{AD}®¯°±²³´µ¶·¸¹º»¼½¾¿",
        "ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ",
    ),
    concat!(
        "ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø",
        "¿¡¬√ƒ≈∆«»…\u{A0}ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\u{F8FF}ÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ",
    ),
    concat!(
        "ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u{98}™љ›њќћџ\u{A0}ЎўЈ¤Ґ¦§Ё©Є«¬\u{AD}®Ї°±Ііґµ¶·ё№є»јЅѕї",
        "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя",
    ),
];

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn golden() -> Value {
        serde_json::from_str(include_str!(
            "../../../Core/FlaccyCore/Tests/FlaccyCoreTests/Fixtures/playlist-file-golden.json"
        ))
        .unwrap()
    }

    fn entry(json: &Value) -> Entry {
        Entry {
            path: json[0].as_str().unwrap().to_owned(),
            label: json[1].as_str().map(str::to_owned),
            seconds: json[2].as_i64(),
        }
    }

    /// The bytes of a file the golden cases hold in base64.
    fn decoded_base64(text: &str) -> Vec<u8> {
        let digits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let bits: Vec<u32> = text.trim_end_matches('=').chars().map(|c| digits.find(c).unwrap() as u32).collect();
        bits.chunks(4)
            .flat_map(|chunk| {
                let word = chunk.iter().fold(0, |word, bits| word << 6 | bits) << (6 * (4 - chunk.len()));
                word.to_be_bytes()[1..chunk.len()].to_vec()
            })
            .collect()
    }

    #[test]
    fn every_file_is_read_as_the_other_player_meant_it() {
        let golden = golden();
        let files = golden["files"].as_array().unwrap();
        assert!(files.len() > 15);
        for file in files {
            let data = match file["base64"].as_str() {
                Some(text) => decoded_base64(text),
                None => file["text"].as_str().unwrap().as_bytes().to_vec(),
            };
            let expected: Vec<PlaylistFile> = file["playlists"]
                .as_array()
                .unwrap()
                .iter()
                .map(|list| PlaylistFile {
                    name: list["name"].as_str().unwrap().to_owned(),
                    entries: list["entries"].as_array().unwrap().iter().map(entry).collect(),
                })
                .collect();
            assert_eq!(readings(&data, file["file"].as_str().unwrap()), expected, "{}", file["about"]);
        }
    }

    #[test]
    fn a_song_the_library_lacks_is_called_by_its_label_or_its_file() {
        for list in golden()["names"].as_array().unwrap() {
            let entries: Vec<Entry> = list["entries"].as_array().unwrap().iter().map(entry).collect();
            let names = shown_names(&entries.iter().collect::<Vec<_>>());
            assert_eq!(serde_json::json!(names), list["names"], "{}", list["about"]);
        }
    }

    #[test]
    fn a_file_too_large_to_be_a_list_is_not_read() {
        let mut longest = vec![b'a'; LARGEST_FILE - 9];
        longest.extend_from_slice(b"a/1.flac\n");
        assert_eq!(readings(&longest, "x.m3u").len(), 1);
        longest.push(b'b');
        assert_eq!(readings(&longest, "x.m3u"), Vec::new());
    }
}
