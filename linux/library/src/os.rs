//! What the library asks of the operating system where Linux, macOS and
//! Windows differ: reads and writes at an offset, files only their owner may
//! read, flushes to disk, telling a file from the one that sat at its path
//! before, paths as the database and other programs read them, and programs run
//! without a window of their own.

use std::ffi::OsStr;
use std::fs::{File, OpenOptions};
use std::io;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::SystemTime;

/// The process flag that keeps Windows from opening a console window for a
/// console program started by one that has none.
#[cfg(windows)]
pub const NO_WINDOW: u32 = 0x0800_0000;

/// `text` as Windows takes it: UTF-16 with a zero at the end.
#[cfg(windows)]
pub fn wide(text: impl AsRef<OsStr>) -> Vec<u16> {
    std::os::windows::ffi::OsStrExt::encode_wide(text.as_ref()).chain(std::iter::once(0)).collect()
}

/// Reads exactly `buffer.len()` bytes at `offset`.
#[cfg(unix)]
pub fn read_exact_at(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<()> {
    std::os::unix::fs::FileExt::read_exact_at(file, buffer, offset)
}

/// Reads exactly `buffer.len()` bytes at `offset`.
#[cfg(windows)]
pub fn read_exact_at(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<()> {
    use std::os::windows::fs::FileExt;
    let mut filled = 0;
    while filled < buffer.len() {
        match file.seek_read(&mut buffer[filled..], offset + filled as u64)? {
            0 => return Err(io::ErrorKind::UnexpectedEof.into()),
            read => filled += read,
        }
    }
    Ok(())
}

/// Writes all of `data` at `offset`.
#[cfg(unix)]
pub fn write_all_at(file: &File, data: &[u8], offset: u64) -> io::Result<()> {
    std::os::unix::fs::FileExt::write_all_at(file, data, offset)
}

/// Writes all of `data` at `offset`.
#[cfg(windows)]
pub fn write_all_at(file: &File, data: &[u8], offset: u64) -> io::Result<()> {
    use std::os::windows::fs::FileExt;
    let mut written = 0;
    while written < data.len() {
        match file.seek_write(&data[written..], offset + written as u64)? {
            0 => return Err(io::ErrorKind::WriteZero.into()),
            count => written += count,
        }
    }
    Ok(())
}

/// Creates the file at `path`, or empties the one there, readable by its owner
/// only from the first byte written. On Windows a file is as private as its
/// folder, and those of an account are; one shared with others is not.
pub fn create_private(path: &Path) -> io::Result<File> {
    let mut options = OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    let file = options.open(path)?;
    #[cfg(unix)]
    file.set_permissions(std::os::unix::fs::PermissionsExt::from_mode(0o600))?;
    Ok(file)
}

/// Flushes the contents of the file at `path` to disk. Windows flushes only a
/// file that is open for writing.
pub fn sync_file(path: &Path) -> io::Result<()> {
    OpenOptions::new().read(true).write(cfg!(windows)).open(path)?.sync_all()
}

/// Flushes a folder's entries, so a rename inside it survives a power cut.
/// Windows writes them to its journal by itself and opens no folder for this.
pub fn sync_folder(path: &Path) -> io::Result<()> {
    if cfg!(windows) {
        Ok(())
    } else {
        File::open(path)?.sync_all()
    }
}

/// Whether the file's contents are somewhere in the cloud and would be
/// downloaded by reading it, as iCloud Drive and OneDrive leave files they have
/// made room for.
#[cfg(target_os = "macos")]
pub fn is_only_in_cloud(file: &std::fs::Metadata) -> bool {
    const SF_DATALESS: u32 = 0x4000_0000;
    std::os::macos::fs::MetadataExt::st_flags(file) & SF_DATALESS != 0
}

/// Whether the file's contents are somewhere in the cloud and would be
/// downloaded by reading it, as iCloud Drive and OneDrive leave files they have
/// made room for.
#[cfg(windows)]
pub fn is_only_in_cloud(file: &std::fs::Metadata) -> bool {
    const OFFLINE: u32 = 0x1000;
    const RECALL_ON_OPEN: u32 = 0x0004_0000;
    const RECALL_ON_DATA_ACCESS: u32 = 0x0040_0000;
    std::os::windows::fs::MetadataExt::file_attributes(file) & (OFFLINE | RECALL_ON_OPEN | RECALL_ON_DATA_ACCESS) != 0
}

/// Whether the file's contents are somewhere in the cloud: never on Linux,
/// where no file says so.
#[cfg(not(any(target_os = "macos", windows)))]
pub fn is_only_in_cloud(_: &std::fs::Metadata) -> bool {
    false
}

/// Where `path` really is, its links followed, written the way other programs
/// read it: Windows answers with `\\?\` before it, which many of them refuse.
pub fn canonical(path: &Path) -> io::Result<PathBuf> {
    let found = std::fs::canonicalize(path)?;
    Ok(if cfg!(windows) { plain(&found) } else { found })
}

const VERBATIM: &str = r"\\?\";
const VERBATIM_SHARE: &str = r"\\?\UNC\";

fn plain(path: &Path) -> PathBuf {
    let text = path.to_string_lossy();
    match (text.strip_prefix(VERBATIM_SHARE), text.strip_prefix(VERBATIM)) {
        (Some(share), _) => PathBuf::from(format!(r"\\{share}")),
        (None, Some(local)) => PathBuf::from(local),
        (None, None) => path.to_path_buf(),
    }
}

/// Which file sits at a path. A file deleted and made again there is another
/// one, even when it was made within the moment in which Windows hands a new
/// file the creation time of the old.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileIdentity {
    volume: u64,
    number: u64,
    created: Option<SystemTime>,
}

impl FileIdentity {
    /// The identity of the file at `path`, or `None` when it cannot be read.
    pub fn of(path: &Path) -> Option<Self> {
        let created = std::fs::metadata(path).ok()?.created().ok();
        let (volume, number) = place_on_disk(path)?;
        Some(Self { volume, number, created })
    }
}

#[cfg(unix)]
fn place_on_disk(path: &Path) -> Option<(u64, u64)> {
    use std::os::unix::fs::MetadataExt;
    let metadata = std::fs::metadata(path).ok()?;
    Some((metadata.dev(), metadata.ino()))
}

#[cfg(windows)]
fn place_on_disk(path: &Path) -> Option<(u64, u64)> {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::Storage::FileSystem::{GetFileInformationByHandle, BY_HANDLE_FILE_INFORMATION};
    let file = File::open(path).ok()?;
    let mut found = BY_HANDLE_FILE_INFORMATION::default();
    let is_read = unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut found) } != 0;
    is_read.then(|| {
        let number = u64::from(found.nFileIndexHigh) << 32 | u64::from(found.nFileIndexLow);
        (u64::from(found.dwVolumeSerialNumber), number)
    })
}

