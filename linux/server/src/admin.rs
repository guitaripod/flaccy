//! The administration commands: enroll, user, device, audit and status.
//!
//! They open the security and sync databases directly, so they work whether or
//! not `flaccy-server serve` is running.

use std::io::Write;
use std::time::Duration;

use chrono::{DateTime, SecondsFormat, Utc};
use clap::{Args, Subcommand};
use serde_json::{json, Value};

use crate::backup;
use crate::command::{percent_encode, qr_text};
use crate::config::Config;
use crate::credentials;
use crate::lastfm;
use crate::lan_identity::LanIdentity;
use crate::native::machine_name;
use crate::net::{lan, tailnet};
use crate::reach::{self, DeviceReach};
use crate::security::{self, Device, Role, User, WaitingRequest};
use crate::state::AppState;

const MAX_TTL: Duration = Duration::from_secs(24 * 60 * 60);
const CODE_GROUP: usize = 5;

/// Writes a line to standard output; the commands' answers are data, not log lines.
pub(crate) fn say(text: &str) {
    let _ = writeln!(std::io::stdout(), "{text}");
}

/// `flaccy-server enroll ...`
#[derive(Args, Debug)]
pub struct EnrollArgs {
    /// Account the device joins. Not the device's name.
    ///
    /// Must already exist (`flaccy-server user list`), except on a server with no accounts yet, where this creates the admin. Omit it to use the first admin. The phone or iPad sends its own name when it connects; see that name with `flaccy-server device list`.
    #[arg(long)]
    pub user: Option<String>,
    /// Address the device uses to reach this server.
    ///
    /// Default is `http://<this machine's name>:<port>` on the tailnet. With `lan = true` the default is this network's https address, alone or as the fallback. Pass an https URL when something in front of the server terminates TLS.
    #[arg(long)]
    pub url: Option<String>,
    /// How long the code works: a number of seconds, or a number with s, m or h.
    ///
    /// From 1 second to 24h. A bare number is seconds. Default is 10m. The code works once, even if time remains.
    #[arg(long, default_value = "10m")]
    pub ttl: String,
    /// Print one JSON object and no QR code.
    ///
    /// Fields: link, code, url, user, expiresAt. `code` and `link` are secrets.
    #[arg(long)]
    pub json: bool,
}

/// `flaccy-server user ...`
#[derive(Subcommand, Debug)]
pub enum UserAction {
    /// Add an account. The name is the account, not a device.
    ///
    /// The device that later enrolls for this account sends its own name.
    #[command(after_help = "\
Examples:
  flaccy-server user add sam
  flaccy-server user add sam --role guest")]
    Add {
        /// Account name, 1 to 80 printable characters. Not a device name.
        name: String,
        /// Role: admin, member, guest or pending. Default member.
        ///
        /// admin can do everything. member keeps their own playlists, loves, ratings and listens, and can edit shared playlists. guest reads what is shared and stores nothing. pending may do nothing until an admin sets a role.
        #[arg(long, default_value = "member")]
        role: String,
    },
    /// List accounts: name, role, id.
    List,
    /// Change an account's role. Refuses to demote the last admin.
    ///
    /// The role is admin, member, guest or pending.
    #[command(after_help = "\
Examples:
  flaccy-server user role sam admin")]
    Role {
        /// Account name from `user list`.
        name: String,
        /// New role: admin, member, guest or pending.
        role: String,
    },
}

/// `flaccy-server device ...`
#[derive(Subcommand, Debug)]
pub enum DeviceAction {
    /// List devices, revoked ones included and marked.
    ///
    /// Columns: id, account, the name the device sent, platform, last seen. `revoke` takes the id, not the name.
    List {
        /// Only this account's devices. An account from `user list`, not a device name.
        #[arg(long)]
        user: Option<String>,
    },
    /// List the devices that ask to join, with the code each one shows.
    ///
    /// An Apple TV asks when Flaccy on it chooses this server. A question waits ten minutes.
    Waiting,
    /// Let a device that asks to join in, by the code on its screen.
    ///
    /// It becomes a device of `--user`, or of the first admin. Flaccy on a phone or computer that already uses this server asks the same question by itself.
    Allow {
        /// The four digits the device shows.
        code: String,
        /// The account it plays as. An account from `user list`, not a device name.
        #[arg(long)]
        user: Option<String>,
    },
    /// Turn a device that asks to join away, by the code on its screen.
    Deny {
        /// The four digits the device shows.
        code: String,
    },
    /// Revoke a device by the id from `device list`. It is refused from its next request.
    ///
    /// Revoking twice says it was already revoked. The argument is the id, not the device's name.
    Revoke {
        /// Device id from `device list`.
        id: String,
    },
}

