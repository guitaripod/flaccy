//! Adds text frames to the ID3v2 tag at the start of an MP3, and takes the same
//! ones out again. Every frame that is there stays as it is, byte for byte, and
//! the padding takes up the difference so the audio need not move. Tags of
//! version 2.3 and 2.4 are understood; one with an extended header, a footer or
//! unsynchronised bytes is refused rather than guessed at.

use flaccy_shared::flac_tag::replace_head;
use std::fs::File;
use std::io::Read;
use std::path::Path;

/// The bytes before the frames.
const HEADER: usize = 10;

/// The room a tag gets that had to grow, so that the next change fits.
const SPARE_ROOM: usize = 1024;

/// A text frame: one of ID3's own, or a `TXXX` with a name.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextFrame<'a> {
    Known([u8; 4]),
    Named(&'a str),
    /// The year, which 2.3 and 2.4 keep in different frames.
    Year,
}

/// Why a tag was left alone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Id3Error {
    Unreadable,
    Unsupported,
    Unwritable,
}

/// Adds `added` after the frames the file has.
pub fn append(path: &Path, added: &[(TextFrame<'_>, &str)]) -> Result<(), Id3Error> {
    rewrite(path, |tag| {
        let mut frames = tag.frames.clone();
        frames.extend(added.iter().map(|(frame, text)| encoded(tag.version, *frame, text)));
        frames
    })
}

/// Takes out the frames `append` put in, each only where it still says the same.
pub fn take_back(path: &Path, added: &[(TextFrame<'_>, &str)]) -> Result<(), Id3Error> {
    rewrite(path, |tag| {
        let gone: Vec<Vec<u8>> = added.iter().map(|(frame, text)| encoded(tag.version, *frame, text)).collect();
        tag.frames.iter().filter(|frame| !gone.contains(frame)).cloned().collect()
    })
}

/// Whether the tag of the file is of a kind this can rewrite.
pub fn check(path: &Path) -> Result<(), Id3Error> {
    let mut song = File::open(path).map_err(|_| Id3Error::Unreadable)?;
    read(&mut song).map(|_| ())
}

struct Tag {
    version: u8,
    frames: Vec<Vec<u8>>,
    /// How many bytes the tag takes up in the file, 0 for a file without one.
    length: usize,
}

fn rewrite(path: &Path, chosen: impl Fn(&Tag) -> Vec<Vec<u8>>) -> Result<(), Id3Error> {
    let mut song = File::open(path).map_err(|_| Id3Error::Unreadable)?;
    let tag = read(&mut song)?;
    let frames = chosen(&tag);
    if frames == tag.frames {
        return Ok(());
    }
    let mut body = frames.concat();
    let room = tag.length.saturating_sub(HEADER);
    let length = if body.len() <= room { room } else { body.len() + SPARE_ROOM };
    if length >= 1 << 28 {
        return Err(Id3Error::Unsupported);
    }
    body.resize(length, 0);
    let mut head = vec![b'I', b'D', b'3', tag.version, 0, 0];
    head.extend(synchsafe(length as u32));
    head.extend(body);
    replace_head(path, song, tag.length, &head).map_err(|_| Id3Error::Unwritable)
}

fn read(song: &mut File) -> Result<Tag, Id3Error> {
    let mut header = Vec::new();
    song.take(HEADER as u64).read_to_end(&mut header).map_err(|_| Id3Error::Unreadable)?;
    if !header.starts_with(b"ID3") {
        return Ok(Tag { version: 3, frames: vec![], length: 0 });
    }
    let [_, _, _, version, _, flags, size @ ..] = header.as_slice() else {
        return Err(Id3Error::Unsupported);
    };
    if !matches!(version, 3 | 4) || *flags != 0 {
        return Err(Id3Error::Unsupported);
    }
    let length = from_synchsafe(size).ok_or(Id3Error::Unsupported)?;
    let mut body = Vec::new();
    song.take(length as u64).read_to_end(&mut body).map_err(|_| Id3Error::Unreadable)?;
    if body.len() < length {
        return Err(Id3Error::Unsupported);
    }
    Ok(Tag { version: *version, frames: frames(*version, &body)?, length: HEADER + length })
}

/// The frames of a tag as they stand in the file, up to its padding.
fn frames(version: u8, body: &[u8]) -> Result<Vec<Vec<u8>>, Id3Error> {
    let mut frames = Vec::new();
    let mut rest = body;
    while rest.first().is_some_and(|byte| *byte != 0) {
        let header = rest.get(..HEADER).ok_or(Id3Error::Unsupported)?;
        if !header[..4].iter().all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit()) {
            return Err(Id3Error::Unsupported);
        }
        let size = &header[4..8];
        let size = if version == 4 {
            from_synchsafe(size).ok_or(Id3Error::Unsupported)?
        } else {
            size.iter().fold(0, |sum, byte| sum << 8 | usize::from(*byte))
        };
        let frame = rest.get(..HEADER + size).ok_or(Id3Error::Unsupported)?;
        frames.push(frame.to_vec());
        rest = &rest[HEADER + size..];
    }
    if rest.iter().any(|byte| *byte != 0) {
        return Err(Id3Error::Unsupported);
    }
    Ok(frames)
}

fn encoded(version: u8, frame: TextFrame<'_>, text: &str) -> Vec<u8> {
    let (id, name) = match frame {
        TextFrame::Known(id) => (id, None),
        TextFrame::Year if version == 4 => (*b"TDRC", None),
        TextFrame::Year => (*b"TYER", None),
        TextFrame::Named(name) => (*b"TXXX", Some(name)),
    };
    let is_plain = text.is_ascii() && name.is_none_or(str::is_ascii);
    let encoding = match (is_plain, version) {
        (true, _) => 0,
        (false, 4) => 3,
        (false, _) => 1,
    };
    let write = |text: &str| -> Vec<u8> {
        if encoding == 1 {
            [0xFF, 0xFE].into_iter().chain(text.encode_utf16().flat_map(u16::to_le_bytes)).collect()
        } else {
            text.as_bytes().to_vec()
        }
    };
    let mut payload = vec![encoding];
    if let Some(name) = name {
        payload.extend(write(name));
        payload.extend(if encoding == 1 { &[0, 0][..] } else { &[0][..] });
    }
    payload.extend(write(text));
    let size = payload.len() as u32;
    let mut out = id.to_vec();
    out.extend(if version == 4 { synchsafe(size) } else { size.to_be_bytes() });
    out.extend([0, 0]);
    out.extend(payload);
    out
}

fn synchsafe(value: u32) -> [u8; 4] {
    [21, 14, 7, 0].map(|shift| (value >> shift & 0x7F) as u8)
}

fn from_synchsafe(bytes: &[u8]) -> Option<usize> {
    bytes.iter().all(|byte| *byte < 0x80).then(|| bytes.iter().fold(0, |sum, byte| sum << 7 | usize::from(*byte)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    const AUDIO: &[u8] = &[0xFF, 0xFB, 0x90, 0x64, 1, 2, 3, 4, 0, 0, 9];
    const BPM: TextFrame<'static> = TextFrame::Known(*b"TBPM");

    fn song(name: &str, head: &[u8]) -> PathBuf {
        let path = std::env::temp_dir().join(format!("flaccy-id3-frames-{}-{name}.mp3", std::process::id()));
        std::fs::write(&path, [head, AUDIO].concat()).unwrap();
        path
    }

    fn tag(version: u8, flags: u8, frames: &[Vec<u8>], padding: usize) -> Vec<u8> {
        let mut body = frames.concat();
        body.resize(body.len() + padding, 0);
        let mut out = vec![b'I', b'D', b'3', version, 0, flags];
        out.extend(synchsafe(body.len() as u32));
        out.extend(body);
        out
    }

    #[test]
    fn frames_go_into_the_padding_and_come_out_again() {
        for version in [3, 4] {
            let title = encoded(version, TextFrame::Known(*b"TIT2"), "Kämpfer");
            let before = tag(version, 0, &[title.clone(), encoded(version, TextFrame::Named("Mine"), "x")], 300);
            let path = song(&format!("padding-{version}"), &before);
            let added = [(BPM, "128"), (TextFrame::Named("ENERGYLEVEL"), "7"), (TextFrame::Year, "1999")];
            append(&path, &added).unwrap();
            let after = std::fs::read(&path).unwrap();
            assert_eq!(after.len(), before.len() + AUDIO.len());
            assert!(after.ends_with(AUDIO));
            assert_eq!(after[HEADER..HEADER + title.len()], title);
            let year: &[u8] = if version == 4 { b"TDRC" } else { b"TYER" };
            assert!(after.windows(4).any(|part| part == year));
            take_back(&path, &added).unwrap();
            assert_eq!(std::fs::read(&path).unwrap(), [before.as_slice(), AUDIO].concat());
            std::fs::remove_file(path).unwrap();
        }
    }

    #[test]
    fn a_full_tag_grows_and_a_file_without_one_gets_one() {
        let full = song("full", &tag(4, 0, &[encoded(4, TextFrame::Known(*b"TIT2"), "Song")], 0));
        let bare = song("bare", &[]);
        for path in [full, bare] {
            append(&path, &[(BPM, "90")]).unwrap();
            let first = std::fs::read(&path).unwrap();
            assert!(first.ends_with(AUDIO));
            assert!(first.windows(4).any(|part| part == b"TBPM"));
            append(&path, &[(TextFrame::Known(*b"TKEY"), "Am")]).unwrap();
            assert_eq!(std::fs::read(&path).unwrap().len(), first.len());
            std::fs::remove_file(path).unwrap();
        }
    }

    #[test]
    fn a_frame_somebody_changed_since_stays() {
        let path = song("changed", &tag(3, 0, &[encoded(3, BPM, "140")], 50));
        let before = std::fs::read(&path).unwrap();
        take_back(&path, &[(BPM, "128")]).unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), before);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn tags_that_are_not_understood_are_left_alone() {
        let title = encoded(3, TextFrame::Known(*b"TIT2"), "Song");
        let mut overlong = title.clone();
        overlong[6] = 0x7F;
        let mut behind_padding = tag(3, 0, std::slice::from_ref(&title), 20);
        *behind_padding.last_mut().unwrap() = 7;
        let odd = [
            tag(2, 0, &[], 10),
            tag(3, 0x80, std::slice::from_ref(&title), 10),
            tag(4, 0x40, &[], 10),
            tag(3, 0, &[overlong], 0),
            behind_padding,
            b"ID3".to_vec(),
        ];
        for (number, head) in odd.iter().enumerate() {
            let path = song(&format!("odd-{number}"), head);
            let before = std::fs::read(&path).unwrap();
            assert_eq!(append(&path, &[(BPM, "128")]), Err(Id3Error::Unsupported), "{number}");
            assert_eq!(std::fs::read(&path).unwrap(), before);
            std::fs::remove_file(path).unwrap();
        }
    }
}
