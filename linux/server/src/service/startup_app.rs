//! The startup app on Windows: `flaccy-serverw`, which runs the server out of sight (see [`crate::keeper`]), listed for
//! the person's own account so that nobody has to be an administrator.

use std::path::{Path, PathBuf};

use super::{step, Installed, ServiceAction, ServiceError, ServiceSpec};
use crate::firewall;
use crate::runner::{RunError, Runner};

/// The server's own program on Windows.
pub const SERVER_PROGRAM: &str = "flaccy-server.exe";
const KEEPER_PROGRAM: &str = "flaccy-serverw.exe";
const STARTUP_APPS: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
const NAME: &str = "Flaccy Server";

/// Lists the server among the apps that start when the person signs in, and starts it.
pub fn install(runner: &dyn Runner, spec: &ServiceSpec) -> Result<Installed, ServiceError> {
    let keeper = keeper(spec)?;
    let command = command_line(&keeper, &arguments(spec));
    step(runner, "reg", &["add", STARTUP_APPS, "/v", NAME, "/t", "REG_SZ", "/d", &command, "/f"])?;
    stop(runner);
    start(runner, &command, spec)?;
    Ok(Installed { name: NAME.to_owned(), file: keeper })
}

/// The command Windows runs for the server when the person signs in, or `None` when it is not among the startup apps.
/// Asking `reg` instead would lose every letter outside the old code page of this computer.
#[cfg(windows)]
pub fn listed() -> Option<String> {
    use flaccy_library::os;
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_SZ};
    let (_, key) = STARTUP_APPS.split_once('\\')?;
    let mut value = [0u16; 4096];
    let mut bytes = std::mem::size_of_val(&value) as u32;
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            os::wide(key).as_ptr(),
            os::wide(NAME).as_ptr(),
            RRF_RT_REG_SZ,
            std::ptr::null_mut(),
            value.as_mut_ptr().cast(),
            &mut bytes,
        )
    };
    (result == ERROR_SUCCESS).then(|| String::from_utf16_lossy(&value[..bytes as usize / 2]).trim_end_matches('\0').to_owned())
}

/// Nothing starts this way on another system.
#[cfg(not(windows))]
pub fn listed() -> Option<String> {
    None
}

/// Starts, stops, restarts or removes it. `listed` is the command Windows runs for it.
pub fn control(runner: &dyn Runner, listed: Option<String>, spec: &ServiceSpec, action: ServiceAction) -> Result<(), ServiceError> {
    if action == ServiceAction::Stop {
        stop(runner);
        return Ok(());
    }
    if action == ServiceAction::Remove {
        stop(runner);
        return remove(runner, listed.is_some(), spec);
    }
    let command = listed.ok_or_else(|| {
        ServiceError::Manager("The server is not installed to run by itself on this PC; `flaccy-server setup` does that.".to_owned())
    })?;
    if action == ServiceAction::Restart {
        stop(runner);
    }
    start(runner, &command, spec)
}

fn keeper(spec: &ServiceSpec) -> Result<PathBuf, ServiceError> {
    let keeper = spec.executable.with_file_name(KEEPER_PROGRAM);
    if keeper.is_file() {
        return Ok(keeper);
    }
    Err(ServiceError::Unsupported(format!(
        "{} is missing, so the server cannot be kept running for you; unpack it from the same download as {SERVER_PROGRAM}, or run `flaccy-server serve`",
        keeper.display()
    )))
}

fn arguments(spec: &ServiceSpec) -> Vec<String> {
    spec.config.as_ref().map(|config| vec!["--config".to_owned(), config.display().to_string()]).unwrap_or_default()
}

/// The command as Windows splits it: a word with a space in it goes in quotes, which no path can hold.
fn command_line(keeper: &Path, arguments: &[String]) -> String {
    std::iter::once(keeper.display().to_string())
        .chain(arguments.iter().cloned())
        .map(|word| if word.contains(' ') { format!("\"{word}\"") } else { word })
        .collect::<Vec<_>>()
        .join(" ")
}

