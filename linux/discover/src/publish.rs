//! Puts out the files of a folder: only the ones that are not out already,
//! through flaccy-api, which keeps them in the storage the apps read from. The
//! key it asks for is in a file of this machine and is never printed.

use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use crate::gather::say;
use crate::out;
use crate::state::Result;

/// Where files are taken in, and where everyone reads them.
pub const TAKEN_IN: &str = "https://flaccy-api.midgarcorp.cc/v1/discover";
pub const READ_AT: &str = "https://flaccy-discover.midgarcorp.cc";
/// How many files are on their way at once.
const AT_ONCE: usize = 8;
const ATTEMPTS: u32 = 6;

/// Where files go and what they are let in with.
pub struct Door {
    agent: ureq::Agent,
    address: String,
    key: String,
    /// How long the first wait after a refusal is; each one after it is twice
    /// as long.
    wait: Duration,
}

impl Door {
    pub fn new(address: &str, key: &Path) -> Result<Self> {
        let key = std::fs::read_to_string(key).map_err(|e| format!("{}: {e}", key.display()))?.trim().to_string();
        Ok(Self { agent: ureq::AgentBuilder::new().timeout(Duration::from_secs(120)).build(), address: address.into(), key, wait: Duration::from_secs(2) })
    }

    /// Sends one file, again after a longer wait each time the server is out of
    /// breath or out of reach.
    fn send(&self, name: &str, bytes: &[u8]) -> Result<()> {
        let mut trouble = String::new();
        for attempt in 0..ATTEMPTS {
            if attempt > 0 {
                std::thread::sleep(self.wait * 2u32.pow(attempt - 1));
            }
            trouble = match self.agent.put(&format!("{}/{name}", self.address)).set("Authorization", &format!("Bearer {}", self.key)).send_bytes(bytes) {
                Ok(_) => return Ok(()),
                Err(ureq::Error::Status(status @ (429 | 500..), _)) => format!("answered {status}"),
                Err(ureq::Error::Status(status, _)) => return Err(format!("{name} was refused: {status}")),
                Err(error) => error.to_string(),
            };
        }
        Err(format!("{name} could not be put out: {trouble}"))
    }
}

/// Puts out what `folder` has and `is_out` has not. `is_out` holds a copy of
/// everything that is out and gets each file as soon as it is, so a run that is
/// cut short goes on where it stopped.
pub fn run(folder: &Path, is_out: &Path, door: &Door) -> Result<usize> {
    let changed: Vec<String> = out::all(folder)?.into_iter().filter(|name| !is_same(folder, is_out, name)).collect();
    say(&format!("{} files to put out", changed.len()));
    for set in changed.chunk_by(|a, b| a.split('/').next() == b.split('/').next()) {
        send_all(set, folder, is_out, door)?;
    }
    Ok(changed.len())
}

fn is_same(folder: &Path, is_out: &Path, name: &str) -> bool {
    std::fs::read(out::path(is_out, name)).is_ok_and(|there| std::fs::read(out::path(folder, name)).is_ok_and(|here| here == there))
}

fn send_all(names: &[String], folder: &Path, is_out: &Path, door: &Door) -> Result<()> {
    let next = AtomicUsize::new(0);
    let send_some = || -> Result<()> {
        while let Some(name) = names.get(next.fetch_add(1, Ordering::Relaxed)) {
            let (from, to) = (out::path(folder, name), out::path(is_out, name));
            let bytes = std::fs::read(&from).map_err(|e| format!("{}: {e}", from.display()))?;
            door.send(name, &bytes)?;
            std::fs::create_dir_all(to.parent().unwrap_or(is_out)).and_then(|()| std::fs::write(&to, &bytes)).map_err(|e| format!("{}: {e}", to.display()))?;
        }
        Ok(())
    };
    std::thread::scope(|scope| {
        let hands: Vec<_> = (0..AT_ONCE.min(names.len())).map(|_| scope.spawn(send_some)).collect();
        hands.into_iter().map(|hand| hand.join().unwrap_or_else(|_| Err("a file was dropped on its way".into()))).collect()
    })
}

