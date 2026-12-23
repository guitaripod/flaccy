//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/FlacTag.swift`.
//!
//! Reads and rewrites the VORBIS_COMMENT block of a FLAC file, leaving every
//! other metadata block and the audio bytes untouched. Only files that begin
//! with the `fLaC` magic are accepted; a leading ID3v2 tag is refused as
//! malformed. Both halves are pinned by tests asserting the same output bytes
//! for the same fixtures.

use crate::song_details::Field;
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

/// The FLAC Vorbis-comment fields Get Info edits, named as Vorbis comments
/// write them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum FlacTagKey {
    Title,
    Artist,
    Album,
    AlbumArtist,
    TrackNumber,
    DiscNumber,
    Date,
    Genre,
}

impl FlacTagKey {
    /// Every key in the order absent keys are appended.
    pub const ALL: [FlacTagKey; 8] = [
        FlacTagKey::Title,
        FlacTagKey::Artist,
        FlacTagKey::Album,
        FlacTagKey::AlbumArtist,
        FlacTagKey::TrackNumber,
        FlacTagKey::DiscNumber,
        FlacTagKey::Date,
        FlacTagKey::Genre,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            FlacTagKey::Title => "TITLE",
            FlacTagKey::Artist => "ARTIST",
            FlacTagKey::Album => "ALBUM",
            FlacTagKey::AlbumArtist => "ALBUMARTIST",
            FlacTagKey::TrackNumber => "TRACKNUMBER",
            FlacTagKey::DiscNumber => "DISCNUMBER",
            FlacTagKey::Date => "DATE",
            FlacTagKey::Genre => "GENRE",
        }
    }
}

/// Why a FLAC file's tags could not be read or rewritten.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlacTagError {
    NotFlac,
    Malformed,
    Unreadable,
    Unwritable,
}

const FLAC_MAGIC: &[u8] = b"fLaC";
const ID3_MAGIC: &[u8] = b"ID3";
const NEW_VENDOR: &[u8] = b"Flaccy";

/// Every comment as uppercase key to its values in file order. Empty when the
/// data is not a well-formed FLAC file or holds no readable VORBIS_COMMENT
/// block.
pub fn comments(data: &[u8]) -> BTreeMap<String, Vec<String>> {
    let Ok(parsed) = parse_flac(data) else {
        return BTreeMap::new();
    };
    let Some(block) = parsed.blocks.iter().find(|block| block.kind == 4) else {
        return BTreeMap::new();
    };
    let Ok(vorbis) = parse_vorbis_comment(block.payload) else {
        return BTreeMap::new();
    };
    let mut result: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for comment in &vorbis.comments {
        let Some((key, value)) = split_comment(comment) else {
            continue;
        };
        let (Ok(name), Ok(text)) = (
            String::from_utf8(uppercase_ascii(key)),
            String::from_utf8(value.to_vec()),
        ) else {
            continue;
        };
        result.entry(name).or_default().push(text);
    }
    result
}

/// The file's bytes with `changes` applied to its VORBIS_COMMENT block. Each
/// changed key loses every existing comment of that name,
/// case-insensitively; a non-nil, non-empty value lands where the first removed
/// occurrence was or, when the key was absent, after all existing comments in
/// `FlacTagKey::ALL` order. A changed date reaches the file's other dates as
/// well (`change_other_dates`). A file without a VORBIS_COMMENT block gains one
/// after its last metadata block, with vendor `Flaccy` and the last-block flag
/// moved to it.
pub fn applying(
    data: &[u8],
    changes: &[(FlacTagKey, Option<&str>)],
) -> Result<Vec<u8>, FlacTagError> {
    let parsed = parse_flac(data)?;
    for block in parsed.blocks.iter().filter(|block| block.kind == 4) {
        parse_vorbis_comment(block.payload)?;
    }
    let mut changed: BTreeMap<Vec<u8>, Option<Vec<u8>>> = BTreeMap::new();
    for (key, value) in changes {
        let replacement = match value {
            Some(text) if !text.is_empty() => {
                let name = key.as_str().as_bytes();
                let mut comment = Vec::with_capacity(name.len() + 1 + text.len());
                comment.extend_from_slice(name);
                comment.push(b'=');
                comment.extend_from_slice(text.as_bytes());
                Some(comment)
            }
            _ => None,
        };
        changed.insert(key.as_str().as_bytes().to_vec(), replacement);
    }
    let Some(comment_index) = parsed.blocks.iter().position(|block| block.kind == 4) else {
        let comments: Vec<&[u8]> = FlacTagKey::ALL
            .iter()
            .filter_map(|key| match changed.get(key.as_str().as_bytes()) {
                Some(Some(comment)) => Some(comment.as_slice()),
                _ => None,
            })
            .collect();
        let payload = encode_vorbis_comment(NEW_VENDOR, &comments)?;
        let mut output = Vec::with_capacity(data.len() + payload.len() + 4);
        output.extend_from_slice(&data[..4]);
        for block in &parsed.blocks {
            output.push(block.kind);
            append_block_length(&block.payload, &mut output)?;
            output.extend_from_slice(block.payload);
        }
        output.push(0x84);
        append_block_length(&payload, &mut output)?;
        output.extend_from_slice(&payload);
        output.extend_from_slice(parsed.audio);
        return Ok(output);
    };
    let block = &parsed.blocks[comment_index];
    let vorbis = parse_vorbis_comment(block.payload)?;
    change_other_dates(&vorbis.comments, &mut changed);
    let merged = merged_comments(&vorbis.comments, &changed);
    let slices: Vec<&[u8]> = merged.iter().map(Vec::as_slice).collect();
    let payload = encode_vorbis_comment(vorbis.vendor, &slices)?;
    let mut output = Vec::with_capacity(data.len() - block.payload.len() + payload.len());
    output.extend_from_slice(&data[..4]);
    for (index, existing) in parsed.blocks.iter().enumerate() {
        let header = (if existing.last { 0x80 } else { 0 }) | existing.kind;
        output.push(header);
        if index == comment_index {
            append_block_length(&payload, &mut output)?;
            output.extend_from_slice(&payload);
        } else {
            append_block_length(existing.payload, &mut output)?;
            output.extend_from_slice(existing.payload);
        }
    }
    output.extend_from_slice(parsed.audio);
    Ok(output)
}