/// `flaccy-server audit ...`
#[derive(Subcommand, Debug)]
pub enum AuditAction {
    /// Walk the hash chain of account, device and role changes.
    ///
    /// Prints the entry count when nothing was edited or removed. Names the first broken entry and exits 1 when something was.
    Verify,
}

fn storage(error: impl std::fmt::Display) -> String {
    error.to_string()
}

async fn open_security(config: &Config) -> Result<security::Store, String> {
    security::Store::open(&config.security_path()).await.map_err(storage)
}

fn parse_role(word: &str) -> Result<Role, String> {
    Role::parse(word).ok_or_else(|| format!("'{word}' is not a role. Use admin, member, guest or pending."))
}

/// Reads `90`, `30s`, `10m` or `2h` as a duration of at least a second and at most a day.
pub(crate) fn parse_ttl(text: &str) -> Result<Duration, String> {
    let trimmed = text.trim();
    let (digits, unit) = match trimmed.char_indices().find(|(_, c)| !c.is_ascii_digit()) {
        Some((at, _)) => trimmed.split_at(at),
        None => (trimmed, "s"),
    };
    let multiplier = match unit {
        "s" => 1,
        "m" => 60,
        "h" => 3600,
        _ => return Err(bad_ttl(text)),
    };
    let seconds: u64 = digits.parse().map_err(|_| bad_ttl(text))?;
    let ttl = Duration::from_secs(seconds.saturating_mul(multiplier));
    if ttl.is_zero() || ttl > MAX_TTL {
        return Err(bad_ttl(text));
    }
    Ok(ttl)
}

fn bad_ttl(text: &str) -> String {
    format!("'{text}' is not a usable --ttl. Use a number of seconds or a number with s, m or h, between 1 second and 24h, for example 10m.")
}

/// The `flaccy://server` link a device opens to enroll: `url` to try first, `alt` when that cannot be reached,
/// and `pin` for every `https` address in it (docs/server/PROTOCOL.md section 3.4).
pub(crate) fn enrollment_link(reach: &DeviceReach, code: &str, name: &str) -> String {
    let mut link = format!(
        "flaccy://server?url={}&enroll={}&name={}",
        percent_encode(&reach.url),
        percent_encode(code),
        percent_encode(name)
    );
    if let Some(pin) = &reach.pin {
        link.push_str(&format!("&pin={}", percent_encode(pin)));
    }
    for alternate in &reach.alternates {
        link.push_str(&format!("&alt={}", percent_encode(alternate)));
    }
    link
}

fn grouped(code: &str) -> String {
    code.as_bytes()
        .chunks(CODE_GROUP)
        .map(|chunk| String::from_utf8_lossy(chunk).into_owned())
        .collect::<Vec<_>>()
        .join("-")
}

async fn enrollee(security: &security::Store, name: &str) -> Result<User, String> {
    if let Some(user) = security.find_user_by_name(name).await.map_err(storage)? {
        return Ok(user);
    }
    if security.list_users().await.map_err(storage)?.is_empty() {
        return security.create_user(name, Role::Admin).await.map_err(storage);
    }
    Err(format!("There is no user called '{name}'. Add one with `flaccy-server user add {name}`, then enroll again."))
}

async fn first_admin(security: &security::Store) -> Result<User, String> {
    let users = security.list_users().await.map_err(storage)?;
    users
        .into_iter()
        .find(|user| user.role == Role::Admin)
        .ok_or_else(|| "This server has no users yet. Run `flaccy-server enroll --user <name>` to make the first one, or `flaccy-server setup`.".to_owned())
}

