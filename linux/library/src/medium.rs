//! What a folder lies on: a disk of this computer, a network drive or an SD card. Linux is asked through its mount table,
//! macOS and Windows directly.

use std::path::{Path, PathBuf};

use crate::os;

/// What a folder lies on.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Medium {
    /// An ordinary local disk.
    Local,
    /// A network file system of this type.
    Network(String),
    /// An SD card.
    SdCard,
    /// The system did not say.
    Unknown,
}

/// What the folder at `path`, which exists, lies on.
pub fn medium_here(path: &Path) -> Medium {
    here(&os::canonical(path).unwrap_or_else(|_| path.to_path_buf()))
}

/// Where the file system that holds the folder at `path`, which exists, is mounted. `None` when the system does not say:
/// Windows takes a folder away together with its drive.
pub fn mount_point_of(path: &Path) -> Option<PathBuf> {
    mounted_at(&os::canonical(path).ok()?)
}

#[cfg(not(any(target_os = "macos", windows)))]
fn here(path: &Path) -> Medium {
    mount_table::medium_of(path, &mounts())
}

#[cfg(not(any(target_os = "macos", windows)))]
fn mounted_at(path: &Path) -> Option<PathBuf> {
    mount_table::point_of(path, &mounts())
}

#[cfg(not(any(target_os = "macos", windows)))]
fn mounts() -> String {
    String::from_utf8_lossy(&std::fs::read("/proc/mounts").unwrap_or_default()).into_owned()
}

#[cfg(target_os = "macos")]
fn here(path: &Path) -> Medium {
    match volume_of(path) {
        None => Medium::Unknown,
        Some(volume) if volume.f_flags & libc::MNT_LOCAL as u32 != 0 => Medium::Local,
        Some(volume) => Medium::Network(text_of(&volume.f_fstypename)),
    }
}

/// The volume with everybody's files counts as the root it shows under, not as the place macOS mounts it at.
#[cfg(target_os = "macos")]
fn mounted_at(path: &Path) -> Option<PathBuf> {
    const FILES: &str = "/System/Volumes/Data";
    let point = PathBuf::from(text_of(&volume_of(path)?.f_mntonname));
    Some(point.strip_prefix(FILES).map_or_else(|_| point.clone(), |inside| Path::new("/").join(inside)))
}

#[cfg(target_os = "macos")]
fn volume_of(path: &Path) -> Option<libc::statfs> {
    use std::os::unix::ffi::OsStrExt;

    let path = std::ffi::CString::new(path.as_os_str().as_bytes()).ok()?;
    let mut volume = std::mem::MaybeUninit::<libc::statfs>::zeroed();
    let answer = unsafe { libc::statfs(path.as_ptr(), volume.as_mut_ptr()) };
    (answer == 0).then(|| unsafe { volume.assume_init() })
}

#[cfg(target_os = "macos")]
fn text_of(field: &[libc::c_char]) -> String {
    let bytes: Vec<u8> = field.iter().map(|byte| *byte as u8).take_while(|byte| *byte != 0).collect();
    String::from_utf8_lossy(&bytes).into_owned()
}

#[cfg(windows)]
fn mounted_at(_path: &Path) -> Option<PathBuf> {
    None
}

#[cfg(windows)]
fn here(path: &Path) -> Medium {
    use std::path::{Component, Prefix};

    use windows_sys::Win32::Storage::FileSystem::GetDriveTypeW;

    const UNKNOWN: u32 = 0;
    const NO_ROOT: u32 = 1;
    const REMOTE: u32 = 4;

    match path.components().next() {
        Some(Component::Prefix(prefix)) => match prefix.kind() {
            Prefix::UNC(..) | Prefix::VerbatimUNC(..) => Medium::Network("a shared folder".to_owned()),
            Prefix::Disk(letter) | Prefix::VerbatimDisk(letter) => {
                let root = format!("{}:\\", letter as char);
                match unsafe { GetDriveTypeW(os::wide(&root).as_ptr()) } {
                    REMOTE => Medium::Network(format!("{root} is mapped")),
                    UNKNOWN | NO_ROOT => Medium::Unknown,
                    _ => Medium::Local,
                }
            }
            _ => Medium::Unknown,
        },
        _ => Medium::Unknown,
    }
}

/// A number for the file system `path` is on, which is another one once a drive is mounted there. Windows is not asked,
/// and tells when a drive is gone by the folder that is missing.
#[cfg(unix)]
pub fn file_system_of(path: &Path) -> u64 {
    use std::os::unix::fs::MetadataExt;
    path.metadata().map_or(0, |metadata| metadata.dev())
}

/// A number for the file system `path` is on, which is another one once a drive is mounted there. Windows is not asked,
/// and tells when a drive is gone by the folder that is missing.
#[cfg(not(unix))]
pub fn file_system_of(_path: &Path) -> u64 {
    0
}

/// The text of `/proc/mounts`, a line a mount: `device point type options dump pass`, with octal escapes.
#[cfg(any(test, not(any(target_os = "macos", windows))))]
mod mount_table {
    use super::Medium;
    use std::path::{Path, PathBuf};

    const NETWORK_TYPES: [&str; 27] = [
        "nfs", "nfs4", "cifs", "smb", "smb2", "smb3", "smbfs", "afpfs", "9p", "ceph", "glusterfs", "lustre", "ncpfs", "afs", "davfs", "webdav",
        "vboxsf", "fuse.sshfs", "fuse.rclone", "fuse.davfs", "fuse.gvfsd-fuse", "fuse.kio-fuse", "fuse.smbnetfs", "fuse.curlftpfs",
        "fuse.glusterfs", "fuse.ceph", "fuse.s3fs",
    ];
    const SD_CARD_PREFIX: &str = "/dev/mmcblk";