/// Rewrites the FLAC file at `url` with `changes` applied. The new bytes are
/// written to a hidden temporary file in the same directory with the original
/// POSIX permissions, then renamed over `url`, so a failure leaves the original
/// file untouched. A non-FLAC or malformed file is refused before anything is
/// written.
pub fn write(url: &Path, changes: &[(FlacTagKey, Option<&str>)]) -> Result<(), FlacTagError> {
    let original = fs::read(url).map_err(|_| FlacTagError::Unreadable)?;
    let permissions = fs::metadata(url)
        .map(|metadata| metadata.permissions())
        .map_err(|_| FlacTagError::Unreadable)?;
    let updated = applying(&original, changes)?;
    let directory = match url.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        _ => Path::new("."),
    };
    let temporary = directory.join(format!(".flaccy-tag-{}.tmp", unique_name()));
    let result = write_temporary(&temporary, url, &updated, permissions);
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

fn unique_name() -> String {
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let sequence = COUNTER.fetch_add(1, Ordering::Relaxed);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    format!("{:x}-{:x}-{:x}", std::process::id(), nanos, sequence)
}

fn write_temporary(
    temporary: &Path,
    url: &Path,
    bytes: &[u8],
    permissions: fs::Permissions,
) -> Result<(), FlacTagError> {
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(temporary)
        .map_err(|_| FlacTagError::Unwritable)?;
    file.write_all(bytes)
        .map_err(|_| FlacTagError::Unwritable)?;
    drop(file);
    fs::set_permissions(temporary, permissions).map_err(|_| FlacTagError::Unwritable)?;
    fs::rename(temporary, url).map_err(|_| FlacTagError::Unwritable)
}

struct Block<'a> {
    kind: u8,
    last: bool,
    payload: &'a [u8],
}

struct ParsedFlac<'a> {
    blocks: Vec<Block<'a>>,
    audio: &'a [u8],
}

struct VorbisComment<'a> {
    vendor: &'a [u8],
    comments: Vec<&'a [u8]>,
}

fn parse_flac(data: &[u8]) -> Result<ParsedFlac<'_>, FlacTagError> {
    if data.starts_with(ID3_MAGIC) {
        return Err(FlacTagError::Malformed);
    }
    if !data.starts_with(FLAC_MAGIC) {
        return Err(FlacTagError::NotFlac);
    }
    let mut blocks = Vec::new();
    let mut offset = 4usize;
    loop {
        if data.len() - offset < 4 {
            return Err(FlacTagError::Malformed);
        }
        let header = data[offset];
        let last = header & 0x80 != 0;
        let kind = header & 0x7F;
        let length = usize::from(data[offset + 1]) << 16
            | usize::from(data[offset + 2]) << 8
            | usize::from(data[offset + 3]);
        let start = offset + 4;
        let end = start + length;
        if end > data.len() {
            return Err(FlacTagError::Malformed);
        }
        blocks.push(Block {
            kind,
            last,
            payload: &data[start..end],
        });
        offset = end;
        if last {
            return Ok(ParsedFlac {
                blocks,
                audio: &data[offset..],
            });
        }
    }
}

fn parse_vorbis_comment(payload: &[u8]) -> Result<VorbisComment<'_>, FlacTagError> {
    let mut cursor = 0usize;
    let vendor_length = read_u32_le(payload, &mut cursor)?;
    let vendor = take(payload, &mut cursor, vendor_length)?;
    let count = read_u32_le(payload, &mut cursor)?;
    if count > (payload.len() - cursor) / 4 {
        return Err(FlacTagError::Malformed);
    }
    let mut comments = Vec::with_capacity(count);
    for _ in 0..count {
        let length = read_u32_le(payload, &mut cursor)?;
        comments.push(take(payload, &mut cursor, length)?);
    }
    if cursor != payload.len() {
        return Err(FlacTagError::Malformed);
    }
    Ok(VorbisComment { vendor, comments })
}

