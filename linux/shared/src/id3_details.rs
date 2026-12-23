//! The dates and genres in the ID3v2 tag of an MP3, as whoever tagged it wrote
//! them. Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/ID3Details.swift`.
//!
//! The readers Flaccy is built on each lose something here. AVFoundation keeps
//! only the first genre of a list, and lofty turns the date a video was put
//! online (`20150612`) into `2015-06-12`, which then passes for the year of the
//! music. So this one tag is read by hand, all three versions of it.

use crate::song_details::{self, SongDetails};

/// Longer than any date or list of genres. A longer text is stepped over.
const LONGEST_TEXT: u64 = 64 * 1024;

/// The longest tag that is taken into memory at once, which only one written so
/// that no byte of it looks like audio needs.
const LONGEST_TAG: u64 = 32 * 1024 * 1024;

/// How much text is kept of one tag. What says no more by then is no tag that a
/// person wrote.
const MOST_TEXT: u64 = 1024 * 1024;

const MOST_FRAMES: usize = 4096;

mod tag_flag {
    pub const UNSYNCHRONISED: u8 = 0x80;
    pub const EXTENDED: u8 = 0x40;
}

/// What the ID3v2 tag at the start of a file states, or `None` when the file does
/// not open with one. `read(offset, length)` returns up to `length` bytes from
/// `offset` on, fewer only at the end of the file.
pub fn read(read: &mut dyn FnMut(u64, usize) -> Vec<u8>) -> Option<SongDetails> {
    let fields = Tag::open(read)?.fields();
    Some(song_details::stated(fields.iter().map(|(name, text)| (name.as_str(), text.as_str()))))
}

/// The frames of a tag: read from the file one at a time, or held whole when the
/// bytes had to be put right first.
struct Tag<'a> {
    version: u8,
    flags: u8,
    length: u64,
    held: Option<Vec<u8>>,
    read: &'a mut dyn FnMut(u64, usize) -> Vec<u8>,
}

/// One frame's name and where its content lies.
struct Frame {
    name: String,
    flags: u8,
    start: u64,
    length: u64,
}

impl<'a> Tag<'a> {
    const HEADER: u64 = 10;

    fn open(read: &'a mut dyn FnMut(u64, usize) -> Vec<u8>) -> Option<Self> {
        let header = read(0, Self::HEADER as usize);
        if header.len() < Self::HEADER as usize || !header.starts_with(b"ID3") || !(2..=4).contains(&header[3]) {
            return None;
        }
        let (version, flags) = (header[3], header[5]);
        let mut length = seven_bit_number(&header[6..10]);
        let mut held = None;
        if version < 4 && flags & tag_flag::UNSYNCHRONISED != 0 {
            let bytes = resynchronised(&read(Self::HEADER, length.min(LONGEST_TAG) as usize));
            length = bytes.len() as u64;
            held = Some(bytes);
        }
        Some(Tag { version, flags, length, held, read })
    }

    /// The bytes from `offset` in the tag's body on, fewer where the tag ends.
    fn bytes(&mut self, offset: u64, count: u64) -> Vec<u8> {
        let count = count.min(self.length.saturating_sub(offset));
        if count == 0 {
            return Vec::new();
        }
        match &self.held {
            Some(body) => body[offset as usize..(offset + count) as usize].to_vec(),
            None => (self.read)(Self::HEADER + offset, count as usize),
        }
    }

    /// Every text that may say something about a date or a genre, by the name of
    /// its frame or, for a frame a tagger named itself, by that name.
    fn fields(&mut self) -> Vec<(String, String)> {
        let mut fields = Vec::new();
        let mut room = MOST_TEXT;
        let mut offset = self.length_of_extended_header();
        for _ in 0..MOST_FRAMES {
            let Some(frame) = self.frame(offset) else { break };
            offset = frame.start.saturating_add(frame.length);
            let is_named_by_tagger = matches!(frame.name.as_str(), "TXXX" | "TXX");
            if frame.length > LONGEST_TEXT.min(room) || !(is_named_by_tagger || song_details::is_wanted(&frame.name)) {
                continue;
            }
            let content = self.bytes(frame.start, frame.length);
            let mut texts = self.content(content, frame.flags).map(|content| texts(&content)).unwrap_or_default().into_iter();
            let name = if is_named_by_tagger { texts.next().unwrap_or_default() } else { frame.name };
            if !song_details::is_wanted(&name) {
                continue;
            }
            room -= frame.length;
            fields.extend(texts.map(|text| (name.clone(), text)));
        }
        fields
    }

