//! How much of a disk is left for new files.

use std::ffi::CString;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

/// The bytes a person's own programs may still write to the disk `folder` lies
/// on, `None` when it does not say. Some network and FUSE file systems report a
/// disk of no size at all, which says nothing about what fits.
pub fn at(folder: &Path) -> Option<u64> {
    let path = CString::new(folder.as_os_str().as_bytes()).ok()?;
    let mut stats = std::mem::MaybeUninit::<libc::statvfs>::zeroed();
    let answered = unsafe { libc::statvfs(path.as_ptr(), stats.as_mut_ptr()) } == 0;
    let stats = answered.then(|| unsafe { stats.assume_init() })?;
    (stats.f_blocks > 0).then(|| stats.f_bavail.saturating_mul(stats.f_frsize))
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    #[test]
    fn a_folder_says_what_is_free_and_a_missing_one_says_nothing() {
        assert!(super::at(&std::env::temp_dir()).is_some());
        assert_eq!(super::at(Path::new("/no/such/folder/anywhere")), None);
        assert_eq!(super::at(Path::new("/proc")), None);
    }
}