/// `enroll`: makes a ten-minute code for a user and prints it once with its link and QR code.
pub async fn enroll(config: &Config, args: EnrollArgs) -> Result<(), String> {
    let ttl = parse_ttl(&args.ttl)?;
    let security = open_security(config).await?;
    let user = match &args.user {
        Some(name) => enrollee(&security, name).await?,
        None => first_admin(&security).await?,
    };
    let code = security.create_enrollment(&user.id, ttl).await.map_err(storage)?;
    let reach = command_line_reach(config, args.url)?;
    let link = enrollment_link(&reach, &code, machine_name());
    let expires = (Utc::now() + chrono::Duration::from_std(ttl).unwrap_or_default()).to_rfc3339_opts(SecondsFormat::Secs, true);
    if args.json {
        say(&json!({
            "link": link,
            "code": code,
            "url": reach.url,
            "alternates": reach.alternates,
            "pin": reach.pin,
            "user": user.name,
            "expiresAt": expires
        })
        .to_string());
        return Ok(());
    }
    say(&format!("Enrollment for {} (shown once, valid until {expires}):", user.name));
    say(&format!("  {}", grouped(&code)));
    say(&format!("\nScan this in Flaccy to add the server, or open the link on the device:\n{}", qr_text(&link)?));
    say(&link);
    Ok(())
}

/// Where `enroll` sends a device: `--url` when given, otherwise the tailnet by this machine's name and, with
/// `lan = true`, this network's address with the pin of the key the server made when it first shared here.
fn command_line_reach(config: &Config, url: Option<String>) -> Result<DeviceReach, String> {
    let sharing_locally = config.shares_on_local_network();
    let pin = if sharing_locally { LanIdentity::read_pin(&config.data_dir())? } else { None };
    if sharing_locally && pin.is_none() {
        return Err("This server has not shared on this network yet. Start it once with `lan = true` (`flaccy-server serve`, or restart its service), then make the code again.".to_owned());
    }
    if let Some(url) = url {
        return Ok(DeviceReach { url, alternates: Vec::new(), pin });
    }
    let tailnet_up = tailnet::addresses().map(|found| !found.is_empty()).unwrap_or(false);
    let tailnet = (tailnet_up || !sharing_locally).then(|| format!("http://{}:{}", machine_name(), config.port));
    let local = pin.as_deref().and_then(|pin| {
        let found = lan::discover(true).ok()?;
        let bound: Vec<std::net::SocketAddr> = found.local.iter().map(|ip| std::net::SocketAddr::new(*ip, config.port)).collect();
        let (name, answers) = reach::bonjour_source(config);
        reach::local_reach(&bound, &name, answers, pin)
    });
    reach::device_reach(tailnet, local, None).ok_or_else(|| {
        "This machine has no address on a local network and Tailscale is not up, so no device could reach it. Join a network or start Tailscale, then make the code again.".to_owned()
    })
}

/// `user ...`
pub async fn user(config: &Config, action: UserAction) -> Result<(), String> {
    let security = open_security(config).await?;
    match action {
        UserAction::Add { name, role } => {
            let user = security.create_user(&name, parse_role(&role)?).await.map_err(storage)?;
            say(&format!("Added {} as {}.", user.name, user.role.as_str()));
        }
        UserAction::List => {
            for user in security.list_users().await.map_err(storage)? {
                say(&format!("{:<24} {:<8} {}", user.name, user.role.as_str(), user.id));
            }
        }
        UserAction::Role { name, role } => {
            let target = security
                .find_user_by_name(&name)
                .await
                .map_err(storage)?
                .ok_or_else(|| format!("There is no user called '{name}'. List the users with `flaccy-server user list`."))?;
            security.set_role(&target.id, parse_role(&role)?).await.map_err(storage)?;
            say(&format!("{} is now {}.", target.name, role));
        }
    }
    Ok(())
}

fn describe_moment(millis: Option<i64>) -> String {
    millis
        .and_then(DateTime::<Utc>::from_timestamp_millis)
        .map(|moment| moment.to_rfc3339_opts(SecondsFormat::Secs, true))
        .unwrap_or_else(|| "never".to_owned())
}