    fn length_of_extended_header(&mut self) -> u64 {
        if self.version == 2 || self.flags & tag_flag::EXTENDED == 0 {
            return 0;
        }
        let size = self.bytes(0, 4);
        if self.version == 3 {
            4 + number(&size)
        } else {
            seven_bit_number(&size)
        }
    }

    /// The frame whose header stands at `offset`, or `None` where the frames end.
    fn frame(&mut self, offset: u64) -> Option<Frame> {
        let is_short = self.version == 2;
        let (name_length, header_length) = if is_short { (3, 6) } else { (4, 10) };
        let header = self.bytes(offset, header_length as u64);
        if header.len() < header_length || !is_frame_name(&header[..name_length]) {
            return None;
        }
        let start = offset + header_length as u64;
        let size = &header[name_length..header_length.min(8)];
        Some(Frame {
            name: String::from_utf8_lossy(&header[..name_length]).into_owned(),
            flags: if is_short { 0 } else { header[9] },
            start,
            length: if self.version == 4 { self.length_of_frame(size, start) } else { number(size) },
        })
    }

    /// Version 2.4 writes a length in seven bits to a byte, which iTunes did not
    /// for years. The two differ from 128 bytes on, and only the right one leads
    /// to another frame or to the end.
    fn length_of_frame(&mut self, size: &[u8], start: u64) -> u64 {
        let (written, plain) = (seven_bit_number(size), number(size));
        if size.iter().any(|byte| byte & 0x80 != 0) || (written != plain && !self.is_boundary(start + written) && self.is_boundary(start + plain)) {
            plain
        } else {
            written
        }
    }

    /// Whether a frame may end at `offset`: the tag ends there, or padding or
    /// another frame begins.
    fn is_boundary(&mut self, offset: u64) -> bool {
        let next = self.bytes(offset, 4);
        offset == self.length || next.first() == Some(&0) || (next.len() == 4 && is_frame_name(&next))
    }

    /// The content of a frame without what its flags put around it, or `None`
    /// when it is compressed or encrypted.
    fn content(&self, mut content: Vec<u8>, flags: u8) -> Option<Vec<u8>> {
        let (closed, grouped, unsynchronised, measured) = match self.version {
            3 => (flags & 0xC0, flags & 0x20, 0, 0),
            4 => (flags & 0x0C, flags & 0x40, (flags & 0x02) | (self.flags & tag_flag::UNSYNCHRONISED), flags & 0x01),
            _ => (0, 0, 0, 0),
        };
        if closed != 0 {
            return None;
        }
        let around = usize::from(grouped != 0) + if measured != 0 { 4 } else { 0 };
        content.drain(..around.min(content.len()));
        Some(if unsynchronised != 0 { resynchronised(&content) } else { content })
    }
}

fn is_frame_name(bytes: &[u8]) -> bool {
    bytes.iter().all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit())
}

fn number(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0, |value, byte| value << 8 | u64::from(*byte))
}

fn seven_bit_number(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0, |value, byte| value << 7 | u64::from(byte & 0x7F))
}

/// The bytes before a zero was put behind every 0xFF, which keeps a player from
/// taking the tag for audio.
fn resynchronised(bytes: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(bytes.len());
    let mut last = 0;
    for byte in bytes {
        if *byte != 0 || last != 0xFF {
            out.push(*byte);
        }
        last = *byte;
    }
    out
}

