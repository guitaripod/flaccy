//! Discover's files as this computer holds them, so its pages open before the
//! network answers and without one. Each is kept as it came, behind a line with
//! the tag it is asked for again by. The same whole files go to everyone, and an
//! album's details come together with those of some thirty others, so what is
//! asked for says nothing of the person asking. They come from storage and not
//! from a server of Flaccy's, which has no part in reading them.
//!
//! Every call blocks, so a page runs them off the main thread. Mirrors
//! `DiscoverFiles` and `DiscoverClient` of the Apple clients.

use std::io::Read;
use std::time::Duration;

use flaccy_shared::discover::details::{shard, AlbumDetails, Shard};

use crate::disk_cache::CacheFolder;
use crate::logger;

pub const ADDRESS: &str = "https://flaccy-discover.midgarcorp.cc";
/// None of Discover's files comes near it; a longer answer is somebody else's.
const MOST_BYTES: u64 = 64 << 20;
const PATIENCE: Duration = Duration::from_secs(20);

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum File {
    Catalog,
    Feed,
    /// What a country buys and plays, by its two letters in lower case.
    Charts(String),
    /// The details of the albums of one shard, by its three digits.
    Albums(String),
}

impl File {
    /// The file the details of the album `id` are in.
    pub fn of_album(id: &str) -> Self {
        File::Albums(shard(id))
    }

    pub fn path(&self) -> String {
        match self {
            File::Catalog => "catalog".into(),
            File::Feed => "feed".into(),
            File::Charts(country) => format!("charts/{country}"),
            File::Albums(shard) => format!("albums/{shard}"),
        }
    }

    fn name(&self) -> String {
        self.path().replace('/', "-")
    }
}

/// Why a question to the server came to nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    Unreachable,
    Server(u16),
}

pub struct Files {
    folder: CacheFolder,
    address: String,
    agent: ureq::Agent,
}

struct Kept {
    tag: String,
    body: Vec<u8>,
}

impl Files {
    /// Keeps what `address` serves in `folder`.
    pub fn new(folder: CacheFolder, address: &str, user_agent: &str) -> Self {
        let agent = ureq::AgentBuilder::new().timeout_connect(PATIENCE).timeout_read(PATIENCE).user_agent(user_agent).build();
        Self { folder, address: address.trim_end_matches('/').to_string(), agent }
    }

    /// What is kept of `file`, asking nobody.
    pub fn kept(&self, file: &File) -> Option<Vec<u8>> {
        self.read(file).map(|kept| kept.body)
    }

    /// Asks whether there is a newer `file` and keeps it: nothing when what is
    /// kept still stands or there is no such file, as for the charts of a
    /// country Apple keeps none of.
    pub fn renewed(&self, file: &File) -> Result<Option<Vec<u8>>, Failure> {
        let mut request = self.agent.get(&format!("{}/{}.bin", self.address, file.path()));
        if let Some(kept) = self.read(file) {
            request = request.set("If-None-Match", &kept.tag);
        }
        let answer = match request.call() {
            Ok(answer) if answer.status() == 200 => answer,
            Ok(_) | Err(ureq::Error::Status(404, _)) => return Ok(None),
            Err(ureq::Error::Status(status, _)) => return Err(Failure::Server(status)),
            Err(ureq::Error::Transport(_)) => return Err(Failure::Unreachable),
        };
        let tag = answer.header("ETag").unwrap_or_default().to_string();
        let mut body = Vec::new();
        answer.into_reader().take(MOST_BYTES).read_to_end(&mut body).map_err(|_| Failure::Unreachable)?;
        self.keep(file, &tag, &body);
        Ok(Some(body))
    }

    /// Lets go of a file that turned out not to be readable, so the next
    /// question fetches it whole.
    pub fn forget(&self, file: &File) {
        let _ = std::fs::remove_file(self.folder.path().join(file.name()));
    }

    fn read(&self, file: &File) -> Option<Kept> {
        let mut whole = self.folder.read(&file.name())?;
        let end = whole.iter().position(|byte| *byte == b'\n')?;
        let body = whole.split_off(end + 1);
        whole.truncate(end);
        Some(Kept { tag: String::from_utf8(whole).ok()?, body })
    }

    fn keep(&self, file: &File, tag: &str, body: &[u8]) {
        let whole = [tag.as_bytes(), b"\n", body].concat();
        if let Err(error) = self.folder.keep(&file.name(), &whole) {
            logger::error("discover", &format!("could not keep {}: {error}", file.path()));
        }
    }
}