fn device_line(device: &Device, owner: &str) -> String {
    let revoked = device.revoked_at.map(|at| format!("  revoked {}", describe_moment(Some(at)))).unwrap_or_default();
    format!(
        "{}  {:<16} {:<20} {:<8} last seen {}{revoked}",
        device.id,
        owner,
        device.name,
        device.platform,
        describe_moment(device.last_seen_at)
    )
}

/// `device ...`
pub async fn device(config: &Config, action: DeviceAction) -> Result<(), String> {
    let security = open_security(config).await?;
    match action {
        DeviceAction::List { user } => {
            let users = security.list_users().await.map_err(storage)?;
            let scope = match user {
                Some(name) => Some(
                    users
                        .iter()
                        .find(|candidate| candidate.name.eq_ignore_ascii_case(&name))
                        .map(|found| found.id.clone())
                        .ok_or_else(|| format!("There is no user called '{name}'. List the users with `flaccy-server user list`."))?,
                ),
                None => None,
            };
            let devices = security.list_devices(scope.as_ref()).await.map_err(storage)?;
            if devices.is_empty() {
                say("No devices. Enroll one with `flaccy-server enroll --user <name>`.");
            }
            for device in &devices {
                let owner = users.iter().find(|user| user.id == device.user_id).map(|user| user.name.as_str()).unwrap_or("?");
                say(&device_line(device, owner));
            }
        }
        DeviceAction::Waiting => {
            let waiting = security.waiting_requests().await.map_err(storage)?;
            if waiting.is_empty() {
                say("No device is asking to join.");
            }
            for request in &waiting {
                say(&format!("{}  {:<20} {:<8} asked {}", request.code, request.name, request.platform, describe_moment(Some(request.created_at))));
            }
        }
        DeviceAction::Allow { code, user } => {
            let user = match &user {
                Some(name) => existing_user(&security, name).await?,
                None => first_admin(&security).await?,
            };
            let request = answer_by_code(&security, &code, &user, true).await?;
            say(&format!("{} is in. It plays as {}.", request.name, user.name));
        }
        DeviceAction::Deny { code } => {
            let request = answer_by_code(&security, &code, &first_admin(&security).await?, false).await?;
            say(&format!("Turned {} away.", request.name));
        }
        DeviceAction::Revoke { id } => {
            let revoked = security.revoke_device(&security::DeviceId(id.clone())).await.map_err(storage)?;
            if revoked {
                say(&format!("Revoked {id}. The device is refused from its next request."));
            } else {
                say(&format!("{id} was already revoked."));
            }
        }
    }
    Ok(())
}

async fn existing_user(security: &security::Store, name: &str) -> Result<User, String> {
    let found = security.find_user_by_name(name).await.map_err(storage)?;
    found.ok_or_else(|| format!("There is no user called '{name}'. List the users with `flaccy-server user list`."))
}

/// Answers the waiting device that shows `code`, however the digits were typed.
async fn answer_by_code(security: &security::Store, code: &str, user: &User, allow: bool) -> Result<WaitingRequest, String> {
    let digits: String = code.chars().filter(char::is_ascii_digit).collect();
    let nobody = || format!("No device is asking with the code {code}. A question waits ten minutes; see `flaccy-server device waiting`.");
    let waiting = security.waiting_requests().await.map_err(storage)?;
    let request = waiting.into_iter().find(|request| request.code == digits).ok_or_else(nobody)?;
    security.answer_request(&request.id, &user.id, allow).await.map_err(storage)?.ok_or_else(nobody)?;
    Ok(request)
}

/// `audit verify`
pub async fn audit(config: &Config, action: AuditAction) -> Result<(), String> {
    let security = open_security(config).await?;
    match action {
        AuditAction::Verify => {
            security.verify_audit().await.map_err(storage)?;
            let entries = security.audit_len().await.map_err(storage)?;
            say(&format!("The audit trail is intact: {entries} entries."));
        }
    }
    Ok(())
}

