//! `flaccy-serverw`: runs the server out of sight on Windows and starts it again when it fails.
//!
//! Windows offers no service a person without administrator rights may install, and a console program among the startup
//! apps opens a window whose close button stops the server. This program has no window, runs `flaccy-server serve`
//! beside itself without one, and waits for it. Ending it ends the server.

use std::time::Duration;

use crate::command::EXIT_NO_CONFIG;

const FIRST_WAIT: Duration = Duration::from_secs(5);
const LONGEST_WAIT: Duration = Duration::from_secs(60);
const SETTLED: Duration = Duration::from_secs(60);

/// How long to wait before the server is started again: five seconds, twice as long after each start that fails within a
/// minute, and a minute at most.
pub struct Restarts {
    next: Duration,
}

impl Default for Restarts {
    fn default() -> Self {
        Self { next: FIRST_WAIT }
    }
}

impl Restarts {
    /// The wait after a run that lasted `ran`.
    pub fn after(&mut self, ran: Duration) -> Duration {
        if ran >= SETTLED {
            self.next = FIRST_WAIT;
        }
        let wait = self.next;
        self.next = (wait * 2).min(LONGEST_WAIT);
        wait
    }
}

/// Whether a server that ended with `code` is left alone: it was asked to stop, or there is no configuration to run.
pub fn is_final(code: Option<i32>) -> bool {
    matches!(code, Some(0 | EXIT_NO_CONFIG))
}

#[cfg(windows)]
pub use windows::keep_running;

#[cfg(windows)]
mod windows {
    use std::os::windows::io::AsRawHandle;
    use std::process::{Child, Stdio};
    use std::time::{Duration, Instant};

    use flaccy_library::os;
    use windows_sys::Win32::Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, HANDLE};
    use windows_sys::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation, SetInformationJobObject,
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    };
    use windows_sys::Win32::System::Threading::CreateMutexW;

    use super::{is_final, Restarts};
    use crate::service::SERVER_PROGRAM;

    const ONE_AT_A_TIME: &str = "Local\\FlaccyServerKeeper";
    const TURN_WAIT: Duration = Duration::from_secs(10);
    const TURN_POLL: Duration = Duration::from_millis(100);

    /// Runs the server beside this program with the arguments this program got, until it is asked to stop.
    /// Answers the exit code.
    pub fn keep_running() -> i32 {
        if !take_turn() {
            return 0;
        }
        let Ok(server) = std::env::current_exe().map(|path| path.with_file_name(SERVER_PROGRAM)) else {
            return 1;
        };
        let tree = ProcessTree::new();
        let mut restarts = Restarts::default();
        loop {
            let started = Instant::now();
            let child = os::background_command(&server)
                .args(std::env::args_os().skip(1))
                .arg("serve")
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn();
            let Ok(mut child) = child else {
                return 1;
            };
            tree.adopt(&child);
            if is_final(child.wait().ok().and_then(|status| status.code())) {
                return 0;
            }
            std::thread::sleep(restarts.after(started.elapsed()));
        }
    }

    /// Waits for the program this one replaces to be gone; false when another keeps running, which then keeps the server.
    fn take_turn() -> bool {
        let deadline = Instant::now() + TURN_WAIT;
        while !claim() {
            if Instant::now() >= deadline {
                return false;
            }
            std::thread::sleep(TURN_POLL);
        }
        true
    }

    fn claim() -> bool {
        unsafe {
            let mutex = CreateMutexW(std::ptr::null(), 0, os::wide(ONE_AT_A_TIME).as_ptr());
            if !mutex.is_null() && GetLastError() == ERROR_ALREADY_EXISTS {
                CloseHandle(mutex);
                return false;
            }
        }
        true
    }

    /// The server and the programs it starts, which Windows ends when this program does.
    struct ProcessTree(HANDLE);

    impl ProcessTree {
        fn new() -> Self {
            unsafe {
                let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
                let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
                limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
                SetInformationJobObject(
                    job,
                    JobObjectExtendedLimitInformation,
                    std::ptr::from_ref(&limits).cast(),
                    std::mem::size_of_val(&limits) as u32,
                );
                Self(job)
            }
        }

        fn adopt(&self, child: &Child) {
            unsafe { AssignProcessToJobObject(self.0, child.as_raw_handle()) };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_server_that_keeps_failing_is_started_less_and_less_often() {
        let mut restarts = Restarts::default();
        let failed_at_once = Duration::from_millis(300);
        let waits: Vec<u64> = (0..6).map(|_| restarts.after(failed_at_once).as_secs()).collect();
        assert_eq!(waits, [5, 10, 20, 40, 60, 60]);
        assert_eq!(restarts.after(Duration::from_secs(3600)).as_secs(), 5, "a server that ran for an hour starts over");
        assert_eq!(restarts.after(failed_at_once).as_secs(), 10);
    }

    #[test]
    fn a_stop_and_a_missing_configuration_are_final() {
        assert!(is_final(Some(0)));
        assert!(is_final(Some(EXIT_NO_CONFIG)));
        assert!(!is_final(Some(1)));
        assert!(!is_final(None));
    }
}