fn read_u32_le(payload: &[u8], cursor: &mut usize) -> Result<usize, FlacTagError> {
    if payload.len() - *cursor < 4 {
        return Err(FlacTagError::Malformed);
    }
    let value = u32::from_le_bytes([
        payload[*cursor],
        payload[*cursor + 1],
        payload[*cursor + 2],
        payload[*cursor + 3],
    ]);
    *cursor += 4;
    Ok(value as usize)
}

fn take<'a>(
    payload: &'a [u8],
    cursor: &mut usize,
    length: usize,
) -> Result<&'a [u8], FlacTagError> {
    if payload.len() - *cursor < length {
        return Err(FlacTagError::Malformed);
    }
    let slice = &payload[*cursor..*cursor + length];
    *cursor += length;
    Ok(slice)
}

fn split_comment(comment: &[u8]) -> Option<(&[u8], &[u8])> {
    let separator = comment.iter().position(|byte| *byte == b'=')?;
    if separator == 0 {
        return None;
    }
    Some((&comment[..separator], &comment[separator + 1..]))
}

fn uppercase_ascii(bytes: &[u8]) -> Vec<u8> {
    bytes
        .iter()
        .map(|byte| {
            if (0x61..=0x7A).contains(byte) {
                byte - 0x20
            } else {
                *byte
            }
        })
        .collect()
}

/// A year stands in more than one field: the original date, which every client
/// believes first (`song_details`), the date, and the year or the release date
/// some taggers add. So a changed date goes into the original ones too, and a
/// cleared one takes them all away. Another device that reads the file would
/// otherwise go on with the old year.
fn change_other_dates(comments: &[&[u8]], changed: &mut BTreeMap<Vec<u8>, Option<Vec<u8>>>) {
    let date = FlacTagKey::Date.as_str().as_bytes();
    let Some(replacement) = changed.get(date).cloned() else {
        return;
    };
    for (name, _) in comments.iter().filter_map(|comment| split_comment(comment)) {
        let field = std::str::from_utf8(name).ok().and_then(Field::named);
        let name = uppercase_ascii(name);
        match (field, &replacement) {
            (Some(Field::OriginalDate), Some(comment)) => {
                changed.insert(name.clone(), Some([&name, &comment[date.len()..]].concat()));
            }
            (Some(Field::OriginalDate | Field::Date | Field::Year | Field::ReleaseDate), None) => {
                changed.insert(name, None);
            }
            _ => {}
        }
    }
}

fn merged_comments(
    comments: &[&[u8]],
    changed: &BTreeMap<Vec<u8>, Option<Vec<u8>>>,
) -> Vec<Vec<u8>> {
    let mut first_occurrence: BTreeMap<Vec<u8>, usize> = BTreeMap::new();
    for (index, comment) in comments.iter().enumerate() {
        if let Some((key, _)) = split_comment(comment) {
            let upper = uppercase_ascii(key);
            if changed.contains_key(&upper) && !first_occurrence.contains_key(&upper) {
                first_occurrence.insert(upper, index);
            }
        }
    }
    let mut result = Vec::with_capacity(comments.len() + changed.len());
    let mut emitted: BTreeSet<Vec<u8>> = BTreeSet::new();
    for (index, comment) in comments.iter().enumerate() {
        let Some((key, _)) = split_comment(comment) else {
            result.push(comment.to_vec());
            continue;
        };
        let upper = uppercase_ascii(key);
        let Some(replacement) = changed.get(&upper) else {
            result.push(comment.to_vec());
            continue;
        };
        if first_occurrence.get(&upper) != Some(&index) {
            continue;
        }
        if let Some(comment) = replacement {
            result.push(comment.clone());
            emitted.insert(upper);
        }
    }
    for key in FlacTagKey::ALL {
        let upper = key.as_str().as_bytes().to_vec();
        if emitted.contains(&upper) {
            continue;
        }
        if let Some(Some(replacement)) = changed.get(&upper) {
            result.push(replacement.clone());
        }
    }
    result
}

fn encode_vorbis_comment(vendor: &[u8], comments: &[&[u8]]) -> Result<Vec<u8>, FlacTagError> {
    let vendor_length = u32::try_from(vendor.len()).map_err(|_| FlacTagError::Unwritable)?;
    let comment_count = u32::try_from(comments.len()).map_err(|_| FlacTagError::Unwritable)?;
    let extra: usize = comments.iter().map(|comment| 4 + comment.len()).sum();
    let mut payload = Vec::with_capacity(8 + vendor.len() + extra);
    payload.extend_from_slice(&vendor_length.to_le_bytes());
    payload.extend_from_slice(vendor);
    payload.extend_from_slice(&comment_count.to_le_bytes());
    for comment in comments {
        let length = u32::try_from(comment.len()).map_err(|_| FlacTagError::Unwritable)?;
        payload.extend_from_slice(&length.to_le_bytes());
        payload.extend_from_slice(comment);
    }
    if payload.len() > 0xFF_FFFF {
        return Err(FlacTagError::Unwritable);
    }
    Ok(payload)
}