fn file_bytes(path: &std::path::Path) -> u64 {
    let name = path.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
    ["", "-wal"]
        .iter()
        .filter_map(|suffix| std::fs::metadata(path.with_file_name(format!("{name}{suffix}"))).ok())
        .map(|metadata| metadata.len())
        .sum()
}

fn megabytes(bytes: u64) -> String {
    format!("{:.1} MB", bytes as f64 / 1_048_576.0)
}

/// `status`: library counts, the account and keys, and the sync block, as text or JSON.
pub async fn status(config: Config, as_json: bool) -> Result<(), String> {
    let account = credentials::load(&config.credentials_path())?;
    let state = AppState::open(config).await?;
    let report = report(&state, account).await?;
    if as_json {
        say(&serde_json::to_string_pretty(&report).map_err(storage)?);
    } else {
        print_report(&report);
    }
    Ok(())
}

async fn report(state: &AppState, account: Option<credentials::Credentials>) -> Result<Value, String> {
    let config = &state.0.config;
    let (songs, albums, artists) = {
        let catalog = state.catalog();
        (catalog.song_count(), catalog.albums().len(), catalog.artists().len())
    };
    let users = state.0.security.list_users().await.map_err(storage)?;
    let devices = state.0.security.list_devices(None).await.map_err(storage)?;
    let stats = state.0.sync.stats().await.map_err(storage)?;
    let last_backup = backup::last_status(&state.0.security).await?;
    let lastfm = lastfm::status::gather(&state.0.sync, &state.0.security).await?;
    let last_scan = state
        .0
        .store
        .state("lastScanAt")
        .map(|at| json!({ "at": at, "summary": state.0.store.state("lastScanSummary").unwrap_or_default() }));
    let scanning = crate::scan_progress::current_for_status(state).map(|(read, total)| json!({ "read": read, "total": total }));
    let keys: Vec<Value> = account
        .as_ref()
        .map(|account| account.keys.iter().map(|key| json!({ "name": key.name, "created": key.created })).collect())
        .unwrap_or_default();
    let worker = state.clone();
    let lookups = tokio::task::spawn_blocking(move || crate::lookups::counted(&worker)).await.map_err(storage)?;
    let account_block = account
        .as_ref()
        .map(|account| json!({ "username": account.username, "passwordSet": !account.password.is_empty() }));
    Ok(json!({
        "musicFolder": state.music_root().display().to_string(),
        "dataFolder": config.data_dir().display().to_string(),
        "library": { "songs": songs, "albums": albums, "artists": artists, "playlists": state.0.store.playlist_count() },
        "lastScan": last_scan,
        "scanning": scanning,
        "account": account_block,
        "apiKeys": keys,
        "backup": { "lastAt": last_backup.last_at, "ok": last_backup.last_ok, "error": last_backup.last_error },
        "lastfm": lastfm::status::report(&lastfm, config.lastfm.api_key().is_some()),
        "lookups": &lookups,
        "lookupsLine": lookups.describe(),
        "sync": {
            "users": users.len(),
            "devices": devices.iter().filter(|device| device.revoked_at.is_none()).count(),
            "revokedDevices": devices.iter().filter(|device| device.revoked_at.is_some()).count(),
            "head": stats.head,
            "playlists": stats.playlists,
            "entries": stats.entries,
            "listens": stats.listens,
            "databaseBytes": {
                "library": file_bytes(&config.database_path()),
                "security": file_bytes(&config.security_path()),
                "state": stats.bytes,
            },
        },
    }))
}

fn text(value: &Value) -> String {
    value.as_str().map(str::to_owned).unwrap_or_else(|| value.to_string())
}