/// The details of the album `id` among those of its shard.
pub fn details(of: &str, shard: &[u8]) -> Option<AlbumDetails> {
    serde_json::from_slice::<Shard>(shard).ok()?.albums.remove(of)
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;
    use std::collections::HashMap;
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    /// A stand-in for where the files lie: what each answers with, tagged, and
    /// what was asked for.
    pub struct Server {
        pub address: String,
        pub files: Arc<Mutex<HashMap<String, (String, Vec<u8>)>>>,
        pub asked: Arc<Mutex<Vec<String>>>,
        /// The status everything is refused with, when it is.
        pub refuses: Arc<Mutex<Option<u16>>>,
    }

    impl Server {
        pub fn start() -> Self {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let server = Self {
                address: format!("http://{}", listener.local_addr().unwrap()),
                files: Arc::default(),
                asked: Arc::default(),
                refuses: Arc::default(),
            };
            let (files, asked, refuses) = (Arc::clone(&server.files), Arc::clone(&server.asked), Arc::clone(&server.refuses));
            std::thread::spawn(move || {
                for stream in listener.incoming().flatten() {
                    let mut reader = BufReader::new(stream.try_clone().unwrap());
                    let mut line = String::new();
                    let _ = reader.read_line(&mut line);
                    let path = line.split(' ').nth(1).unwrap_or_default().trim_start_matches('/').trim_end_matches(".bin").to_string();
                    let mut tag = String::new();
                    loop {
                        let mut header = String::new();
                        if reader.read_line(&mut header).unwrap_or(0) <= 2 {
                            break;
                        }
                        if let Some(value) = header.to_lowercase().strip_prefix("if-none-match:") {
                            tag = value.trim().to_string();
                        }
                    }
                    asked.lock().unwrap().push(if tag.is_empty() { path.clone() } else { format!("{path} {tag}") });
                    let refused = *refuses.lock().unwrap();
                    let found = files.lock().unwrap().get(&path).cloned();
                    let mut stream = stream;
                    let _ = match (refused, found) {
                        (Some(status), _) => write!(stream, "HTTP/1.1 {status} No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"),
                        (None, None) => write!(stream, "HTTP/1.1 404 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"),
                        (None, Some((held, _))) if held == tag => write!(stream, "HTTP/1.1 304 Same\r\nETag: {held}\r\nConnection: close\r\n\r\n"),
                        (None, Some((held, body))) => write!(stream, "HTTP/1.1 200 OK\r\nETag: {held}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len())
                            .and_then(|()| stream.write_all(&body)),
                    };
                }
            });
            server
        }

        pub fn put(&self, path: &str, tag: &str, body: impl Into<Vec<u8>>) {
            self.files.lock().unwrap().insert(path.into(), (tag.into(), body.into()));
        }

        pub fn asked(&self) -> Vec<String> {
            std::mem::take(&mut *self.asked.lock().unwrap())
        }
    }

    /// A folder of its own that goes with the test.
    pub struct TempFolder(pub PathBuf);

    impl TempFolder {
        pub fn new() -> Self {
            static SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            Self(std::env::temp_dir().join(format!("flaccy-discover-test-{}-{unique}", std::process::id())))
        }

        pub fn files(&self, address: &str) -> Files {
            Files::new(CacheFolder::new(&self.0, 60, 80_000_000), address, "test")
        }
    }

    impl Drop for TempFolder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn a_file_is_fetched_once_and_then_asked_for_by_its_tag() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        server.put("feed", "\"one\"", "the first\nof two lines");
        assert_eq!(files.kept(&File::Feed), None);
        assert_eq!(files.renewed(&File::Feed), Ok(Some(b"the first\nof two lines".to_vec())));
        assert_eq!(files.renewed(&File::Feed), Ok(None));
        assert_eq!(files.kept(&File::Feed), Some(b"the first\nof two lines".to_vec()));
        server.put("feed", "\"two\"", "the second");
        assert_eq!(files.renewed(&File::Feed), Ok(Some(b"the second".to_vec())));
        assert_eq!(server.asked(), ["feed", "feed \"one\"", "feed \"one\""]);
    }

    #[test]
    fn what_is_missing_is_no_failure_and_what_is_refused_is_one() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        assert_eq!(files.renewed(&File::Charts("xx".into())), Ok(None));
        *server.refuses.lock().unwrap() = Some(503);
        assert_eq!(files.renewed(&File::Feed), Err(Failure::Server(503)));
        assert_eq!(folder.files("http://127.0.0.1:1").renewed(&File::Feed), Err(Failure::Unreachable));
    }

    #[test]
    fn a_file_that_is_let_go_of_is_fetched_whole_again() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        server.put("albums/1b6", "\"a\"", r#"{"albums":{"Q1":{"article":"Glass Harbour"}}}"#);
        let file = File::Albums("1b6".into());
        let shard = files.renewed(&file).unwrap().unwrap();
        assert_eq!(details("Q1", &shard).map(|found| found.article), Some("Glass Harbour".into()));
        assert_eq!(details("Q2", &shard), None);
        files.forget(&file);
        assert!(files.renewed(&file).unwrap().is_some());
    }
}
