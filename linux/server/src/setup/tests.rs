use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};

use tokio::net::TcpListener;

use super::*;
use crate::runner::fake::FakeRunner;
use crate::terminal::ScriptedTerminal;

const TAILSCALE_JSON: &str = r#"{"Version":"1.78.1-t1-g2","BackendState":"Running","Self":{"HostName":"arch","DNSName":"arch.tail1234.ts.net.","TailscaleIPs":["100.91.211.44"]}}"#;

struct Sandbox {
    root: PathBuf,
}

impl Sandbox {
    fn new(label: &str) -> Self {
        let root = std::env::temp_dir().join(format!("flaccy-setup-{label}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(root.join("music")).unwrap();
        Self { root }
    }

    fn environment<'a>(&self, runner: &'a FakeRunner, platform: Platform) -> SetupEnvironment<'a> {
        SetupEnvironment {
            config_path: self.root.join("config").join("flaccy-server").join("config.toml"),
            config_is_explicit: false,
            home: self.root.clone(),
            config_dir: self.root.join("config"),
            executable: PathBuf::from("/usr/bin/flaccy-server"),
            platform,
            user: "marcus".to_owned(),
            runner,
            ready_wait: Duration::from_millis(50),
            data_dir: Some(self.root.join("data")),
        }
    }

