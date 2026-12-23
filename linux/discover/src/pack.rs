//! Many small answers in one file: the details of every album in 1,024 parts,
//! or the charts of every country. The Worker reads the list at the front and
//! then only the part it is asked for, so a day's new answers are put out in
//! one move and never half.
//!
//! ```text
//! "FDP1"  count
//! name (4 letters, spaces after)  offset  length  hash     once for each part, by name
//! the parts, each compressed with gzip
//! ```
//!
//! Numbers are 32 bits, the least significant byte first, and offsets count
//! from the start of the file.

use crate::state::{packed, unpacked};

const MAGIC: &[u8; 4] = b"FDP1";
const LINE: usize = 16;

/// Packs `parts`, each a name of up to four letters with its text.
pub fn written(mut parts: Vec<(String, String)>) -> Vec<u8> {
    parts.sort();
    let bodies: Vec<Vec<u8>> = parts.iter().map(|(_, text)| packed(text)).collect();
    let mut offset = 8 + LINE * parts.len();
    let mut file = MAGIC.to_vec();
    file.extend((parts.len() as u32).to_le_bytes());
    for ((name, _), body) in parts.iter().zip(&bodies) {
        file.extend(format!("{name:<4}").as_bytes());
        for number in [offset as u32, body.len() as u32, hash(body)] {
            file.extend(number.to_le_bytes());
        }
        offset += body.len();
    }
    bodies.iter().for_each(|body| file.extend(body));
    file
}

fn hash(bytes: &[u8]) -> u32 {
    bytes.iter().fold(0x811c_9dc5, |hash, byte| (hash ^ u32::from(*byte)).wrapping_mul(0x0100_0193))
}

/// The names of the parts of a file `written` made, each with its text.
/// `None` when it is not whole.
pub fn read(file: &[u8]) -> Option<Vec<(String, String)>> {
    let number = |at: usize| Some(u32::from_le_bytes(file.get(at..at + 4)?.try_into().ok()?) as usize);
    if file.get(..4)? != MAGIC {
        return None;
    }
    (0..number(4)?)
        .map(|place| {
            let at = 8 + LINE * place;
            let name = std::str::from_utf8(file.get(at..at + 4)?).ok()?.trim_end().to_string();
            let (offset, length) = (number(at + 4)?, number(at + 8)?);
            let body = file.get(offset..offset + length)?;
            (hash(body) as usize == number(at + 12)?).then(|| (name, unpacked(body)))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_packed_is_read_back_and_a_broken_file_is_not() {
        let parts = vec![("us".to_string(), "best sellers".to_string()), ("3ff".to_string(), "{}".to_string())];
        let mut file = written(parts);
        assert_eq!(read(&file).unwrap(), [("3ff".to_string(), "{}".to_string()), ("us".to_string(), "best sellers".to_string())]);
        assert_eq!((&file[..4], file[4], &file[8..12]), (&b"FDP1"[..], 2, &b"3ff "[..]));
        let last = file.len() - 1;
        file[last] ^= 1;
        assert_eq!(read(&file), None);
        assert_eq!(read(b"nothing"), None);
    }
}