/// The texts of a frame, which stand a zero apart: its first byte says how they
/// are written.
fn texts(content: &[u8]) -> Vec<String> {
    let Some((encoding, bytes)) = content.split_first() else { return Vec::new() };
    match encoding {
        0 => bytes.split(|byte| *byte == 0).map(|text| text.iter().map(|byte| char::from(*byte)).collect()).collect(),
        1 | 2 => wide_texts(bytes, *encoding == 2),
        3 => bytes.split(|byte| *byte == 0).map(|text| String::from_utf8_lossy(text).into_owned()).collect(),
        _ => Vec::new(),
    }
}

/// Texts in UTF-16. A mark in front of one says which byte of a letter comes
/// first, for it and for those behind it that have none.
fn wide_texts(bytes: &[u8], mut is_big_endian: bool) -> Vec<String> {
    let mut texts = Vec::new();
    let mut letters: Vec<u16> = Vec::new();
    for &pair in bytes.as_chunks::<2>().0 {
        if letters.is_empty() && matches!(pair, [0xFE, 0xFF] | [0xFF, 0xFE]) {
            is_big_endian = pair[0] == 0xFE;
            continue;
        }
        match if is_big_endian { u16::from_be_bytes(pair) } else { u16::from_le_bytes(pair) } {
            0 => texts.push(String::from_utf16_lossy(&std::mem::take(&mut letters))),
            letter => letters.push(letter),
        }
    }
    texts.push(String::from_utf16_lossy(&letters));
    texts
}

#[cfg(test)]
mod tests {
    use super::*;

    const PICTURE: usize = 300;

    fn details(file: &[u8]) -> Option<SongDetails> {
        read(&mut |offset, length| file.iter().skip(offset as usize).take(length).copied().collect())
    }

    fn said(file: &[u8]) -> (Option<String>, Option<String>) {
        let details = details(file).expect("a tag");
        (details.year, details.genre)
    }

    fn pair(year: &str, genre: &str) -> (Option<String>, Option<String>) {
        let some = |text: &str| (!text.is_empty()).then(|| text.to_string());
        (some(year), some(genre))
    }

    fn seven_bits(length: usize) -> [u8; 4] {
        [21, 14, 7, 0].map(|shift| (length >> shift & 0x7F) as u8)
    }

    fn frame(version: u8, name: &str, flags: u8, content: &[u8]) -> Vec<u8> {
        let length = content.len();
        let mut out = name.as_bytes().to_vec();
        match version {
            2 => out.extend(&(length as u32).to_be_bytes()[1..]),
            3 => out.extend((length as u32).to_be_bytes()),
            _ => out.extend(seven_bits(length)),
        }
        if version > 2 {
            out.extend([0, flags]);
        }
        out.extend(content);
        out
    }

    fn text(version: u8, name: &str, encoding: u8, bytes: &[u8]) -> Vec<u8> {
        frame(version, name, 0, &[&[encoding], bytes].concat())
    }

    fn latin(version: u8, name: &str, value: &str) -> Vec<u8> {
        text(version, name, 0, value.as_bytes())
    }

    fn picture(version: u8) -> Vec<u8> {
        frame(version, if version == 2 { "PIC" } else { "APIC" }, 0, &[0xFF; PICTURE])
    }

    /// A tag with `frames` and some padding, then what stands for the audio.
    fn file(version: u8, flags: u8, frames: &[Vec<u8>]) -> Vec<u8> {
        let body = [frames.concat(), vec![0; 32]].concat();
        [&b"ID3"[..], &[version, 0, flags], &seven_bits(body.len()), &body, &[0xFF, 0xFB, 0x90, 0x00]].concat()
    }

    #[test]
    fn t1_every_version_is_read_past_its_picture() {
        let v2 = file(2, 0, &[picture(2), latin(2, "TCO", "(17)"), latin(2, "TYE", "1992"), latin(2, "TOR", "1981")]);
        assert_eq!(said(&v2), pair("1981", "Rock"));
        let v3 = file(3, 0, &[latin(3, "TIT2", "A song"), picture(3), latin(3, "TCON", "(51)(39)"), latin(3, "TYER", "2004")]);
        assert_eq!(said(&v3), pair("2004", "Techno-Industrial; Noise"));
        let v4 = file(4, 0, &[picture(4), text(4, "TCON", 3, b"Rock\0Pop"), text(4, "TDRC", 3, b"1999-05-03")]);
        assert_eq!(said(&v4), pair("1999", "Rock; Pop"));
    }

