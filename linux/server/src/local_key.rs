//! The key that lets Flaccy on the server's own computer enroll itself
//! without a code. It lives in the data folder, readable by the account that
//! runs the server and nobody else, and the route that takes it is loopback
//! only, so it cannot be used from another machine even if the file leaks.

use std::fs;
use std::io::Write;
use std::path::Path;

pub const FILE_NAME: &str = "local-key";

/// The key in `data_dir`, made on first use. Answers `None` when the file
/// cannot be written, which turns local enrollment off rather than failing
/// the server.
pub fn ensure(data_dir: &Path) -> Option<String> {
    let path = data_dir.join(FILE_NAME);
    if let Ok(text) = fs::read_to_string(&path) {
        let key = text.trim().to_owned();
        if is_key(&key) {
            return Some(key);
        }
    }
    let key = crate::ids::hex(&crate::security::keys::random_bytes::<32>().ok()?);
    if let Ok(mut file) = open_private(&path) {
        if file.write_all(key.as_bytes()).is_ok() {
            return Some(key);
        }
    }
    None
}

/// Whether `presented` is `expected`, compared without leaving on the first
/// wrong character.
pub fn matches(expected: &str, presented: &str) -> bool {
    if expected.len() != presented.len() {
        return false;
    }
    expected
        .bytes()
        .zip(presented.bytes())
        .fold(0u8, |difference, (a, b)| difference | (a ^ b))
        == 0
}

fn is_key(text: &str) -> bool {
    text.len() == 64 && text.bytes().all(|byte| byte.is_ascii_hexdigit())
}

#[cfg(unix)]
fn open_private(path: &Path) -> std::io::Result<fs::File> {
    use std::os::unix::fs::OpenOptionsExt;
    fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(path)
}

#[cfg(not(unix))]
fn open_private(path: &Path) -> std::io::Result<fs::File> {
    fs::File::create(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_is_kept_and_read_back() {
        let dir = std::env::temp_dir().join(format!("flaccy-local-key-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let first = ensure(&dir).expect("a key");
        let second = ensure(&dir).expect("the same key");
        assert_eq!(first, second);
        assert!(is_key(&first));
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(dir.join(FILE_NAME)).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_damaged_file_is_replaced() {
        let dir = std::env::temp_dir().join(format!("flaccy-local-key-bad-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join(FILE_NAME), "not a key").unwrap();
        let key = ensure(&dir).expect("a key");
        assert!(is_key(&key));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn comparison_refuses_a_different_key() {
        let key = "a".repeat(64);
        assert!(matches(&key, &key));
        assert!(!matches(&key, &"b".repeat(64)));
        assert!(!matches(&key, &key[..63]));
    }
}
