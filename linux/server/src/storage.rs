//! How much room is left where the server keeps its files: from `df`, or from Windows itself.

use std::path::Path;

#[cfg(windows)]
use flaccy_library::os;

/// The space Windows lets this person fill where `path` is, in bytes.
#[cfg(windows)]
pub fn room_at(path: &Path) -> Option<u64> {
    use windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
    let mut free = 0;
    let is_read = unsafe {
        GetDiskFreeSpaceExW(os::wide(path).as_ptr(), &mut free, std::ptr::null_mut(), std::ptr::null_mut())
    } != 0;
    is_read.then_some(free)
}

/// The space left where `path` is, in bytes; `None` when the system does not say.
#[cfg(windows)]
pub fn free_at(path: &Path) -> Option<u64> {
    room_at(path)
}

/// The space left where `path` is, in bytes; `None` when the system does not say.
#[cfg(not(windows))]
pub fn free_at(path: &Path) -> Option<u64> {
    let output = std::process::Command::new("df").arg("-Pk").arg(path).output().ok()?;
    available_bytes(&String::from_utf8_lossy(&output.stdout))
}

/// The space available in the output of `df -Pk <path>`, in bytes.
pub fn available_bytes(df_output: &str) -> Option<u64> {
    let line = df_output.lines().filter(|line| !line.trim().is_empty()).nth(1)?;
    let kilobytes: u64 = line.split_whitespace().rev().nth(2)?.parse().ok()?;
    Some(kilobytes.saturating_mul(1024))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(windows)]
    #[test]
    fn windows_says_how_much_room_there_is() {
        assert!(room_at(&std::env::temp_dir()).is_some_and(|bytes| bytes > 0));
    }

    #[test]
    fn df_output_gives_available_bytes() {
        let output = "Filesystem     1024-blocks      Used Available Capacity Mounted on\n/dev/nvme0n1p2  1000000000 400000000 600000000      40% /\n";
        assert_eq!(available_bytes(output), Some(600_000_000 * 1024));
        assert_eq!(available_bytes("garbage"), None);
        assert_eq!(available_bytes(""), None);
    }
}
