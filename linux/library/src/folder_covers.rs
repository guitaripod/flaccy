//! An album whose files carry no picture takes the one lying beside them,
//! `cover.jpg` and its like, which many rippers and stores write there and
//! nowhere else. `flaccy_shared::folder_covers` decides whose picture it is, and
//! it only ever fills a cover that was neither found nor chosen before. The
//! Apple clients do the same in `Library+FolderCovers.swift`.

use std::collections::{HashMap, HashSet};
use std::io::Cursor;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;

use flaccy_shared::artwork_local;
use flaccy_shared::folder_covers::{places, FolderCovers};
use image::imageops::FilterType;
use image::{DynamicImage, ImageDecoder, ImageReader};

use crate::db::Db;
use crate::{keys, logger};

/// The pictures found in each folder of the library, by the folder's path under
/// the music folder.
pub(crate) type Pictures = HashMap<String, Vec<String>>;

/// The album title and performer pairs a cover is stored and asked for under.
pub type CoverNames = Vec<(String, String)>;

/// How many pictures are read at once, for the same reason tags are.
const READERS: usize = 4;

/// A picture file larger than this is stored smaller: a booklet scan of 20 MB
/// would otherwise be written once for every performer of a compilation.
const KEPT_BYTES: usize = 2 * 1024 * 1024;
const LONGEST_SIDE: u32 = 1600;
const MAX_PIXELS: u64 = 50_000_000;
const JPEG_QUALITY: u8 = 88;

struct Wanted {
    path: String,
    names: CoverNames,
}

/// Stores a cover for each album of the music folder that has none and a
/// picture beside its songs. Returns, for each picture that became one, the
/// names it is the cover of, the release's own credit first.
pub(crate) fn adopt(root: &Path, db: &Db, pictures: &Pictures) -> Vec<CoverNames> {
    let wanted = wanted(db, pictures);
    if wanted.is_empty() {
        return Vec::new();
    }
    let mut used: Vec<CoverNames> = Vec::new();
    read_each(root, &wanted, |cover, picture| {
        let Some(picture) = picture.and_then(stored) else {
            logger::warn("library", &format!("covers: {} could not be used", cover.path));
            return;
        };
        for (title, artist) in &cover.names {
            if let Err(err) = db.save_album_cover_if_missing(title, artist, &picture) {
                logger::error("library", &format!("covers: {} could not be stored: {err}", cover.path));
                return;
            }
        }
        used.push(cover.names.clone());
    });
    logger::info(
        "library",
        &format!("covers: {} of {} pictures beside the songs became covers", used.len(), wanted.len()),
    );
    if used.is_empty() {
        return used;
    }
    db.resolve_album_credits();
    used.into_iter().map(|names| db.with_credits(names)).collect()
}

/// The pictures to read. With a cover for every album this costs one look at the
/// database, and without a picture in the folder not even that.
fn wanted(db: &Db, pictures: &Pictures) -> Vec<Wanted> {
    if pictures.is_empty() {
        return Vec::new();
    }
    let mut bare = db.fetch_folder_songs_without_cover();
    bare.retain(|song| places(&song.path).into_iter().any(|folder| pictures.contains_key(folder)));
    if bare.is_empty() {
        return Vec::new();
    }
    let songs: Vec<(String, String)> = db
        .fetch_folder_album_titles()
        .into_iter()
        .map(|(path, title)| (path, release_key(&title)))
        .collect();
    let folders = FolderCovers::new(pictures, songs.iter().map(|(path, release)| (path.as_str(), release.as_str())));
    let mut wanted: Vec<Wanted> = Vec::new();
    let mut place_of: HashMap<String, usize> = HashMap::new();
    let mut settled: HashSet<(String, String)> = HashSet::new();
    for song in bare {
        let names = (song.album, song.artist);
        if settled.contains(&names) {
            continue;
        }
        let Some(path) = folders.picture(&song.path, &release_key(&names.0)) else {
            continue;
        };
        settled.insert(names.clone());
        let place = *place_of.entry(path.clone()).or_insert_with(|| {
            wanted.push(Wanted { path, names: Vec::new() });
            wanted.len() - 1
        });
        wanted[place].names.push(names);
    }
    wanted
}