    fn args(&self, port: u16) -> SetupArgs {
        SetupArgs { yes: true, music: Some(self.root.join("music")), name: Some("marcus".to_owned()), port: Some(port), no_lan: false }
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

fn working_runner() -> FakeRunner {
    FakeRunner::default()
        .on("tailscale status --json", FakeRunner::ok(TAILSCALE_JSON))
        .on("systemctl", FakeRunner::ok(""))
        .on("loginctl show-user", FakeRunner::ok("Linger=no\n"))
        .on("loginctl enable-linger", FakeRunner::ok(""))
}

/// A port nobody listens on, from below the ones a system hands out itself, so no other test's server gets it meanwhile.
async fn free_port() -> u16 {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    loop {
        let place = std::process::id() % 100 * 100 + NEXT.fetch_add(1, Ordering::Relaxed) % 100;
        let port = 20_000 + place as u16;
        if TcpListener::bind(("127.0.0.1", port)).await.is_ok() {
            return port;
        }
    }
}

#[test]
fn numbers_group_by_thousands() {
    assert_eq!(grouped(0), "0");
    assert_eq!(grouped(612), "612");
    assert_eq!(grouped(7412), "7,412");
    assert_eq!(grouped(1_234_567), "1,234,567");
    assert_eq!(counted(1, "song", "songs"), "1 song");
    assert_eq!(counted(7412, "song", "songs"), "7,412 songs");
}

#[tokio::test]
async fn a_machine_without_tailscale_shares_on_this_network() {
    let sandbox = Sandbox::new("lanonly");
    let runner = FakeRunner::default().on("systemctl", FakeRunner::ok("")).on("loginctl show-user", FakeRunner::ok("Linger=yes\n"));
    let environment = sandbox.environment(&runner, Platform::Linux);
    let mut terminal = ScriptedTerminal::silent();
    execute(&environment, &mut terminal, sandbox.args(free_port().await)).await.unwrap();
    let out = &terminal.output;
    assert!(out.contains("Tailscale: not installed. Devices on this network connect directly"), "{out}");
    assert!(out.contains("This network: "), "{out}");
    assert!(std::fs::read_to_string(&environment.config_path).unwrap().contains("lan = true"));
    assert!(sandbox.root.join("data").join(crate::lan_identity::KEY_FILE).exists());
    let has_local_address = crate::net::lan::discover(true).map(|found| !found.local.is_empty()).unwrap_or(false);
    if has_local_address {
        assert!(out.contains("flaccy://server?url=https%3A%2F%2F") && out.contains("&pin="), "{out}");
    } else {
        assert!(out.contains("no address on a local network"), "{out}");
    }
}

#[tokio::test]
async fn an_existing_setup_without_any_reach_is_offered_this_network() {
    let sandbox = Sandbox::new("offerlan");
    let runner = FakeRunner::default().on("systemctl", FakeRunner::ok("")).on("loginctl show-user", FakeRunner::ok("Linger=yes\n"));
    let environment = sandbox.environment(&runner, Platform::Linux);
    let port = free_port().await;
    write_config(&environment.config_path, &sandbox.root.join("music"), port, false, environment.data_dir.as_deref()).unwrap();
    let mut terminal = ScriptedTerminal::silent();
    let _ = execute(&environment, &mut terminal, sandbox.args(port)).await;
    let text = std::fs::read_to_string(&environment.config_path).unwrap();
    assert_eq!(text.lines().filter(|line| line.trim_start().starts_with("lan ")).collect::<Vec<_>>(), vec!["lan = true"], "{text}");
    assert!(Config::load(&environment.config_path).unwrap().lan);
}

#[test]
fn turning_sharing_on_replaces_the_lan_line_and_stays_out_of_tables() {
    assert_eq!(super::with_lan_on("music_folder = \"/m\"\nlan = false\n"), "music_folder = \"/m\"\nlan = true\n");
    assert_eq!(
        super::with_lan_on("music_folder = \"/m\"\nlan_name = \"den\"\n\n[lastfm]\nlan = false\n"),
        "music_folder = \"/m\"\nlan_name = \"den\"\n\nlan = true\n[lastfm]\nlan = false\n"
    );
    assert_eq!(super::with_lan_on("port = 4545"), "port = 4545\nlan = true\n");
    assert_eq!(super::with_lan_on(""), "lan = true\n");
}

#[tokio::test]
async fn tailscale_only_without_tailscale_gets_the_documented_sentence_and_no_config() {
    let sandbox = Sandbox::new("notailscale");
    let runner = FakeRunner::default();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let mut terminal = ScriptedTerminal::silent();
    let mut args = sandbox.args(4545);
    args.no_lan = true;
    let error = execute(&environment, &mut terminal, args).await.unwrap_err();
    assert_eq!(
        error,
        "Tailscale isn't running on this machine. Flaccy Server reaches your devices through it. Install it from tailscale.com/download, sign in, then run this again."
    );
    assert!(!environment.config_path.exists());
}

#[tokio::test]
async fn a_taken_port_names_its_holder() {
    let sandbox = Sandbox::new("port");
    let held = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = held.local_addr().unwrap().port();
    let runner = working_runner().on("ss", FakeRunner::ok("LISTEN 0 1 127.0.0.1:1 0.0.0.0:* users:((\"navidrome\",pid=1,fd=3))"));
    let environment = sandbox.environment(&runner, Platform::Linux);
    let mut terminal = ScriptedTerminal::silent();
    let error = execute(&environment, &mut terminal, sandbox.args(port)).await.unwrap_err();
    assert_eq!(error, format!("Port {port} is in use by navidrome. Run `flaccy-server setup --port {}`, or stop that program and run this again.", port + 1));
    assert!(!environment.config_path.exists());
}

#[tokio::test]
async fn a_port_another_flaccy_server_has_is_not_taken_for_this_one() {
    let sandbox = Sandbox::new("foreign");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let port = probe::fake::flaccy_server().await;
    let first = execute(&environment, &mut ScriptedTerminal::silent(), sandbox.args(port)).await.unwrap_err();
    assert!(first.starts_with(&format!("Port {port} is in use by another Flaccy Server. Run `flaccy-server setup --port ")), "{first}");
    write_config(&environment.config_path, &sandbox.root.join("music"), port, false, environment.data_dir.as_deref()).unwrap();
    let mut terminal = ScriptedTerminal::silent();
    let error = execute(&environment, &mut terminal, sandbox.args(port)).await.unwrap_err();
    assert!(error.contains(&format!("answers on port {port}")) && error.contains("another account") && error.contains("config.toml"), "{error}");
    assert!(terminal.output.ends_with("... not started.\n") && !terminal.output.contains("flaccy://"), "{}", terminal.output);
    assert!(!runner.calls.borrow().iter().any(|call| call.starts_with("systemctl")));
}

#[tokio::test]
async fn a_missing_music_folder_stops_before_anything_is_written() {
    let sandbox = Sandbox::new("nofolder");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let mut terminal = ScriptedTerminal::silent();
    let mut args = sandbox.args(free_port().await);
    args.music = Some(sandbox.root.join("nowhere"));
    let error = execute(&environment, &mut terminal, args).await.unwrap_err();
    assert!(error.contains("There is no folder at") && error.contains("nowhere"), "{error}");
    assert!(!environment.config_path.exists());
}

#[tokio::test]
async fn a_first_run_follows_the_conversation_and_a_second_keeps_the_setup() {
    let sandbox = Sandbox::new("flow");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let port = free_port().await;
    let mut first = ScriptedTerminal::silent();
    execute(&environment, &mut first, sandbox.args(port)).await.unwrap();
    let out = first.output.clone();
    let expected_order = [
        "Flaccy Server ",
        "Where is your music? ",
        "  That folder has no music yet. Flaccy Server will pick files up as you add them.",
        "Tailscale: connected as arch (100.91.211.44).",
        "This network: ",
        "Your name on this server? marcus",
        &format!("Starting the server on port {port}... started, but not answering yet."),
        "Keeping it running after you log out... done (flaccy-server.service).",
        "Scan this with the camera in Flaccy on your iPhone:",
        "On a Mac or Linux, paste this link into Flaccy's Add Flaccy Server window:",
        &format!("  flaccy://server?url=http%3A%2F%2Farch%3A{port}&enroll="),
        "&name=arch",
        "The code works once and expires in 10 minutes. Make another with `flaccy-server enroll`.",
    ];
    let mut from = 0;
    for needle in expected_order {
        let at = out[from..].find(needle).unwrap_or_else(|| panic!("missing or out of order: {needle}\n{out}"));
        from += at;
    }
    let config = std::fs::read_to_string(&environment.config_path).unwrap();
    assert!(config.contains(&format!("port = {port}")) && config.contains("mode = \"easy\"") && config.contains("lan = true"), "{config}");
    let unit = sandbox.root.join("config/systemd/user/flaccy-server.service");
    assert!(std::fs::read_to_string(unit).unwrap().contains("ExecStart=/usr/bin/flaccy-server serve"));
    assert!(runner.calls.borrow().iter().any(|call| call == "loginctl enable-linger marcus"));

    let mut second = ScriptedTerminal::silent();
    execute(&environment, &mut second, sandbox.args(port)).await.unwrap();
    assert!(second.output.contains("stays as it is."), "{}", second.output);
    assert!(second.output.contains("Your name on this server: marcus"), "{}", second.output);
    assert!(second.output.contains("--music and --port are ignored"), "{}", second.output);
    assert_ne!(code_of(&out), code_of(&second.output));
    assert_eq!(std::fs::read_to_string(&environment.config_path).unwrap(), config);
}

fn code_of(output: &str) -> String {
    let after = output.split("&enroll=").nth(1).unwrap();
    after.split('&').next().unwrap().to_owned()
}

#[tokio::test]
async fn a_server_already_answering_is_left_running() {
    let sandbox = Sandbox::new("running");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let port = probe::fake::flaccy_server().await;
    let _running = DataDirLock::acquire(&sandbox.root.join("data")).unwrap();
    write_config(&environment.config_path, &sandbox.root.join("music"), port, false, environment.data_dir.as_deref()).unwrap();
    let mut terminal = ScriptedTerminal::silent();
    execute(&environment, &mut terminal, sandbox.args(port)).await.unwrap();
    assert!(terminal.output.contains(&format!("Starting the server on port {port}... already running.")), "{}", terminal.output);
    assert!(!runner.calls.borrow().iter().any(|call| call.starts_with("systemctl")));
}

fn windows_runner(firewall: &str) -> FakeRunner {
    working_runner()
        .on("powershell", FakeRunner::ok(firewall))
        .on("reg add", FakeRunner::ok(""))
        .on("taskkill", FakeRunner::fails("not found"))
        .on("start", FakeRunner::ok(""))
        .on("administrator cmd.exe", FakeRunner::ok(""))
}

/// A PC whose programs are unpacked in the sandbox.
fn windows_environment<'a>(sandbox: &Sandbox, runner: &'a FakeRunner) -> SetupEnvironment<'a> {
    std::fs::write(sandbox.root.join("flaccy-serverw.exe"), b"").unwrap();
    SetupEnvironment { executable: sandbox.root.join(service::SERVER_PROGRAM), ..sandbox.environment(runner, Platform::Windows) }
}