/// Reads the feed and the catalogue back from `address` the way an app does,
/// past what the network still keeps of yesterday's.
pub fn read_back(folder: &Path, address: &str) -> Result<()> {
    for name in [out::CATALOG, out::FEED] {
        let here = out::read(folder, name)?;
        let answer = ureq::get(&format!("{address}/{name}.bin?{}", chrono::Utc::now().timestamp())).call().map_err(|e| format!("{name}: {e}"))?;
        let mut bytes = Vec::new();
        std::io::Read::read_to_end(&mut answer.into_reader(), &mut bytes).map_err(|e| format!("{name}: {e}"))?;
        let there = if bytes.starts_with(&[0x1f, 0x8b]) { crate::state::unpacked(&bytes) } else { String::from_utf8_lossy(&bytes).into_owned() };
        if there != here {
            return Err(format!("what is read at {address}/{name}.bin is not what was put out"));
        }
    }
    say("read back as it was put out");
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::io::{BufRead, BufReader, Read, Write};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};

    use super::*;
    use crate::out::tests::TempFolder;

    /// Takes files in the way flaccy-api does and says which, refusing the
    /// first `refusals` of them with a 503.
    fn server(refusals: usize) -> (String, Arc<Mutex<Vec<String>>>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let taken: Arc<Mutex<Vec<String>>> = Arc::default();
        let (kept, left) = (Arc::clone(&taken), Mutex::new(refusals));
        std::thread::spawn(move || {
            for mut stream in listener.incoming().flatten() {
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut head = Vec::new();
                loop {
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) <= 2 {
                        break;
                    }
                    head.push(line.trim().to_string());
                }
                let length = head.iter().find_map(|line| line.to_lowercase().strip_prefix("content-length:")?.trim().parse().ok()).unwrap_or(0);
                let mut body = vec![0; length];
                reader.read_exact(&mut body).unwrap();
                let mut left = left.lock().unwrap();
                let is_let_in = head.iter().any(|line| line == "Authorization: Bearer open sesame");
                let status = if !is_let_in { "401 No" } else if *left > 0 { "503 Busy" } else { "204 Taken" };
                if status.starts_with("204") {
                    kept.lock().unwrap().push(format!("{} {}", head[0].split(' ').take(2).collect::<Vec<_>>().join(" "), crate::state::unpacked(&body)));
                } else {
                    *left = left.saturating_sub(1);
                }
                let _ = write!(stream, "HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            }
        });
        (address, taken)
    }

    fn door(address: &str, folder: &TempFolder, key: &str) -> Door {
        let file = folder.0.join("key");
        std::fs::create_dir_all(&folder.0).unwrap();
        std::fs::write(&file, key).unwrap();
        Door { wait: Duration::from_millis(1), ..Door::new(address, &file).unwrap() }
    }

    fn written(folder: &Path, feed: &str) {
        out::write(folder, out::CATALOG, "the catalogue").unwrap();
        out::write(folder, out::FEED, feed).unwrap();
        out::write_all(folder, out::CHARTS, &[("fi".into(), "charts".into())]).unwrap();
        out::write_all(folder, out::ALBUMS, &[("000".into(), "{}".into()), ("001".into(), "{}".into())]).unwrap();
    }

    #[test]
    fn only_what_changed_is_put_out_and_the_feed_goes_last() {
        let (rig, address) = (TempFolder::new(), server(2));
        let (address, taken) = address;
        let (next, is_out) = (rig.0.join("next"), rig.0.join("out"));
        let door = door(&address, &rig, "open sesame\n");
        written(&next, "monday");
        assert_eq!(run(&next, &is_out, &door), Ok(5));
        let sent = std::mem::take(&mut *taken.lock().unwrap());
        assert_eq!(sent.len(), 5);
        assert!(sent[..2].iter().all(|line| line.starts_with("PUT /albums/00")), "{sent:?}");
        assert_eq!(sent[2..], ["PUT /charts/fi charts", "PUT /catalog the catalogue", "PUT /feed monday"]);
        written(&next, "tuesday");
        assert_eq!(run(&next, &is_out, &door), Ok(1));
        assert_eq!(*taken.lock().unwrap(), ["PUT /feed tuesday"]);
    }

    #[test]
    fn a_wrong_key_stops_at_the_door() {
        let (rig, (address, taken)) = (TempFolder::new(), server(0));
        let next = rig.0.join("next");
        written(&next, "monday");
        let refused = run(&next, &rig.0.join("out"), &door(&address, &rig, "please"));
        assert!(refused.is_err_and(|trouble| trouble.ends_with("was refused: 401")));
        assert!(taken.lock().unwrap().is_empty());
    }
}
