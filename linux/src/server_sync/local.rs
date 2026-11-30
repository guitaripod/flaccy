//! A Flaccy Server running on this computer enrolls Flaccy here without a
//! code, with the key in the server's data folder. The key is readable only by
//! the account that runs the server, and the route that takes it accepts
//! loopback callers only, so no other machine can use it.

use super::worker::Command;
use super::{Connected, Service};
use gtk::glib;
use serde::Deserialize;
use std::path::PathBuf;
#[cfg(test)]
use std::path::Path;
use std::rc::Rc;

const LOG: &str = "server-sync";
const KEY_CHARS: usize = 64;
const KEY_FILE: &str = "local-key";
const DEFAULT_PORT: u16 = 4545;

#[derive(Deserialize)]
struct ServerConfig {
    data_dir: Option<PathBuf>,
    port: Option<u16>,
}

pub(super) struct LocalServer {
    pub url: String,
    key: String,
}

/// Enrolls with the server on this computer when there is one, no server is
/// connected yet, and the person has not turned it off. Silent on any failure:
/// the Add Flaccy Server flow is still there.
pub(super) fn auto_connect(service: &Rc<Service>) {
    let Some(core) = service.core.upgrade() else { return };
    if !core.config.borrow().flaccy_server_auto
        || service.connected()
        || !core.config.borrow().flaccy_server_name.is_empty()
    {
        return;
    }
    let Some(local) = discover() else { return };
    crate::logger::info(LOG, "a Flaccy Server runs on this computer: enrolling");
    let service = Rc::clone(service);
    glib::spawn_future_local(async move {
        match service.connect_local(&local.url, &local.key).await {
            Ok(connected) => {
                if let Some(core) = service.core.upgrade() {
                    core.config.borrow_mut().flaccy_server_library_hidden = true;
                    core.save_config();
                    core.toast(&format!("Synced with {}", connected.server.name));
                }
            }
            Err(failure) => crate::logger::info(
                LOG,
                &format!("the local server did not take this computer: {}", failure.body),
            ),
        }
    });
}

impl Service {
    /// Enrolls this computer with the key of a server on the same machine.
    pub(super) async fn connect_local(
        self: &Rc<Self>,
        url: &str,
        key: &str,
    ) -> Result<Connected, super::failure::Failure> {
        let hint = super::address::short_name(url);
        let (reply, answer) = async_channel::bounded(1);
        let command = Command::ConnectLocal {
            url: url.to_owned(),
            key: key.to_owned(),
            device_name: super::address::device_name(),
            reply,
        };
        if !self.send(command) {
            return Err(super::unavailable(&hint));
        }
        match answer.recv().await {
            Ok(Ok(connected)) => {
                self.remember(&connected.server);
                Ok(connected)
            }
            Ok(Err(failed)) => Err(super::failure_for(&failed.error, failed.stage, &hint)),
            Err(_) => Err(super::unavailable(&hint)),
        }
    }
}

fn discover() -> Option<LocalServer> {
    let config_path = dirs::config_dir()?.join("flaccy-server").join("config.toml");
    let parsed: ServerConfig = std::fs::read_to_string(config_path)
        .ok()
        .and_then(|text| toml::from_str(&text).ok())
        .unwrap_or(ServerConfig {
            data_dir: None,
            port: None,
        });
    let data_dir = parsed
        .data_dir
        .unwrap_or_else(|| dirs::data_dir().unwrap_or_default().join("flaccy-server"));
    let port = parsed.port.filter(|port| *port > 0).unwrap_or(DEFAULT_PORT);
    let key = std::fs::read_to_string(data_dir.join(KEY_FILE))
        .ok()?
        .trim()
        .to_owned();
    if !is_key(&key) {
        return None;
    }
    Some(LocalServer {
        url: format!("http://127.0.0.1:{port}"),
        key,
    })
}

fn is_key(text: &str) -> bool {
    text.len() == KEY_CHARS && text.bytes().all(|byte| byte.is_ascii_hexdigit())
}

/// The key file named by a server data folder, for the tests.
#[cfg(test)]
fn key_in(data_dir: &Path) -> Option<String> {
    let key = std::fs::read_to_string(data_dir.join(KEY_FILE)).ok()?;
    let key = key.trim().to_owned();
    is_key(&key).then_some(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_is_sixty_four_hex_characters() {
        assert!(is_key(&"a".repeat(64)));
        assert!(!is_key(&"a".repeat(63)));
        assert!(!is_key(&"z".repeat(64)));
    }

    #[test]
    fn the_key_is_read_from_the_data_folder() {
        let dir = std::env::temp_dir().join(format!("flaccy-client-local-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        assert_eq!(key_in(&dir), None);
        let key = "b".repeat(64);
        std::fs::write(dir.join(KEY_FILE), &key).unwrap();
        assert_eq!(key_in(&dir), Some(key));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