    pub fn medium_of(path: &Path, mounts: &str) -> Medium {
        match holding(path, mounts) {
            None => Medium::Unknown,
            Some(mount) if NETWORK_TYPES.contains(&mount.kind.as_str()) || mount.device.starts_with("//") => Medium::Network(mount.kind),
            Some(mount) if mount.device.starts_with(SD_CARD_PREFIX) => Medium::SdCard,
            Some(_) => Medium::Local,
        }
    }

    pub fn point_of(path: &Path, mounts: &str) -> Option<PathBuf> {
        holding(path, mounts).map(|mount| mount.point)
    }

    /// What `path` lies on: the mount with the longest matching point, and the last of several at one point, which covers
    /// the others.
    fn holding(path: &Path, mounts: &str) -> Option<Mount> {
        let over = mounts.lines().filter_map(Mount::of).filter(|mount| path.starts_with(&mount.point));
        over.max_by_key(|mount| mount.point.components().count())
    }

    struct Mount {
        /// The device or remote path.
        device: String,
        /// Where it is mounted.
        point: PathBuf,
        /// The file system type, lower case.
        kind: String,
    }

    impl Mount {
        fn of(line: &str) -> Option<Self> {
            let mut fields = line.split_whitespace();
            let (device, point, kind) = (fields.next()?, fields.next()?, fields.next()?);
            Some(Self { device: unescape_octal(device), point: PathBuf::from(unescape_octal(point)), kind: kind.to_ascii_lowercase() })
        }
    }

    fn unescape_octal(field: &str) -> String {
        let mut text = String::new();
        let mut rest = field;
        while let Some(at) = rest.find('\\') {
            text.push_str(&rest[..at]);
            let digits = rest.get(at + 1..at + 4).filter(|digits| digits.bytes().all(|b| (b'0'..=b'7').contains(&b)));
            match digits.and_then(|digits| u8::from_str_radix(digits, 8).ok()) {
                Some(byte) => {
                    text.push(byte as char);
                    rest = &rest[at + 4..];
                }
                None => {
                    text.push('\\');
                    rest = &rest[at + 1..];
                }
            }
        }
        text.push_str(rest);
        text
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_temporary_folder_is_on_this_computer() {
        assert_eq!(medium_here(&std::env::temp_dir()), Medium::Local);
    }

    #[cfg(windows)]
    #[test]
    fn windows_tells_its_drives_from_shared_folders() {
        assert_eq!(here(Path::new(r"\\nas\music\flaccy")), Medium::Network("a shared folder".to_owned()));
    }

    const PROC_MOUNTS: &str = concat!(
        "/dev/nvme0n1p2 / ext4 rw,relatime 0 0\n",
        "/dev/mmcblk0p1 /boot vfat rw 0 0\n",
        "nas:/export/media /mnt/media nfs4 rw,relatime 0 0\n",
        "//nas/share /mnt/share cifs rw 0 0\n",
        "/dev/sda1 /mnt/with\\040space ext4 rw 0 0\n",
        "sshfs#me@host:/ /mnt/remote fuse.sshfs rw 0 0\n",
        "tmpfs /run tmpfs rw 0 0\n",
        "gvfsd-fuse /run/user/1000/gvfs fuse.gvfsd-fuse rw 0 0\n",
        "systemd-1 /mnt/later autofs rw 0 0\n",
        "nas:/later /mnt/later nfs4 rw 0 0\n",
    );

    #[test]
    fn linux_mounts_are_told_apart_by_the_longest_mount_point() {
        let medium = |path: &str| mount_table::medium_of(Path::new(path), PROC_MOUNTS);
        let network = |kind: &str| Medium::Network(kind.to_owned());
        assert_eq!(medium("/home/me/.local/share/flaccy-server"), Medium::Local);
        assert_eq!(medium("/mnt/media/flaccy"), network("nfs4"));
        assert_eq!(medium("/mnt/media2/flaccy"), Medium::Local, "only whole parts of a path count");
        assert_eq!(medium("/mnt/share"), network("cifs"));
        assert_eq!(medium("/mnt/remote/data"), network("fuse.sshfs"));
        assert_eq!(medium("/run/user/1000/gvfs/smb-share:server=nas,share=music"), network("fuse.gvfsd-fuse"));
        assert_eq!(medium("/mnt/later/music"), network("nfs4"), "what mounts it once somebody looks is under it");
        assert_eq!(medium("/boot/flaccy"), Medium::SdCard);
        assert_eq!(medium("/mnt/with space/db"), Medium::Local);
        assert_eq!(mount_table::medium_of(Path::new("/anywhere"), ""), Medium::Unknown);
    }

    #[test]
    fn a_folder_is_mounted_where_the_innermost_drive_around_it_is() {
        let point = |path: &str| mount_table::point_of(Path::new(path), PROC_MOUNTS);
        assert_eq!(point("/mnt/media/flaccy"), Some("/mnt/media".into()));
        assert_eq!(point("/mnt/with space"), Some("/mnt/with space".into()));
        assert_eq!(point("/mnt/gone"), Some("/".into()));
        assert_eq!(mount_table::point_of(Path::new("/anywhere"), ""), None);
    }

    #[cfg(unix)]
    #[test]
    fn the_folder_around_this_computers_files_is_named() {
        assert_eq!(mount_point_of(Path::new("/")), Some("/".into()));
        assert_eq!(mount_point_of(Path::new("/no such folder")), None);
    }
}