/// Starts it in the folder of the programs, which their running locks anyway, and not in the one the person happens to be
/// in, which Windows would then not let them delete.
fn start(runner: &dyn Runner, command: &str, spec: &ServiceSpec) -> Result<(), ServiceError> {
    let folder = spec.executable.parent().unwrap_or(Path::new("."));
    runner.start(command, folder).map_err(|error| {
        let reason = match error {
            RunError::NotFound => format!("{command} is not there"),
            RunError::Failed(reason) => reason,
        };
        ServiceError::Manager(format!(
            "The server did not start: {reason}. Run `flaccy-server setup` again, or `flaccy-server serve` to run it yourself."
        ))
    })
}

/// Ends the server together with what keeps it running; there may be none.
fn stop(runner: &dyn Runner) {
    let arguments = stop_arguments(std::env::var("USERDOMAIN").ok(), std::env::var("USERNAME").ok());
    let _ = runner.run("taskkill", &arguments.iter().map(String::as_str).collect::<Vec<_>>());
}

/// Names the account, since an administrator would otherwise end the servers of everybody signed in to this PC.
fn stop_arguments(domain: Option<String>, user: Option<String>) -> Vec<String> {
    let mut arguments = ["/f", "/t", "/im", KEEPER_PROGRAM].map(str::to_owned).to_vec();
    if let (Some(domain), Some(user)) = (domain, user) {
        arguments.extend(["/fi".to_owned(), format!("USERNAME eq {domain}\\{user}")]);
    }
    arguments
}