    #[test]
    fn t2_a_field_the_tagger_named_counts_by_that_name() {
        let named = |name: &str| text(4, "TXXX", 3, format!("{name}\01975").as_bytes());
        assert_eq!(said(&file(4, 0, &[text(4, "TDRC", 3, b"2011"), named("originalyear")])), pair("1975", ""));
        assert_eq!(said(&file(4, 0, &[text(4, "TDRC", 3, b"2011"), named("MOOD")])), pair("2011", ""));
    }

    #[test]
    fn t3_the_day_a_video_went_online_is_no_year() {
        assert_eq!(said(&file(4, 0, &[text(4, "TCON", 3, b"Music"), text(4, "TDRC", 3, b"20150612")])), pair("", ""));
    }

    #[test]
    fn t4_each_way_of_writing_text_is_read() {
        let little: Vec<u8> = "\u{FEFF}\u{C9}lectro\0\u{FEFF}Dub".encode_utf16().flat_map(u16::to_le_bytes).collect();
        let marked_once: Vec<u8> = "\u{FEFF}\u{C9}lectro\0Dub".encode_utf16().flat_map(u16::to_be_bytes).collect();
        let big: Vec<u8> = "\u{C9}lectro\0Dub".encode_utf16().flat_map(u16::to_be_bytes).collect();
        for (encoding, bytes) in [(0, &b"\xC9lectro\0Dub"[..]), (1, &little), (1, &marked_once), (2, &big), (3, "\u{C9}lectro\0Dub".as_bytes())] {
            assert_eq!(said(&file(4, 0, &[text(4, "TCON", encoding, bytes)])), pair("", "\u{C9}lectro; Dub"), "{encoding}");
        }
        assert_eq!(said(&file(4, 0, &[text(4, "TCON", 9, b"Dub"), frame(4, "TDRC", 0, &[])])), pair("", ""));
    }

    #[test]
    fn t5_what_flags_put_around_a_frame_is_taken_off() {
        let genre = |version, flags, content: &[u8]| file(version, 0, &[frame(version, "TCON", flags, content), latin(version, "TYER", "1999")]);
        assert_eq!(said(&genre(3, 0x20, b"\x07\0Dub")), pair("1999", "Dub"));
        assert_eq!(said(&genre(4, 0x40, b"\x07\0Dub")), pair("1999", "Dub"));
        assert_eq!(said(&genre(4, 0x01, b"\0\0\0\x04\0Dub")), pair("1999", "Dub"));
        assert_eq!(said(&genre(4, 0x02, b"\0Dub\xFF\0")), pair("1999", "Dub\u{FF}"));
        assert_eq!(said(&genre(4, 0x02, b"\x01\xFF\0\xFED\0u\0b\0\xFF\0\0\0\0S\0k\0a\0")), pair("1999", "Dub\u{FF}; Ska"));
        for (version, flags) in [(3, 0x80), (3, 0x40), (4, 0x08), (4, 0x04)] {
            assert_eq!(said(&genre(version, flags, b"\0Dub")), pair("1999", ""), "{version} {flags}");
        }
    }

    #[test]
    fn t6_a_tag_kept_from_looking_like_audio_is_put_right_first() {
        let stuffed = |bytes: Vec<u8>| bytes.iter().flat_map(|byte| if *byte == 0xFF { vec![0xFF, 0] } else { vec![*byte] }).collect::<Vec<u8>>();
        let frames = [picture(3), latin(3, "TCON", "Dub"), latin(3, "TYER", "1999")].concat();
        assert_eq!(said(&file(3, 0x80, &[stuffed(frames)])), pair("1999", "Dub"));
        let whole = [frame(4, "APIC", 0x02, &stuffed(vec![0xFF; PICTURE])), text(4, "TCON", 0, b"Dub")].concat();
        assert_eq!(said(&file(4, 0x80, &[whole])), pair("", "Dub"));
    }

