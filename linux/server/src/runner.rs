//! Running other programs: `tailscale`, `systemctl`, `launchctl`, `reg`, `ffmpeg`, `df`. A test supplies its own [`Runner`].

use std::io::Read;
use std::path::Path;
use std::process::Stdio;
use std::time::{Duration, Instant};

use flaccy_library::os;

const DEADLINE: Duration = Duration::from_secs(20);
const POLL: Duration = Duration::from_millis(20);

/// What a finished program left behind.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Output {
    /// Whether it exited with status 0.
    pub success: bool,
    /// Standard output as text.
    pub stdout: String,
    /// Standard error as text.
    pub stderr: String,
}

/// Why a program did not run to the end.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RunError {
    /// No such program on the `PATH`.
    NotFound,
    /// It could not be started, or it ran past the deadline.
    Failed(String),
}

/// Runs a program with arguments and collects its output.
pub trait Runner {
    /// Runs `program` and waits for it.
    fn run(&self, program: &str, args: &[&str]) -> Result<Output, RunError>;

    /// Starts the program that `command`, a whole line as Windows splits it, names, in `folder`, and leaves it running when
    /// this one ends. Only Windows has the server run this way.
    fn start(&self, command: &str, folder: &Path) -> Result<(), RunError>;

    /// Runs `program`, one that comes with Windows, with an administrator's rights once the person has allowed it, and
    /// waits for it. Only Windows asks this way, and it takes the arguments as one line.
    fn run_as_administrator(&self, program: &str, arguments: &str) -> Result<(), RunError>;
}

/// Runs real programs, killing one that takes longer than twenty seconds.
pub struct SystemRunner;

fn drain(mut pipe: impl Read + Send + 'static) -> std::thread::JoinHandle<String> {
    std::thread::spawn(move || {
        let mut bytes = Vec::new();
        let _ = pipe.read_to_end(&mut bytes);
        String::from_utf8_lossy(&bytes).into_owned()
    })
}

impl Runner for SystemRunner {
    fn run(&self, program: &str, args: &[&str]) -> Result<Output, RunError> {
        let mut child = os::background_command(program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|error| refused(program, &error))?;
        let stdout = child.stdout.take().map(drain);
        let stderr = child.stderr.take().map(drain);
        let started = Instant::now();
        let status = loop {
            match child.try_wait() {
                Ok(Some(status)) => break status,
                Ok(None) if started.elapsed() < DEADLINE => std::thread::sleep(POLL),
                Ok(None) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(RunError::Failed(format!("{program} did not finish within {} seconds", DEADLINE.as_secs())));
                }
                Err(error) => return Err(RunError::Failed(format!("could not wait for {program}: {error}"))),
            }
        };
        let collect = |handle: Option<std::thread::JoinHandle<String>>| handle.and_then(|handle| handle.join().ok()).unwrap_or_default();
        Ok(Output { success: status.success(), stdout: collect(stdout), stderr: collect(stderr) })
    }

    #[cfg(windows)]
    fn start(&self, command: &str, folder: &Path) -> Result<(), RunError> {
        windows::start(command, folder).map_err(|error| refused(command, &error))
    }

    #[cfg(not(windows))]
    fn start(&self, command: &str, _folder: &Path) -> Result<(), RunError> {
        Err(RunError::Failed(format!("this system does not start {command} this way")))
    }

    #[cfg(windows)]
    fn run_as_administrator(&self, program: &str, arguments: &str) -> Result<(), RunError> {
        windows::run_as_administrator(program, arguments)
    }

    #[cfg(not(windows))]
    fn run_as_administrator(&self, program: &str, _arguments: &str) -> Result<(), RunError> {
        Err(RunError::Failed(format!("this system does not ask before it runs {program} as an administrator")))
    }
}

fn refused(program: &str, error: &std::io::Error) -> RunError {
    match error.kind() {
        std::io::ErrorKind::NotFound => RunError::NotFound,
        _ => RunError::Failed(format!("could not start {program}: {error}")),
    }
}

#[cfg(windows)]
mod windows {
    use std::io;
    use std::path::{Path, PathBuf};
    use std::ptr;

    use flaccy_library::os;
    use windows_sys::Win32::Foundation::{CloseHandle, ERROR_CANCELLED};
    use windows_sys::Win32::System::SystemInformation::GetSystemDirectoryW;
    use windows_sys::Win32::System::Threading::{
        CreateProcessW, GetExitCodeProcess, WaitForSingleObject, INFINITE, PROCESS_INFORMATION, STARTUPINFOW,
    };
    use windows_sys::Win32::UI::Shell::{ShellExecuteExW, SEE_MASK_NOASYNC, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW};
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

    use super::RunError;

    /// Starts a program that gets nothing this one has open. The standard library hands on every handle that allows it,
    /// also one this program was itself handed unasked, such as the output of the script around the script that ran it:
    /// whoever reads that would then wait for as long as the server runs.
    pub fn start(command: &str, folder: &Path) -> io::Result<()> {
        let (mut command, folder) = (os::wide(command), os::wide(folder));
        let startup = STARTUPINFOW { cb: std::mem::size_of::<STARTUPINFOW>() as u32, ..Default::default() };
        let mut started = PROCESS_INFORMATION::default();
        let is_started = unsafe {
            CreateProcessW(
                ptr::null(),
                command.as_mut_ptr(),
                ptr::null(),
                ptr::null(),
                0,
                os::NO_WINDOW,
                ptr::null(),
                folder.as_ptr(),
                &startup,
                &mut started,
            )
        };
        if is_started == 0 {
            return Err(io::Error::last_os_error());
        }
        unsafe {
            CloseHandle(started.hThread);
            CloseHandle(started.hProcess);
        }
        Ok(())
    }