#[tokio::test]
async fn windows_opens_its_firewall_before_the_server_first_listens() {
    let sandbox = Sandbox::new("firewall");
    let runner = windows_runner("profiles 4\nguarded 4\n");
    let environment = windows_environment(&sandbox, &runner);
    let mut terminal = ScriptedTerminal::silent();
    execute(&environment, &mut terminal, sandbox.args(free_port().await)).await.unwrap();
    assert!(terminal.output.contains("Letting your devices through Windows Firewall... done."), "{}", terminal.output);
    assert!(terminal.output.contains("flaccy://server?url="), "{}", terminal.output);
    let calls = runner.calls.borrow();
    let at = |beginning: &str| calls.iter().position(|call| call.starts_with(beginning)).unwrap_or_else(|| panic!("no {beginning}: {calls:?}"));
    assert!(at("administrator cmd.exe") < at("start "), "{calls:?}");
    assert!(at("reg add HKCU") < at("start "), "{calls:?}");
}

#[tokio::test]
async fn a_firewall_nobody_opened_leaves_the_way_to_do_it() {
    let sandbox = Sandbox::new("refused");
    let runner = windows_runner("profiles 4\nguarded 4\nrule 0 4\n").on("administrator cmd.exe", Err(RunError::Failed("it was not allowed".to_owned())));
    let environment = windows_environment(&sandbox, &runner);
    let mut terminal = ScriptedTerminal::silent();
    execute(&environment, &mut terminal, sandbox.args(free_port().await)).await.unwrap();
    let out = &terminal.output;
    assert!(out.contains("Letting your devices through Windows Firewall... not done, it was not allowed."), "{out}");
    assert!(out.contains("netsh advfirewall firewall delete rule name=all") && out.contains("netsh advfirewall firewall add rule"), "{out}");
    let mut declined = ScriptedTerminal::interactive(&["n"]);
    open_firewall(&environment, &mut declined);
    assert!(declined.output.contains("Windows Firewall... skipped."), "{}", declined.output);
}