/// The release a title names, as album credits are settled by.
fn release_key(title: &str) -> String {
    keys::album_title_key(&keys::release_title(title))
}

/// Reads the pictures on [`READERS`] threads and hands each to `consume` on this
/// one, so no more than a few are held in memory at a time.
fn read_each<F>(root: &Path, wanted: &[Wanted], mut consume: F)
where
    F: FnMut(&Wanted, Option<Vec<u8>>),
{
    let claimed = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        let (sender, receiver) = mpsc::sync_channel(1);
        for _ in 0..READERS.min(wanted.len()) {
            let sender = sender.clone();
            let claimed = &claimed;
            scope.spawn(move || {
                while let Some(cover) = wanted.get(claimed.fetch_add(1, Ordering::SeqCst)) {
                    if sender.send((cover, read(&root.join(&cover.path)))).is_err() {
                        break;
                    }
                }
            });
        }
        drop(sender);
        for (cover, picture) in receiver {
            consume(cover, picture);
        }
    });
}

/// The bytes of a picture file. None for one that is too large to be a cover, is
/// no picture after all or is still being written, which the next scan looks at
/// again.
fn read(path: &Path) -> Option<Vec<u8>> {
    if std::fs::metadata(path).ok()?.len() > artwork_local::MAXIMUM_FILE_BYTES {
        return None;
    }
    std::fs::read(path).ok().filter(|picture| artwork_local::is_whole(picture))
}

/// A picture as an album's cover is stored: the file itself while it is small,
/// else a JPEG no larger than any screen draws.
fn stored(picture: Vec<u8>) -> Option<Vec<u8>> {
    let reader = || ImageReader::new(Cursor::new(&picture)).with_guessed_format().ok();
    let (width, height) = reader()?.into_dimensions().ok()?;
    if picture.len() <= KEPT_BYTES {
        return Some(picture);
    }
    if u64::from(width) * u64::from(height) > MAX_PIXELS {
        return None;
    }
    let mut decoder = reader()?.into_decoder().ok()?;
    let orientation = decoder.orientation().ok();
    let mut image = DynamicImage::from_decoder(decoder).ok()?;
    if let Some(orientation) = orientation {
        image.apply_orientation(orientation);
    }
    let mut jpeg = Vec::new();
    let encoder = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, JPEG_QUALITY);
    shrunk(image).to_rgb8().write_with_encoder(encoder).ok()?;
    Some(jpeg)
}

