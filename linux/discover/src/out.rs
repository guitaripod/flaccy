//! What is put out, as it lies in a folder here and at the address the apps
//! read: `catalog`, `feed`, the charts of every country under `charts/` and the
//! details of the albums in 1,024 parts under `albums/`, each one text,
//! compressed. Their names end in `.bin` because Cloudflare keeps files of that
//! ending near people without being told to.

use std::path::{Path, PathBuf};

use crate::state::{packed, unpacked, Result};

pub const CATALOG: &str = "catalog";
pub const FEED: &str = "feed";
pub const CHARTS: &str = "charts";
pub const ALBUMS: &str = "albums";

pub fn path(folder: &Path, name: &str) -> PathBuf {
    folder.join(format!("{name}.bin"))
}

/// Writes one file and says how many bytes it came to.
pub fn write(folder: &Path, name: &str, text: &str) -> Result<usize> {
    let (file, bytes) = (path(folder, name), packed(text));
    std::fs::create_dir_all(file.parent().unwrap_or(folder))
        .and_then(|()| std::fs::write(&file, &bytes))
        .map(|()| bytes.len())
        .map_err(|e| format!("{}: {e}", file.display()))
}

/// Writes every part of a set, with none of an earlier run left beside them.
pub fn write_all(folder: &Path, set: &str, parts: &[(String, String)]) -> Result<usize> {
    let _ = std::fs::remove_dir_all(folder.join(set));
    parts.iter().map(|(name, text)| write(folder, &format!("{set}/{name}"), text)).sum()
}

pub fn read(folder: &Path, name: &str) -> Result<String> {
    let file = path(folder, name);
    std::fs::read(&file).map(|bytes| unpacked(&bytes)).map_err(|e| format!("{}: {e}", file.display()))
}

/// The parts of a set, each with its text.
pub fn read_all(folder: &Path, set: &str) -> Result<Vec<(String, String)>> {
    names(folder, set)?.into_iter().map(|name| Ok((name.clone(), read(folder, &format!("{set}/{name}"))?))).collect()
}

/// Every file of a folder by its name, in the order they are put out: the
/// details first and the feed that leads to them last, so nothing on a page
/// leads to what is not there yet.
pub fn all(folder: &Path) -> Result<Vec<String>> {
    let mut found: Vec<String> = Vec::new();
    for set in [ALBUMS, CHARTS] {
        found.extend(names(folder, set)?.into_iter().map(|name| format!("{set}/{name}")));
    }
    found.extend([CATALOG, FEED].map(String::from));
    Ok(found)
}

fn names(folder: &Path, set: &str) -> Result<Vec<String>> {
    let place = folder.join(set);
    let files = std::fs::read_dir(&place).map_err(|e| format!("{}: {e}", place.display()))?;
    let mut names: Vec<String> = files.flatten().filter_map(|file| Some(file.file_name().to_str()?.strip_suffix(".bin")?.to_string())).collect();
    names.sort();
    Ok(names)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// A folder of its own that goes with the test.
    pub struct TempFolder(pub PathBuf);

    impl TempFolder {
        pub fn new() -> Self {
            static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            Self(std::env::temp_dir().join(format!("flaccy-discover-out-{}-{unique}", std::process::id())))
        }
    }

    impl Drop for TempFolder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn part(name: &str, text: &str) -> (String, String) {
        (name.into(), text.into())
    }

    #[test]
    fn what_is_written_is_read_back_and_what_is_gone_leaves_no_part_behind() {
        let folder = TempFolder::new();
        write(&folder.0, CATALOG, "the catalogue").unwrap();
        write(&folder.0, FEED, "the feed").unwrap();
        write_all(&folder.0, CHARTS, &[part("fi", "charts of fi"), part("us", "charts of us")]).unwrap();
        write_all(&folder.0, ALBUMS, &[part("3ff", "{}"), part("000", "{}")]).unwrap();
        assert_eq!(read(&folder.0, CATALOG).unwrap(), "the catalogue");
        assert_eq!(all(&folder.0).unwrap(), ["albums/000", "albums/3ff", "charts/fi", "charts/us", "catalog", "feed"]);
        write_all(&folder.0, CHARTS, &[part("us", "tomorrow's")]).unwrap();
        assert_eq!(read_all(&folder.0, CHARTS).unwrap(), [part("us", "tomorrow's")]);
        assert!(read(&folder.0, "charts/fi").is_err());
    }
}