fn print_report(report: &Value) {
    let library = &report["library"];
    say(&format!("Music folder: {}", text(&report["musicFolder"])));
    say(&format!("Data folder:  {}", text(&report["dataFolder"])));
    say(&format!(
        "Library:      {} songs, {} albums, {} artists, {} playlists",
        library["songs"], library["albums"], library["artists"], library["playlists"]
    ));
    if let (Some(read), Some(total)) = (report["scanning"]["read"].as_u64(), report["scanning"]["total"].as_u64()) {
        say(&format!("Scanning:     {}", crate::scan_progress::status_line(read as usize, total as usize)));
    }
    match report["lastScan"].as_object() {
        Some(scan) => say(&format!("Last scan:    {} ({})", text(&scan["at"]), text(&scan["summary"]))),
        None => say("Last scan:    never; run `flaccy-server scan` or `flaccy-server serve`"),
    }
    say(&format!("Lookups:      {}", text(&report["lookupsLine"])));
    match report["account"].as_object() {
        Some(account) if account["passwordSet"] == json!(true) => {
            say(&format!("Account:      {} (password set)", text(&account["username"])))
        }
        Some(account) => say(&format!("Account:      {} (no password; API keys only)", text(&account["username"]))),
        None => say("Account:      none; run `flaccy-server password set`"),
    }
    let keys = report["apiKeys"].as_array().cloned().unwrap_or_default();
    say(&format!("API keys:     {}", if keys.is_empty() { "none".to_owned() } else { keys.len().to_string() }));
    for key in keys {
        say(&format!("  {}  created {}", text(&key["name"]), text(&key["created"])));
    }
    print_sync(&report["sync"]);
    print_backup(&report["backup"]);
}

fn print_backup(backup: &Value) {
    match (backup["lastAt"].as_str(), backup["ok"].as_bool()) {
        (Some(at), Some(true)) => say(&format!("Last backup:  {at}")),
        (Some(at), _) => say(&format!("Last backup:  FAILED at {at}: {}", text(&backup["error"]))),
        _ => say("Last backup:  never; run `flaccy-server backup`"),
    }
}

fn print_sync(sync: &Value) {
    say(&format!(
        "Sync:         {} users, {} devices ({} revoked), head {}, {} playlists, {} entries, {} listens",
        sync["users"], sync["devices"], sync["revokedDevices"], sync["head"], sync["playlists"], sync["entries"], sync["listens"]
    ));
    let sizes = &sync["databaseBytes"];
    let size = |name: &str| megabytes(sizes[name].as_u64().unwrap_or(0));
    say(&format!(
        "Databases:    library {}, security {}, state {}",
        size("library"),
        size("security"),
        size("state")
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ttl_accepts_seconds_minutes_and_hours() {
        assert_eq!(parse_ttl("90").unwrap(), Duration::from_secs(90));
        assert_eq!(parse_ttl("30s").unwrap(), Duration::from_secs(30));
        assert_eq!(parse_ttl("10m").unwrap(), Duration::from_secs(600));
        assert_eq!(parse_ttl("2h").unwrap(), Duration::from_secs(7200));
    }

    #[test]
    fn ttl_refuses_nonsense_zero_and_more_than_a_day() {
        for bad in ["", "m", "0", "0m", "10x", "-5", "25h", "1d", "1.5m"] {
            assert!(parse_ttl(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn the_link_escapes_every_value() {
        let reach = DeviceReach { url: "http://my box:4545".into(), alternates: Vec::new(), pin: None };
        let link = enrollment_link(&reach, "ABC", "My Mac");
        assert_eq!(link, "flaccy://server?url=http%3A%2F%2Fmy%20box%3A4545&enroll=ABC&name=My%20Mac");
    }

    #[test]
    fn a_local_network_link_carries_its_pin_and_fallback() {
        let reach = DeviceReach {
            url: "http://100.64.0.1:4545".into(),
            alternates: vec!["https://arch.local:4545".into(), "https://192.168.1.5:4545".into()],
            pin: Some("Ab-_9".into()),
        };
        assert_eq!(
            enrollment_link(&reach, "ABC", "arch"),
            "flaccy://server?url=http%3A%2F%2F100.64.0.1%3A4545&enroll=ABC&name=arch&pin=Ab-_9&alt=https%3A%2F%2Farch.local%3A4545&alt=https%3A%2F%2F192.168.1.5%3A4545"
        );
    }

    #[test]
    fn codes_group_by_five() {
        assert_eq!(grouped("ABCDEFGHIJKL"), "ABCDE-FGHIJ-KL");
    }
}