/// The picture with its longest side at [`LONGEST_SIDE`] or less. A very large
/// one is halved first, because a resize holds a copy of every row it reads in
/// floating point.
fn shrunk(image: DynamicImage) -> DynamicImage {
    let longest = image.width().max(image.height());
    if longest <= LONGEST_SIDE {
        return image;
    }
    let halved = if longest > LONGEST_SIDE * 2 {
        image.thumbnail(LONGEST_SIDE * 2, LONGEST_SIDE * 2)
    } else {
        image
    };
    halved.resize(LONGEST_SIDE, LONGEST_SIDE, FilterType::CatmullRom)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fingerprint::fixtures::{info_tags, tone, wav_bytes, TempDir};
    use crate::scanner::{spawn_scan, ScanEvent, ScanOptions};
    use image::ImageFormat;
    use std::path::PathBuf;

    struct Fixture {
        dir: TempDir,
        root: PathBuf,
    }

    impl Fixture {
        fn new() -> Self {
            let dir = TempDir::new("folder-covers");
            let root = dir.path().join("music");
            std::fs::create_dir_all(&root).unwrap();
            Self { dir, root }
        }

        fn write(&self, path: &str, bytes: &[u8]) {
            let target = self.root.join(path);
            std::fs::create_dir_all(target.parent().unwrap()).unwrap();
            std::fs::write(target, bytes).unwrap();
        }

        fn song(&self, path: &str, artist: &str, album: &str) {
            let title = path.rsplit('/').next().unwrap();
            self.write(path, &wav_bytes(&tone(2000 + path.len(), 5), Some(&info_tags(title, artist, album))));
        }

        fn db(&self) -> Db {
            Db::open(&self.dir.path().join("data/library.sqlite")).unwrap()
        }

        /// Scans the folder as the app and the server do, returning the names under which pictures became covers.
        fn scan(&self) -> Vec<CoverNames> {
            let (sender, receiver) = async_channel::unbounded();
            spawn_scan(self.root.clone(), self.dir.path().join("data/library.sqlite"), sender, ScanOptions::default());
            let mut covers = Vec::new();
            let mut finished = false;
            while let Ok(event) = receiver.recv_blocking() {
                match event {
                    ScanEvent::FolderCovers(found) => {
                        assert!(!finished, "covers are in place when the scan says it is done");
                        covers.extend(found);
                    }
                    ScanEvent::Done { .. } => finished = true,
                    _ => {}
                }
            }
            assert!(finished);
            covers
        }
    }

    fn picture(width: u32, height: u32, shade: u8, format: ImageFormat) -> Vec<u8> {
        let mut bytes = Cursor::new(Vec::new());
        DynamicImage::ImageRgb8(image::RgbImage::from_pixel(width, height, image::Rgb([shade, 40, 90])))
            .write_to(&mut bytes, format)
            .unwrap();
        bytes.into_inner()
    }

    fn names(pairs: &[(&str, &str)]) -> CoverNames {
        pairs.iter().map(|(title, artist)| (title.to_string(), artist.to_string())).collect()
    }

    #[test]
    fn the_picture_beside_the_songs_becomes_the_cover_of_an_album_without_one() {
        let fixture = Fixture::new();
        let cover = picture(60, 60, 200, ImageFormat::Png);
        for number in 1..=3 {
            fixture.song(&format!("Paper Boats/0{number}.wav"), "North Window", "Paper Boats");
        }
        fixture.write("Paper Boats/cover.png", &cover);
        fixture.write("Paper Boats/back.jpg", &picture(60, 60, 1, ImageFormat::Jpeg));

        assert_eq!(fixture.scan(), vec![names(&[("Paper Boats", "North Window")])]);
        assert_eq!(fixture.db().fetch_album_artwork("Paper Boats", "North Window"), Some(cover));
        assert!(fixture.scan().is_empty(), "a second scan has nothing left to do");
    }

    #[test]
    fn a_picture_added_later_is_found_by_the_next_scan() {
        let fixture = Fixture::new();
        fixture.song("Paper Boats/01.wav", "North Window", "Paper Boats");
        assert!(fixture.scan().is_empty());
        fixture.write("Paper Boats/folder.jpg", &picture(50, 50, 9, ImageFormat::Jpeg));
        assert_eq!(fixture.scan().len(), 1);
        assert!(fixture.db().fetch_album_artwork("Paper Boats", "North Window").is_some());
    }

    #[test]
    fn a_compilation_wears_its_picture_under_its_own_credit_and_every_performer() {
        let fixture = Fixture::new();
        for (number, artist) in ["Ada Verse", "Bram Kite", "Cora Lund", "Dov Hale"].iter().enumerate() {
            fixture.song(&format!("Club Nights/0{number}.wav"), artist, "Club Nights");
        }
        fixture.write("Club Nights/front.jpg", &picture(50, 50, 9, ImageFormat::Jpeg));

        let covers = fixture.scan();
        assert_eq!(covers.len(), 1);
        assert_eq!(covers[0][0], ("Club Nights".to_string(), "Various Artists".to_string()));
        let db = fixture.db();
        for artist in ["Various Artists", "Ada Verse", "Bram Kite", "Cora Lund", "Dov Hale"] {
            assert!(db.fetch_album_artwork("Club Nights", artist).is_some(), "{artist}");
        }
    }

    #[test]
    fn a_cover_found_or_chosen_before_stays() {
        let fixture = Fixture::new();
        fixture.song("One/01.wav", "Ada Verse", "One");
        fixture.song("Two/01.wav", "Ada Verse", "Two");
        fixture.scan();
        let db = fixture.db();
        db.save_album_cover_if_missing("One", "Ada Verse", b"looked up").unwrap();
        db.set_custom_cover(&names(&[("Two", "Ada Verse")]), b"chosen").unwrap();
        for album in ["One", "Two"] {
            fixture.write(&format!("{album}/cover.jpg"), &picture(50, 50, 9, ImageFormat::Jpeg));
        }

        assert!(fixture.scan().is_empty());
        assert_eq!(db.fetch_album_artwork("One", "Ada Verse").as_deref(), Some(&b"looked up"[..]));
        assert_eq!(db.fetch_album_artwork("Two", "Ada Verse").as_deref(), Some(&b"chosen"[..]));
    }

    #[test]
    fn a_picture_that_is_cut_short_or_no_picture_waits_for_a_better_one() {
        let fixture = Fixture::new();
        fixture.song("Album/01.wav", "Ada Verse", "Album");
        let whole = picture(80, 80, 120, ImageFormat::Jpeg);
        for bytes in [&b"<html>Not found</html>"[..], &whole[..whole.len() - 9]] {
            fixture.write("Album/cover.jpg", bytes);
            assert!(fixture.scan().is_empty());
        }
        assert_eq!(fixture.db().fetch_album_artwork("Album", "Ada Verse"), None);
        fixture.write("Album/cover.jpg", &whole);
        assert_eq!(fixture.scan().len(), 1);
    }

    /// A pipe has no end to read to.
    #[cfg(unix)]
    #[test]
    fn a_pipe_does_not_stand_in_front_of_the_cover() {
        use std::os::unix::ffi::OsStrExt;
        let fixture = Fixture::new();
        fixture.song("Album/01.wav", "Ada Verse", "Album");
        fixture.write("Album/folder.png", &picture(50, 50, 9, ImageFormat::Png));
        for name in ["cover.jpg", "02.wav"] {
            let pipe = std::ffi::CString::new(fixture.root.join("Album").join(name).as_os_str().as_bytes()).unwrap();
            assert_eq!(unsafe { libc::mkfifo(pipe.as_ptr(), 0o600) }, 0);
        }

        assert_eq!(fixture.scan().len(), 1);
        assert!(fixture.db().fetch_album_artwork("Album", "Ada Verse").is_some());
    }

    /// A name in an older encoding than UTF-8 names no file once it is made text. Only Linux keeps such a name: macOS
    /// refuses to write it.
    #[cfg(target_os = "linux")]
    #[test]
    fn an_unreadable_name_does_not_stand_in_front_of_the_cover() {
        use std::os::unix::ffi::OsStrExt;
        let fixture = Fixture::new();
        fixture.song("Album/01.wav", "Ada Verse", "Album");
        fixture.write("Album/folder.png", &picture(50, 50, 9, ImageFormat::Png));
        let unreadable = fixture.root.join("Album").join(std::ffi::OsStr::from_bytes(b"cover \xe9.jpg"));
        std::fs::write(unreadable, b"another").unwrap();

        assert_eq!(fixture.scan().len(), 1);
        assert!(fixture.db().fetch_album_artwork("Album", "Ada Verse").is_some());
    }

    #[test]
    fn a_large_scan_is_stored_smaller_and_a_small_file_as_it_is() {
        let small = picture(1800, 1800, 7, ImageFormat::Jpeg);
        assert!(small.len() < KEPT_BYTES);
        assert_eq!(stored(small.clone()), Some(small));

        let mut noise = image::RgbImage::new(3600, 1800);
        let mut seed = 7u32;
        for pixel in noise.pixels_mut() {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            *pixel = image::Rgb([(seed >> 24) as u8, (seed >> 16) as u8, (seed >> 8) as u8]);
        }
        let mut scan = Cursor::new(Vec::new());
        noise.write_to(&mut scan, ImageFormat::Jpeg).unwrap();
        let scan = scan.into_inner();
        assert!(scan.len() > KEPT_BYTES);
        let cover = stored(scan.clone()).expect("a cover");
        let shown = image::load_from_memory(&cover).unwrap();
        assert_eq!((shown.width(), shown.height()), (1600, 800));
        assert!(cover.len() < scan.len());
    }
}