#[test]
fn an_open_firewall_and_other_systems_are_not_asked_about() {
    let sandbox = Sandbox::new("open");
    let runner = windows_runner("profiles 2\nguarded 2\nrule 1 2\n");
    let mut terminal = ScriptedTerminal::silent();
    open_firewall(&windows_environment(&sandbox, &runner), &mut terminal);
    open_firewall(&sandbox.environment(&runner, Platform::Linux), &mut terminal);
    assert_eq!(terminal.output, "");
    assert!(!runner.calls.borrow().iter().any(|call| call.starts_with("administrator")));
}

#[test]
fn a_folder_reads_as_it_was_typed_copied_or_dropped_in() {
    let sandbox = Sandbox::new("typed");
    let folder = sandbox.root.join("My Music (FLAC)");
    std::fs::create_dir(&folder).unwrap();
    let shown = folder.display().to_string();
    assert_eq!(typed_folder(&format!(" {shown} ")), folder);
    assert_eq!(typed_folder(&format!("\"{shown}\"")), folder);
    assert_eq!(typed_folder(&format!("'{shown}'")), folder);
    assert_eq!(typed_folder("\"").as_os_str(), "\"");
    if cfg!(not(windows)) {
        let dropped = shown.replace(' ', "\\ ").replace('(', "\\(").replace(')', "\\)");
        assert_eq!(typed_folder(&dropped), folder);
        let odd = sandbox.root.join("back\\slash");
        std::fs::create_dir(&odd).unwrap();
        assert_eq!(typed_folder(&odd.display().to_string()), odd, "a backslash in a real name stays");
    }
}