/// Takes it off the startup apps and its rule out of the firewall, which only an administrator may do: without a rule
/// nobody is asked.
fn remove(runner: &dyn Runner, is_listed: bool, spec: &ServiceSpec) -> Result<(), ServiceError> {
    if is_listed {
        step(runner, "reg", &["delete", STARTUP_APPS, "/v", NAME, "/f"])?;
    }
    if firewall::has_rule(runner, &spec.executable) {
        let _ = firewall::close(runner, &spec.executable);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runner::fake::FakeRunner;

    struct Folder(PathBuf);

    impl Folder {
        fn new(label: &str) -> Self {
            let path = std::env::temp_dir().join(format!("flaccy startup-{label}-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&path);
            std::fs::create_dir_all(&path).unwrap();
            Self(path)
        }

        fn spec(&self, config: Option<&str>) -> ServiceSpec {
            std::fs::write(self.0.join(KEEPER_PROGRAM), b"").unwrap();
            ServiceSpec { executable: self.0.join(SERVER_PROGRAM), config: config.map(PathBuf::from), log: PathBuf::new() }
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn windows() -> FakeRunner {
        FakeRunner::default().on("reg", FakeRunner::ok("")).on("taskkill", FakeRunner::fails("not found")).on("start", FakeRunner::ok(""))
    }

    /// The call that ends the server of whoever runs the tests.
    fn stopping() -> String {
        format!("taskkill {}", stop_arguments(std::env::var("USERDOMAIN").ok(), std::env::var("USERNAME").ok()).join(" "))
    }

    #[test]
    fn only_the_server_of_this_account_is_ended() {
        let ada = stop_arguments(Some("DEN".to_owned()), Some("Ada Åberg".to_owned()));
        assert_eq!(ada, ["/f", "/t", "/im", "flaccy-serverw.exe", "/fi", "USERNAME eq DEN\\Ada Åberg"]);
        assert_eq!(stop_arguments(None, Some("Ada".to_owned())), ["/f", "/t", "/im", "flaccy-serverw.exe"]);
    }

    #[test]
    fn the_server_is_listed_replaces_a_running_one_and_starts() {
        let folder = Folder::new("install");
        let runner = windows();
        let installed = install(&runner, &folder.spec(Some("D:\\my music\\config.toml"))).unwrap();
        assert_eq!(installed.name, "Flaccy Server");
        let keeper = folder.0.join(KEEPER_PROGRAM).display().to_string();
        let calls = runner.calls.borrow();
        assert_eq!(
            calls[0],
            format!("reg add {STARTUP_APPS} /v Flaccy Server /t REG_SZ /d \"{keeper}\" --config \"D:\\my music\\config.toml\" /f")
        );
        assert_eq!(calls[1], stopping());
        assert_eq!(calls[2], format!("start \"{keeper}\" --config \"D:\\my music\\config.toml\" in {}", folder.0.display()));
    }

    #[test]
    fn a_missing_keeper_is_named_with_the_way_out() {
        let folder = Folder::new("missing");
        let spec = ServiceSpec { executable: folder.0.join(SERVER_PROGRAM), config: None, log: PathBuf::new() };
        let error = install(&windows(), &spec).unwrap_err();
        assert!(matches!(&error, ServiceError::Unsupported(text) if text.contains("flaccy-serverw.exe is missing") && text.contains("flaccy-server serve")));
    }

    #[test]
    fn removing_ends_it_unlists_it_and_asks_an_administrator_only_about_a_rule() {
        let folder = Folder::new("remove");
        let spec = folder.spec(None);
        for without_a_rule in ["profiles 2\nguarded 2\n", "profiles 2\n"] {
            let runner = windows().on("powershell", FakeRunner::ok(without_a_rule));
            control(&runner, Some("flaccy-serverw.exe".to_owned()), &spec, ServiceAction::Remove).unwrap();
            assert!(runner.calls.borrow().iter().any(|call| call.starts_with("reg delete ")));
            assert!(!runner.calls.borrow().iter().any(|call| call.starts_with("administrator")));
        }
        let open = windows().on("powershell", FakeRunner::ok("profiles 2\nguarded 2\nrule 1 2\n"));
        control(&open, None, &spec, ServiceAction::Remove).unwrap();
        assert!(!open.calls.borrow().iter().any(|call| call.starts_with("reg delete ")), "it was never listed");
        assert!(open.calls.borrow().iter().any(|call| call.starts_with("administrator cmd.exe /c netsh advfirewall firewall delete rule")));
    }

    #[test]
    fn a_stop_ends_the_keeper_and_a_restart_starts_it_again() {
        let folder = Folder::new("restart");
        let spec = folder.spec(None);
        let runner = windows();
        control(&runner, None, &spec, ServiceAction::Stop).unwrap();
        assert_eq!(runner.calls.borrow().as_slice(), [stopping()]);
        let listed = r#""C:\Program Files\Flaccy Server\flaccy-serverw.exe" --config D:\Käyttäjä\config.toml"#;
        control(&runner, Some(listed.to_owned()), &spec, ServiceAction::Restart).unwrap();
        assert_eq!(
            runner.calls.borrow()[1..],
            [stopping(), format!("start {listed} in {}", folder.0.display())]
        );
        let error = control(&runner, None, &spec, ServiceAction::Start).unwrap_err();
        assert!(error.to_string().contains("flaccy-server setup"), "{error}");
    }

    #[test]
    fn a_start_windows_refuses_names_the_program_and_the_way_out() {
        let folder = Folder::new("refused");
        let spec = folder.spec(None);
        let start = |answer| {
            let runner = FakeRunner::default().on("start", answer);
            control(&runner, Some("D:\\old\\flaccy-serverw.exe".to_owned()), &spec, ServiceAction::Start).unwrap_err().to_string()
        };
        assert!(start(Err(RunError::NotFound)).starts_with(r"The server did not start: D:\old\flaccy-serverw.exe is not there. Run `flaccy-server setup`"));
        assert!(start(Err(RunError::Failed("could not start it: Access is denied. (os error 5)".to_owned()))).contains("Access is denied"));
    }
}