    #[test]
    fn t7_a_length_itunes_wrote_wrong_still_leads_to_the_next_frame() {
        let mut wrong = b"APIC".to_vec();
        wrong.extend((PICTURE as u32).to_be_bytes());
        wrong.extend([0, 0]);
        wrong.extend([0xFF; PICTURE]);
        assert_eq!(said(&file(4, 0, &[wrong.clone(), text(4, "TCON", 0, b"Dub")])), pair("", "Dub"));
        assert_eq!(said(&file(4, 0, &[text(4, "TCON", 0, b"Dub"), wrong])), pair("", "Dub"));
    }

    #[test]
    fn t8_an_extended_header_is_stepped_over() {
        let v3 = [&[0, 0, 0, 6, 0, 0, 0, 0, 0, 0][..], &latin(3, "TCON", "Dub")].concat();
        assert_eq!(said(&file(3, 0x40, &[v3])), pair("", "Dub"));
        let v4 = [&[0, 0, 0, 6, 1, 0][..], &latin(4, "TCON", "Dub")].concat();
        assert_eq!(said(&file(4, 0x40, &[v4])), pair("", "Dub"));
    }

    #[test]
    fn t9_a_file_without_a_tag_or_with_half_of_one_is_no_trouble() {
        assert_eq!(details(b""), None);
        assert_eq!(details(b"ID3"), None);
        assert_eq!(details(&[0xFF, 0xFB, 0x90, 0x00].repeat(8)), None);
        assert_eq!(details(b"ID3\x05\0\0\0\0\0\x10TCON\0\0\0\x04\0\0\0Dub"), None);
        let whole = file(4, 0, &[latin(4, "TDRC", "1999"), latin(4, "TCON", "Rock"), picture(4)]);
        for length in 10..whole.len() {
            details(&whole[..length]).expect("a tag");
        }
        let endless = [&b"ID3\x04\0\0\x7F\x7F\x7F\x7F"[..], &latin(4, "TCON", "Dub"), b"TDRC\x7F\x7F\x7F\x7F\0\0"].concat();
        assert_eq!(said(&endless), pair("", "Dub"));
        assert_eq!(details(&[&b"ID3\x03\0\x80\x7F\x7F\x7F\x7F"[..], &latin(3, "TCON", "Dub")].concat()).and_then(|said| said.genre).as_deref(), Some("Dub"));
    }

    #[test]
    fn t10_only_the_texts_that_count_are_read_from_the_file() {
        let song = file(4, 0, &[picture(4), latin(4, "TIT2", "A song"), latin(4, "TCON", "Dub"), latin(4, "TDRC", "1999")]);
        let mut longest = 0;
        let found = read(&mut |offset, length| {
            longest = longest.max(length);
            song.iter().skip(offset as usize).take(length).copied().collect()
        });
        assert_eq!(found.and_then(|found| found.genre).as_deref(), Some("Dub"));
        assert!(longest <= 10, "{longest}");
    }

    #[test]
    fn t11_a_tag_made_to_fill_the_memory_is_not_kept() {
        let long = |name: &str| text(4, "TXXX", 3, &[name.as_bytes(), b"\0", &vec![b'x'; 60 * 1024]].concat());
        let hostile = [vec![long("MOOD"); 40], vec![long("GENRE"); 40], vec![latin(4, "TDRC", "1999")]].concat();
        let song = file(4, 0, &hostile);
        let kept = Tag::open(&mut |offset, length| song.iter().skip(offset as usize).take(length).copied().collect()).expect("a tag").fields();
        assert!(kept.iter().all(|(name, _)| name != "MOOD"));
        assert!(kept.iter().map(|(_, text)| text.len() as u64).sum::<u64>() <= MOST_TEXT);
        assert_eq!(kept.last().map(|(name, text)| (name.as_str(), text.as_str())), Some(("TDRC", "1999")));
    }
}