fn append_block_length(payload: &[u8], output: &mut Vec<u8>) -> Result<(), FlacTagError> {
    if payload.len() > 0xFF_FFFF {
        return Err(FlacTagError::Unwritable);
    }
    output.push(((payload.len() >> 16) & 0xFF) as u8);
    output.push(((payload.len() >> 8) & 0xFF) as u8);
    output.push((payload.len() & 0xFF) as u8);
    Ok(())
}

/// Mirrored by the tests in `Core/FlaccyCore/Tests/FlaccyCoreTests/FlacTagTests.swift`:
/// same fixtures, same golden output bytes.
#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;

    const SEEK_TABLE: [u8; 8] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00];
    const PICTURE: [u8; 10] = [0x00, 0x00, 0x00, 0x03, 0x66, 0x6F, 0x6F, 0xFF, 0xFE, 0x00];
    const PADDING: [u8; 4] = [0; 4];
    const AUDIO: [u8; 13] = [
        0xFF, 0xF8, 0x69, 0x18, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x80, 0x7F, 0x00,
    ];
    const VENDOR: &str = "Flaccy Test";
    const GOLDEN_COMMENTS: [&str; 6] = [
        "title=old",
        "ARTIST=a",
        "X-CUSTOM=Keep=Me",
        "artist=b",
        "ALBUM=alb",
        "TRACKNUMBER=5",
    ];

    const GOLDEN_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400006a0b000000466c61636379205465737406000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d6209000000414c42554d3d616c620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00";
    const BARE_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00";
    const UPDATE_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400006e0b000000466c616363792054657374050000000f0000005449544c453d4e6577205469746c65120000004152544953543d4f6e6c792041727469737410000000582d435553544f4d3d4b6565703d4d6509000000414c42554d3d616c620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00";
    const ADD_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400009c0b000000466c61636379205465737409000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d6209000000414c42554d3d616c620d000000545241434b4e554d4245523d3513000000414c42554d4152544953543d566172696f757309000000444154453d323032360a00000047454e52453d526f636b0600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00";
    const REMOVE_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210300000800000000000010000400005d0b000000466c61636379205465737405000000090000007469746c653d6f6c64080000004152544953543d6110000000582d435553544f4d3d4b6565703d4d65080000006172746973743d620d000000545241434b4e554d4245523d350600000a00000003666f6ffffe008100000400000000fff869180000deadbeef807f00";
    const BARE_ADD_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210600000a00000003666f6ffffe0001000004000000008400002906000000466c61636379020000000a0000005449544c453d536f6e6709000000444154453d32303236fff869180000deadbeef807f00";
    const BARE_EMPTY_HEX: &str = "664c614300000022000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20210600000a00000003666f6ffffe0001000004000000008400000e06000000466c6163637900000000fff869180000deadbeef807f00";

    fn stream_info() -> Vec<u8> {
        (0u8..34).collect()
    }

    fn block(kind: u8, payload: &[u8], last: bool) -> Vec<u8> {
        let mut out = vec![
            (if last { 0x80 } else { 0 }) | kind,
            ((payload.len() >> 16) & 0xFF) as u8,
            ((payload.len() >> 8) & 0xFF) as u8,
            (payload.len() & 0xFF) as u8,
        ];
        out.extend_from_slice(payload);
        out
    }

    fn le32(value: u32) -> [u8; 4] {
        value.to_le_bytes()
    }

    fn vorbis_comment(vendor: &str, comments: &[&str]) -> Vec<u8> {
        let raw: Vec<&[u8]> = comments.iter().map(|comment| comment.as_bytes()).collect();
        vorbis_comment_bytes(vendor.as_bytes(), &raw)
    }

    fn vorbis_comment_bytes(vendor: &[u8], comments: &[&[u8]]) -> Vec<u8> {
        let mut payload = Vec::new();
        payload.extend_from_slice(&(vendor.len() as u32).to_le_bytes());
        payload.extend_from_slice(vendor);
        payload.extend_from_slice(&(comments.len() as u32).to_le_bytes());
        for comment in comments {
            payload.extend_from_slice(&(comment.len() as u32).to_le_bytes());
            payload.extend_from_slice(comment);
        }
        payload
    }

    fn flac(blocks: &[(u8, Vec<u8>, bool)]) -> Vec<u8> {
        let mut out = b"fLaC".to_vec();
        for (kind, payload, last) in blocks {
            out.extend(block(*kind, payload, *last));
        }
        out.extend_from_slice(&AUDIO);
        out
    }

    fn golden_flac() -> Vec<u8> {
        flac(&[
            (0, stream_info(), false),
            (3, SEEK_TABLE.to_vec(), false),
            (4, vorbis_comment(VENDOR, &GOLDEN_COMMENTS), false),
            (6, PICTURE.to_vec(), false),
            (1, PADDING.to_vec(), true),
        ])
    }

    fn bare_flac() -> Vec<u8> {
        flac(&[
            (0, stream_info(), false),
            (6, PICTURE.to_vec(), false),
            (1, PADDING.to_vec(), true),
        ])
    }

    fn flac_with_raw_comment_payload(payload: &[u8]) -> Vec<u8> {
        flac(&[(0, stream_info(), false), (4, payload.to_vec(), true)])
    }

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    fn metadata_blocks(data: &[u8]) -> Option<(Vec<(u8, bool, Vec<u8>)>, Vec<u8>)> {
        if !data.starts_with(b"fLaC") {
            return None;
        }
        let mut offset = 4usize;
        let mut blocks = Vec::new();
        loop {
            if data.len() - offset < 4 {
                return None;
            }
            let header = data[offset];
            let last = header & 0x80 != 0;
            let kind = header & 0x7F;
            let length = usize::from(data[offset + 1]) << 16
                | usize::from(data[offset + 2]) << 8
                | usize::from(data[offset + 3]);
            let start = offset + 4;
            let end = start + length;
            if end > data.len() {
                return None;
            }
            blocks.push((kind, last, data[start..end].to_vec()));
            offset = end;
            if last {
                return Some((blocks, data[offset..].to_vec()));
            }
        }
    }

    fn contains_subsequence(haystack: &[u8], needle: &[u8]) -> bool {
        if needle.is_empty() || haystack.len() < needle.len() {
            return false;
        }
        (0..=haystack.len() - needle.len())
            .any(|start| &haystack[start..start + needle.len()] == needle)
    }

    fn expected_comments(entries: &[(&str, &[&str])]) -> BTreeMap<String, Vec<String>> {
        entries
            .iter()
            .map(|(key, values)| {
                (
                    key.to_string(),
                    values.iter().map(|value| value.to_string()).collect(),
                )
            })
            .collect()
    }

    fn entries(folder: &Path) -> Vec<String> {
        let mut names: Vec<String> = fs::read_dir(folder)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    fn mode(path: &Path) -> u32 {
        fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    struct TempFolder {
        path: PathBuf,
    }

    impl TempFolder {
        fn new() -> TempFolder {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let sequence = NEXT.fetch_add(1, Ordering::Relaxed);
            let nanos = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|duration| duration.as_nanos())
                .unwrap_or(0);
            let path = std::env::temp_dir().join(format!(
                ".flaccy-tag-tests-{}-{}-{}",
                std::process::id(),
                nanos,
                sequence
            ));
            fs::create_dir_all(&path).unwrap();
            TempFolder { path }
        }
    }

    impl Drop for TempFolder {
        fn drop(&mut self) {
            let _ = fs::set_permissions(&self.path, fs::Permissions::from_mode(0o755));
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    struct ModeGuard {
        path: PathBuf,
        mode: u32,
    }

    impl Drop for ModeGuard {
        fn drop(&mut self) {
            let _ = fs::set_permissions(&self.path, fs::Permissions::from_mode(self.mode));
        }
    }

    #[test]
    fn key_raw_values_and_order() {
        let names: Vec<&str> = FlacTagKey::ALL.iter().map(|key| key.as_str()).collect();
        assert_eq!(
            names,
            vec![
                "TITLE",
                "ARTIST",
                "ALBUM",
                "ALBUMARTIST",
                "TRACKNUMBER",
                "DISCNUMBER",
                "DATE",
                "GENRE",
            ]
        );
        assert_eq!(FlacTagKey::Title.as_str(), "TITLE");
    }

    #[test]
    fn fixture_matches_mirrored_golden_bytes() {
        assert_eq!(hex(&golden_flac()), GOLDEN_HEX);
        assert_eq!(hex(&bare_flac()), BARE_HEX);
    }

    #[test]
    fn comments_reads_case_insensitive_keys_in_file_order() {
        assert_eq!(
            comments(&golden_flac()),
            expected_comments(&[
                ("TITLE", &["old"]),
                ("ARTIST", &["a", "b"]),
                ("ALBUM", &["alb"]),
                ("TRACKNUMBER", &["5"]),
                ("X-CUSTOM", &["Keep=Me"]),
            ])
        );
        assert!(comments(&bare_flac()).is_empty());
    }

    #[test]
    fn update_existing_key_in_place() {
        let updated = applying(
            &golden_flac(),
            &[
                (FlacTagKey::Title, Some("New Title")),
                (FlacTagKey::Artist, Some("Only Artist")),
            ],
        )
        .unwrap();
        assert_eq!(hex(&updated), UPDATE_HEX);
        assert_eq!(
            comments(&updated),
            expected_comments(&[
                ("TITLE", &["New Title"]),
                ("ARTIST", &["Only Artist"]),
                ("X-CUSTOM", &["Keep=Me"]),
                ("ALBUM", &["alb"]),
                ("TRACKNUMBER", &["5"]),
            ])
        );
    }

    #[test]
    fn add_missing_keys_appends_in_case_order() {
        let updated = applying(
            &golden_flac(),
            &[
                (FlacTagKey::Genre, Some("Rock")),
                (FlacTagKey::Date, Some("2026")),
                (FlacTagKey::AlbumArtist, Some("Various")),
            ],
        )
        .unwrap();
        assert_eq!(hex(&updated), ADD_HEX);
        assert_eq!(
            comments(&updated),
            expected_comments(&[
                ("TITLE", &["old"]),
                ("ARTIST", &["a", "b"]),
                ("ALBUM", &["alb"]),
                ("ALBUMARTIST", &["Various"]),
                ("TRACKNUMBER", &["5"]),
                ("DATE", &["2026"]),
                ("GENRE", &["Rock"]),
                ("X-CUSTOM", &["Keep=Me"]),
            ])
        );
    }

    #[test]
    fn remove_key_with_nil_or_empty_string() {
        let golden = golden_flac();
        let removed_nil = applying(&golden, &[(FlacTagKey::Album, None)]).unwrap();
        let removed_empty = applying(&golden, &[(FlacTagKey::Album, Some(""))]).unwrap();
        assert_eq!(hex(&removed_nil), REMOVE_HEX);
        assert_eq!(removed_empty, removed_nil);
        assert!(!comments(&removed_nil).contains_key("ALBUM"));
        let removed_artist = applying(&golden, &[(FlacTagKey::Artist, None)]).unwrap();
        assert!(!comments(&removed_artist).contains_key("ARTIST"));
        assert_eq!(
            comments(&removed_artist).get("ALBUM").map(Vec::as_slice),
            Some(&["alb".to_string()][..])
        );
        assert_eq!(
            comments(&removed_artist).get("X-CUSTOM").map(Vec::as_slice),
            Some(&["Keep=Me".to_string()][..])
        );
    }

    #[test]
    fn a_changed_date_reaches_the_original_one_and_a_cleared_one_takes_every_date_along() {
        let dates = ["originalyear=1973", "TITLE=old", "DATE=2011-01-31", "ORIGINALDATE=1973-03-01", "YEAR=2011", "Release Date=2011-01-31"];
        let dated = flac_with_raw_comment_payload(&vorbis_comment(VENDOR, &dates));
        let changed = applying(&dated, &[(FlacTagKey::Date, Some("1975"))]).unwrap();
        let rest = [("TITLE", &["old"][..]), ("YEAR", &["2011"]), ("RELEASE DATE", &["2011-01-31"])];
        let dates = [("ORIGINALYEAR", &["1975"][..]), ("DATE", &["1975"]), ("ORIGINALDATE", &["1975"])];
        assert_eq!(comments(&changed), expected_comments(&[&rest[..], &dates].concat()));
        assert!(contains_subsequence(&changed, b"ORIGINALYEAR=1975\x09\0\0\0TITLE=old\x09\0\0\0DATE=1975"));

        let cleared = applying(&dated, &[(FlacTagKey::Date, None)]).unwrap();
        assert_eq!(comments(&cleared), expected_comments(&[("TITLE", &["old"])]));
        let untouched = applying(&dated, &[(FlacTagKey::Genre, Some("Rock"))]).unwrap();
        assert_eq!(comments(&untouched).get("ORIGINALDATE"), comments(&dated).get("ORIGINALDATE"));
    }

    #[test]
    fn no_comment_block_gains_one_with_last_flag_moved() {
        let bare = bare_flac();
        let updated = applying(
            &bare,
            &[
                (FlacTagKey::Date, Some("2026")),
                (FlacTagKey::Title, Some("Song")),
            ],
        )
        .unwrap();
        assert_eq!(hex(&updated), BARE_ADD_HEX);
        assert_eq!(
            comments(&updated),
            expected_comments(&[("TITLE", &["Song"]), ("DATE", &["2026"])])
        );
        let (before, before_audio) = metadata_blocks(&bare).unwrap();
        let (after, after_audio) = metadata_blocks(&updated).unwrap();
        assert_eq!(after.len(), 4);
        for index in 0..3 {
            assert_eq!(after[index].0, before[index].0);
            assert_eq!(after[index].2, before[index].2);
            assert!(!after[index].1);
        }
        assert_eq!(after[3].0, 4);
        assert!(after[3].1);
        assert_eq!(
            after[3].2,
            vorbis_comment("Flaccy", &["TITLE=Song", "DATE=2026"])
        );
        assert_eq!(after_audio, before_audio);
        assert_eq!(after_audio, AUDIO.to_vec());
    }

    #[test]
    fn empty_changes_preserve_tagged_file() {
        let golden = golden_flac();
        assert_eq!(applying(&golden, &[]).unwrap(), golden);
        let bare = bare_flac();
        let empty_bare = applying(&bare, &[]).unwrap();
        assert_eq!(hex(&empty_bare), BARE_EMPTY_HEX);
        assert!(comments(&empty_bare).is_empty());
    }

    #[test]
    fn other_blocks_and_audio_stay_byte_identical_with_utf8_comments() {
        let custom_vendor = "Flaccy ✓ 1.0";
        let rich = flac(&[
            (0, stream_info(), false),
            (3, SEEK_TABLE.to_vec(), false),
            (
                4,
                vorbis_comment(
                    custom_vendor,
                    &[
                        "TITLE=夜に駆ける",
                        "ARTIST=YOASOBI",
                        "NOTE=Café",
                        "EMPTY=",
                        "NOEQUALS",
                    ],
                ),
                false,
            ),
            (6, PICTURE.to_vec(), false),
            (1, PADDING.to_vec(), true),
        ]);
        let updated = applying(
            &rich,
            &[
                (FlacTagKey::Title, Some("群青")),
                (FlacTagKey::Artist, Some("YOASOBI")),
            ],
        )
        .unwrap();
        let (before, before_audio) = metadata_blocks(&rich).unwrap();
        let (after, after_audio) = metadata_blocks(&updated).unwrap();
        assert_eq!(after.len(), before.len());
        for index in 0..before.len() {
            if before[index].0 == 4 {
                continue;
            }
            assert_eq!(after[index].0, before[index].0);
            assert_eq!(after[index].1, before[index].1);
            assert_eq!(after[index].2, before[index].2);
        }
        assert_eq!(after_audio, before_audio);
        assert_eq!(after_audio, AUDIO.to_vec());
        let payload = &after[2].2;
        let mut vendor_record = (custom_vendor.len() as u32).to_le_bytes().to_vec();
        vendor_record.extend_from_slice(custom_vendor.as_bytes());
        assert_eq!(&payload[..vendor_record.len()], &vendor_record[..]);
        for raw in ["NOTE=Café", "EMPTY=", "NOEQUALS"] {
            let mut record = (raw.len() as u32).to_le_bytes().to_vec();
            record.extend_from_slice(raw.as_bytes());
            assert!(contains_subsequence(payload, &record));
        }
        assert_eq!(
            comments(&updated),
            expected_comments(&[
                ("TITLE", &["群青"]),
                ("ARTIST", &["YOASOBI"]),
                ("NOTE", &["Café"]),
                ("EMPTY", &[""]),
            ])
        );
    }

    #[test]
    fn rejects_non_flac_and_id3_prefix() {
        let non_flac: Vec<Vec<u8>> = vec![
            b"RIFF0000WAVEfmt ".to_vec(),
            Vec::new(),
            vec![0x66, 0x4C, 0x61],
        ];
        for data in &non_flac {
            assert!(comments(data).is_empty());
            assert_eq!(
                applying(data, &[(FlacTagKey::Title, Some("x"))]),
                Err(FlacTagError::NotFlac)
            );
        }
        let mut id3_flac = b"ID3".to_vec();
        id3_flac.extend_from_slice(&[3, 0, 0, 0, 0, 0, 6]);
        id3_flac.extend_from_slice(&[0u8; 6]);
        id3_flac.extend_from_slice(&golden_flac());
        assert!(comments(&id3_flac).is_empty());
        assert_eq!(
            applying(&id3_flac, &[(FlacTagKey::Title, Some("x"))]),
            Err(FlacTagError::Malformed)
        );
    }

    #[test]
    fn rejects_truncated_or_unterminated_metadata() {
        let stream = stream_info();
        let mut short_header = b"fLaC".to_vec();
        short_header.extend_from_slice(&[0x00, 0x00, 0x00]);
        let mut short_payload = b"fLaC".to_vec();
        short_payload.extend_from_slice(&[0x80, 0, 0, 34, 0x01, 0x02]);
        let mut unterminated = b"fLaC".to_vec();
        unterminated.extend_from_slice(&[0x00, 0, 0, 34]);
        unterminated.extend_from_slice(&stream);
        let mut bad_length = b"fLaC".to_vec();
        bad_length.extend_from_slice(&[0x80, 0, 2, 34]);
        bad_length.extend_from_slice(&stream);
        let truncated = vec![
            b"fLaC".to_vec(),
            short_header,
            short_payload,
            unterminated,
            bad_length,
        ];
        for data in &truncated {
            assert!(comments(data).is_empty());
            assert_eq!(
                applying(data, &[(FlacTagKey::Title, Some("x"))]),
                Err(FlacTagError::Malformed)
            );
        }
    }

    #[test]
    fn rejects_malformed_vorbis_comment_payloads() {
        let valid = vorbis_comment("v", &["A=1", "B=2"]);
        let mut vendor_cut = le32(10).to_vec();
        vendor_cut.extend_from_slice(&[0x61, 0x62]);
        let mut no_count = le32(1).to_vec();
        no_count.extend_from_slice(b"v");
        let mut missing_second = le32(1).to_vec();
        missing_second.extend_from_slice(b"v");
        missing_second.extend_from_slice(&le32(2));
        missing_second.extend_from_slice(&le32(3));
        missing_second.extend_from_slice(b"A=1");
        let mut comment_cut = le32(1).to_vec();
        comment_cut.extend_from_slice(b"v");
        comment_cut.extend_from_slice(&le32(1));
        comment_cut.extend_from_slice(&le32(9));
        comment_cut.extend_from_slice(b"A=1");
        let mut absurd_count = le32(1).to_vec();
        absurd_count.extend_from_slice(b"v");
        absurd_count.extend_from_slice(&le32(0xFFFF_FFFF));
        let mut trailing = valid.clone();
        trailing.push(0);
        let malformed = vec![
            Vec::new(),
            vendor_cut,
            no_count,
            missing_second,
            comment_cut,
            absurd_count,
            trailing,
        ];
        for payload in &malformed {
            let data = flac_with_raw_comment_payload(payload);
            assert!(comments(&data).is_empty());
            assert_eq!(
                applying(&data, &[(FlacTagKey::Title, Some("x"))]),
                Err(FlacTagError::Malformed)
            );
            assert_eq!(applying(&data, &[]), Err(FlacTagError::Malformed));
        }
    }

    #[test]
    fn write_replaces_atomically_and_preserves_permissions() {
        let folder = TempFolder::new();
        let file = folder.path.join("song.flac");
        fs::write(&file, golden_flac()).unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o640)).unwrap();
        let changes = [
            (FlacTagKey::Title, Some("New Title")),
            (FlacTagKey::Artist, Some("Only Artist")),
        ];
        write(&file, &changes).unwrap();
        let written = fs::read(&file).unwrap();
        assert_eq!(written, applying(&golden_flac(), &changes).unwrap());
        assert_eq!(hex(&written), UPDATE_HEX);
        assert_eq!(mode(&file), 0o640);
        assert_eq!(entries(&folder.path), vec!["song.flac"]);
        write(&file, &[]).unwrap();
        assert_eq!(fs::read(&file).unwrap(), written);
        assert_eq!(mode(&file), 0o640);
        assert_eq!(entries(&folder.path), vec!["song.flac"]);
    }

    #[test]
    fn write_refuses_invalid_files_without_touching_them() {
        let folder = TempFolder::new();
        let not_flac = folder.path.join("song.wav");
        let riff = b"RIFF0000WAVEfmt ".to_vec();
        fs::write(&not_flac, &riff).unwrap();
        fs::set_permissions(&not_flac, fs::Permissions::from_mode(0o600)).unwrap();
        assert_eq!(
            write(&not_flac, &[(FlacTagKey::Title, Some("x"))]),
            Err(FlacTagError::NotFlac)
        );
        assert_eq!(fs::read(&not_flac).unwrap(), riff);
        assert_eq!(mode(&not_flac), 0o600);
        let malformed = folder.path.join("broken.flac");
        let mut cut_payload = le32(10).to_vec();
        cut_payload.push(0x61);
        let broken = flac_with_raw_comment_payload(&cut_payload);
        fs::write(&malformed, &broken).unwrap();
        fs::set_permissions(&malformed, fs::Permissions::from_mode(0o604)).unwrap();
        assert_eq!(
            write(&malformed, &[(FlacTagKey::Title, Some("x"))]),
            Err(FlacTagError::Malformed)
        );
        assert_eq!(fs::read(&malformed).unwrap(), broken);
        assert_eq!(mode(&malformed), 0o604);
        assert_eq!(entries(&folder.path), vec!["broken.flac", "song.wav"]);
    }

    #[test]
    fn write_reports_unreadable_and_unwritable() {
        let folder = TempFolder::new();
        let missing = folder.path.join("missing.flac");
        assert_eq!(
            write(&missing, &[(FlacTagKey::Title, Some("x"))]),
            Err(FlacTagError::Unreadable)
        );
        let locked = folder.path.join("locked");
        fs::create_dir_all(&locked).unwrap();
        let file = locked.join("song.flac");
        fs::write(&file, golden_flac()).unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o640)).unwrap();
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o555)).unwrap();
        let _guard = ModeGuard {
            path: locked.clone(),
            mode: 0o755,
        };
        assert_eq!(
            write(&file, &[(FlacTagKey::Title, Some("New"))]),
            Err(FlacTagError::Unwritable)
        );
        assert_eq!(fs::read(&file).unwrap(), golden_flac());
        assert_eq!(mode(&file), 0o640);
        assert_eq!(entries(&locked), vec!["song.flac"]);
    }
}