/// A path inside the music folder as the database keeps it: its parts with `/`
/// between them on every system, so what reads the parts needs to know one
/// separator.
pub fn library_path(relative: &Path) -> String {
    let text = relative.to_string_lossy();
    if cfg!(windows) {
        text.replace('\\', "/")
    } else {
        text.into_owned()
    }
}

/// `program`, to be run out of sight: on Windows a console program started by
/// a server without a console would open a window.
pub fn background_command(program: impl AsRef<OsStr>) -> Command {
    let mut command = Command::new(program);
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut command, NO_WINDOW);
    #[cfg(not(windows))]
    let _ = &mut command;
    command
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("flaccy-os-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn bytes_are_written_and_read_at_their_offset() {
        let dir = scratch("offset");
        let file = File::options().read(true).write(true).create(true).truncate(true).open(dir.join("song")).unwrap();
        write_all_at(&file, b"later", 5).unwrap();
        write_all_at(&file, b"first", 0).unwrap();
        let mut found = [0u8; 10];
        read_exact_at(&file, &mut found, 0).unwrap();
        assert_eq!(&found, b"firstlater");
        let ended = read_exact_at(&file, &mut found, 4).unwrap_err();
        assert_eq!(ended.kind(), io::ErrorKind::UnexpectedEof);
        drop(file);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_file_made_again_at_the_same_path_is_another_file() {
        let dir = scratch("identity");
        let path = dir.join("library.sqlite");
        std::fs::write(&path, b"one").unwrap();
        let first = FileIdentity::of(&path).unwrap();
        std::fs::write(&path, b"one, written on").unwrap();
        assert_eq!(FileIdentity::of(&path).as_ref(), Some(&first));
        let aside = dir.join("library.sqlite.aside");
        std::fs::rename(&path, &aside).unwrap();
        assert_eq!(FileIdentity::of(&path), None);
        std::fs::write(&path, b"two").unwrap();
        assert_ne!(FileIdentity::of(&path), Some(first.clone()));
        assert_eq!(FileIdentity::of(&aside), Some(first));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_private_file_is_emptied_first_and_belongs_to_its_owner() {
        use std::io::Write;
        let dir = scratch("private");
        let path = dir.join("token");
        std::fs::write(&path, b"a longer old token").unwrap();
        create_private(&path).unwrap().write_all(b"new").unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), b"new");
        #[cfg(unix)]
        {
            let mode = std::os::unix::fs::PermissionsExt::mode(&std::fs::metadata(&path).unwrap().permissions());
            assert_eq!(mode & 0o777, 0o600);
        }
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_database_keeps_one_separator() {
        let path: PathBuf = ["Ada Verse", "First Light", "01 Dawn.flac"].iter().collect();
        assert_eq!(library_path(&path), "Ada Verse/First Light/01 Dawn.flac");
    }

    #[cfg(unix)]
    #[test]
    fn a_backslash_in_a_name_stays_one_on_unix() {
        assert_eq!(library_path(Path::new("AC\\DC/Song.flac")), "AC\\DC/Song.flac");
    }

    #[test]
    fn files_and_folders_are_flushed() {
        let dir = scratch("flush");
        let path = dir.join("state.sqlite");
        std::fs::write(&path, b"state").unwrap();
        sync_file(&path).unwrap();
        sync_folder(&dir).unwrap();
        assert!(sync_file(&dir.join("missing")).is_err());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_real_path_is_written_the_way_other_programs_read_it() {
        assert_eq!(plain(Path::new(r"\\?\C:\Music\Ada Verse")), PathBuf::from(r"C:\Music\Ada Verse"));
        assert_eq!(plain(Path::new(r"\\?\UNC\nas\music")), PathBuf::from(r"\\nas\music"));
        assert_eq!(plain(Path::new("/mnt/music")), PathBuf::from("/mnt/music"));
        let dir = scratch("canonical");
        let found = canonical(&dir.join("..").join(dir.file_name().unwrap())).unwrap();
        assert!(found.is_dir() && !found.to_string_lossy().contains('?'), "{}", found.display());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_background_program_runs_and_answers() {
        let (program, arguments): (&str, &[&str]) = if cfg!(windows) { ("cmd", &["/c", "echo out"]) } else { ("echo", &["out"]) };
        let output = background_command(program).args(arguments).output().unwrap();
        assert_eq!(String::from_utf8_lossy(&output.stdout).trim(), "out");
    }
}