    /// Runs a program of Windows itself, in its own folder, so that nothing of the same name elsewhere gets the rights.
    pub fn run_as_administrator(program: &str, arguments: &str) -> Result<(), RunError> {
        let folder = system_folder().ok_or_else(|| RunError::Failed("Windows did not say where its programs are".to_owned()))?;
        let (verb, file, parameters) = (os::wide("runas"), os::wide(folder.join(program)), os::wide(arguments));
        let folder = os::wide(&folder);
        let mut request = SHELLEXECUTEINFOW {
            cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
            fMask: SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC,
            lpVerb: verb.as_ptr(),
            lpFile: file.as_ptr(),
            lpParameters: parameters.as_ptr(),
            lpDirectory: folder.as_ptr(),
            nShow: SW_HIDE,
            ..Default::default()
        };
        if unsafe { ShellExecuteExW(&mut request) } == 0 {
            let error = io::Error::last_os_error();
            let was_declined = error.raw_os_error() == Some(ERROR_CANCELLED as i32);
            return Err(RunError::Failed(if was_declined { "it was not allowed".to_owned() } else { format!("could not start {program}: {error}") }));
        }
        let mut code = 0;
        unsafe {
            WaitForSingleObject(request.hProcess, INFINITE);
            GetExitCodeProcess(request.hProcess, &mut code);
            CloseHandle(request.hProcess);
        }
        if code == 0 {
            Ok(())
        } else {
            Err(RunError::Failed(format!("{program} ended with code {code}")))
        }
    }

    fn system_folder() -> Option<PathBuf> {
        let mut path = [0u16; 512];
        let length = unsafe { GetSystemDirectoryW(path.as_mut_ptr(), path.len() as u32) } as usize;
        (1..path.len()).contains(&length).then(|| PathBuf::from(String::from_utf16_lossy(&path[..length])))
    }
}

#[cfg(test)]
pub mod fake {
    use std::cell::RefCell;
    use std::collections::HashMap;

    use super::*;

    /// A runner that answers from a table and remembers every call.
    #[derive(Default)]
    pub struct FakeRunner {
        answers: HashMap<String, Result<Output, RunError>>,
        pub calls: RefCell<Vec<String>>,
    }

    impl FakeRunner {
        /// Answers a call whose `program args...` line starts with `prefix`.
        pub fn on(mut self, prefix: &str, answer: Result<Output, RunError>) -> Self {
            self.answers.insert(prefix.to_owned(), answer);
            self
        }

        pub fn ok(stdout: &str) -> Result<Output, RunError> {
            Ok(Output { success: true, stdout: stdout.to_owned(), stderr: String::new() })
        }

        pub fn fails(stderr: &str) -> Result<Output, RunError> {
            Ok(Output { success: false, stdout: String::new(), stderr: stderr.to_owned() })
        }
    }

    impl Runner for FakeRunner {
        fn run(&self, program: &str, args: &[&str]) -> Result<Output, RunError> {
            self.answer(std::iter::once(program).chain(args.iter().copied()).collect::<Vec<_>>().join(" "))
        }

        fn start(&self, command: &str, folder: &Path) -> Result<(), RunError> {
            self.answer(format!("start {command} in {}", folder.display())).map(|_| ())
        }

        fn run_as_administrator(&self, program: &str, arguments: &str) -> Result<(), RunError> {
            self.answer(format!("administrator {program} {arguments}")).map(|_| ())
        }
    }

    impl FakeRunner {
        fn answer(&self, line: String) -> Result<Output, RunError> {
            self.calls.borrow_mut().push(line.clone());
            self.answers
                .iter()
                .filter(|(prefix, _)| line.starts_with(prefix.as_str()))
                .max_by_key(|(prefix, _)| prefix.len())
                .map(|(_, answer)| answer.clone())
                .unwrap_or(Err(RunError::NotFound))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_missing_program_is_not_found_and_a_real_one_is_collected() {
        assert_eq!(SystemRunner.run("flaccy-no-such-program", &[]), Err(RunError::NotFound));
        let (program, arguments): (&str, &[&str]) =
            if cfg!(windows) { ("cmd", &["/c", "echo out& echo err>&2& exit 3"]) } else { ("sh", &["-c", "echo out; echo err >&2; exit 3"]) };
        let output = SystemRunner.run(program, arguments).unwrap();
        assert_eq!((output.success, output.stdout.trim(), output.stderr.trim()), (false, "out", "err"));
    }

    #[cfg(windows)]
    #[test]
    fn a_started_program_is_left_running_and_holds_nothing_of_this_one() {
        use std::os::windows::io::AsRawHandle;
        use windows_sys::Win32::Foundation::{SetHandleInformation, HANDLE_FLAG_INHERIT};
        let folder = std::env::temp_dir();
        assert_eq!(SystemRunner.start("flaccy-no-such-program", &folder), Err(RunError::NotFound));
        let (mut reader, writer) = std::io::pipe().unwrap();
        unsafe { SetHandleInformation(writer.as_raw_handle(), HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) };
        let asked = Instant::now();
        SystemRunner.start("ping -n 6 127.0.0.1", &folder).unwrap();
        drop(writer);
        assert_eq!(reader.read_to_end(&mut Vec::new()).unwrap(), 0);
        assert!(asked.elapsed() < Duration::from_secs(4), "nobody waits for it, and nobody who reads what this program was handed does");
    }
}