#[test]
fn the_default_folder_exists_or_is_named_music() {
    let folder = default_music();
    assert!(expand_home(Path::new(&folder)).is_dir() || folder.ends_with("Music"), "{folder}");
}

#[tokio::test]
async fn a_system_without_a_service_manager_says_so_and_still_enrolls() {
    let sandbox = Sandbox::new("other");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Other);
    let mut terminal = ScriptedTerminal::silent();
    execute(&environment, &mut terminal, sandbox.args(free_port().await)).await.unwrap();
    assert!(terminal.output.contains("Service install is not available on this system yet; run `flaccy-server serve`."), "{}", terminal.output);
    assert!(!terminal.output.contains("Press Enter"), "nobody is there to press it");
    assert!(terminal.output.contains("flaccy://server?url="));
    assert!(!terminal.output.contains("Keeping it running"));
}

#[tokio::test]
async fn an_interactive_run_asks_the_questions_in_order() {
    let sandbox = Sandbox::new("asks");
    let runner = working_runner();
    let environment = sandbox.environment(&runner, Platform::Linux);
    let mut terminal = ScriptedTerminal::interactive(&[sandbox.root.join("music").to_str().unwrap(), "n", "Marcus", "n"]);
    let args = SetupArgs { yes: false, music: None, name: None, port: Some(free_port().await), no_lan: false };
    execute(&environment, &mut terminal, args).await.unwrap();
    let out = &terminal.output;
    assert!(out.contains(&format!("Press Enter for the answer in brackets, or type your own.\nWhere is your music? [{}] ", default_music())), "{out}");
    assert!(out.contains("Also share with devices on this network that don't use Tailscale? [Y/n] "), "{out}");
    assert!(out.contains(&format!("Your name on this server? [{}] ", default_name())), "{out}");
    assert!(!out.contains("This network: "), "{out}");
    assert!(std::fs::read_to_string(&environment.config_path).unwrap().contains("lan = false"));
    assert!(out.contains("Keep it running after you log out? [Y/n] "), "{out}");
    assert!(out.contains("Keeping it running after you log out... skipped."), "{out}");
}

#[test]
fn a_ready_server_says_where_the_music_shows_up_and_each_system_adds_what_it_needs() {
    let sandbox = Sandbox::new("readiness");
    let config = Config {
        music_folder: sandbox.root.join("music"),
        address: "127.0.0.1".to_owned(),
        port: 4545,
        data_dir: Some(sandbox.root.join("data")),
        behind_proxy: false,
        lan: false,
        lan_name: None,
        mode: crate::config::Mode::Easy,
        lastfm: Default::default(),
        hosts: Vec::new(),
        backup_dir: None,
        online_lookups: false,
    };
    let mut mac = ScriptedTerminal::silent();
    report_readiness(&mut mac, &config, Platform::MacOs, true);
    assert!(mac.output.contains("ready.") && mac.output.contains("shows up in Flaccy as it is found"), "{}", mac.output);
    assert!(mac.output.contains("choose Allow") && mac.output.contains("this Mac stays awake"), "{}", mac.output);
    let mut windows = ScriptedTerminal::silent();
    report_readiness(&mut windows, &config, Platform::Windows, true);
    assert!(windows.output.contains("this PC stays awake") && !windows.output.contains("choose Allow"), "{}", windows.output);
    let mut linux = ScriptedTerminal::silent();
    report_readiness(&mut linux, &config, Platform::Linux, true);
    assert!(linux.output.contains("shows up in Flaccy as it is found") && !linux.output.contains("Allow") && !linux.output.contains("awake"), "{}", linux.output);
    let mut waiting = ScriptedTerminal::silent();
    report_readiness(&mut waiting, &config, Platform::MacOs, false);
    assert!(waiting.output.contains("started, but not answering yet.") && !waiting.output.contains("Allow"), "{}", waiting.output);
}
