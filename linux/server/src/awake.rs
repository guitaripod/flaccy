//! Keeping this computer awake while a device plays from it.
//!
//! A computer nobody touches goes to sleep after some minutes, however busy its network is, and the phone that was
//! playing from it falls silent with the next song. Every song sent asks for as long as it plays and a while after it.
//! The screen may still switch off, and a person who puts the computer to sleep still can. On Linux this does nothing:
//! a machine that serves there rarely sleeps by itself, and its desktops can only be asked in a way that also refuses
//! the person who wants it asleep.

use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use flaccy_library::logger;

/// How long the computer stays awake once a song should have ended: for the next one, or for a pause.
const AFTERWARDS: Duration = Duration::from_secs(5 * 60);
/// The longest one song asks for, whatever length its tags claim.
const LONGEST_SONG: Duration = Duration::from_secs(3 * 60 * 60);

/// What stops a system from going to sleep by itself. One thread makes every call.
pub trait Blocker: Send + 'static {
    /// Refuses sleep until [`Blocker::release`]; false when the system would not have it.
    fn hold(&mut self) -> bool;

    /// Lets the system sleep again.
    fn release(&mut self);
}

#[derive(Default)]
struct Wanted {
    until: Option<Instant>,
    is_closed: bool,
}

#[derive(Default)]
struct Shared {
    wanted: Mutex<Wanted>,
    changed: Condvar,
}

impl Shared {
    fn wanted(&self) -> MutexGuard<'_, Wanted> {
        self.wanted.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// Holds the computer awake until the moment last asked for, on a thread that starts with the first song.
pub struct Awake {
    shared: Arc<Shared>,
    blocker: Mutex<Option<Box<dyn Blocker>>>,
    worker: OnceLock<()>,
}

impl Default for Awake {
    fn default() -> Self {
        Self::with(system::blocker())
    }
}

impl Awake {
    /// Stays awake through `blocker`; `None` never asks the system for anything.
    pub fn with(blocker: Option<Box<dyn Blocker>>) -> Self {
        Self { shared: Arc::default(), blocker: Mutex::new(blocker), worker: OnceLock::new() }
    }

    /// Keeps the computer awake while a device plays `seconds` of music, and for a while after.
    pub fn while_playing(&self, seconds: f64) {
        let song = Duration::try_from_secs_f64(seconds).unwrap_or_default().min(LONGEST_SONG);
        self.hold_for(song + AFTERWARDS);
    }

    fn hold_for(&self, time: Duration) {
        self.worker.get_or_init(|| self.start());
        let until = Instant::now() + time;
        let mut wanted = self.shared.wanted();
        if wanted.until.is_none_or(|already| already < until) {
            wanted.until = Some(until);
            self.shared.changed.notify_one();
        }
    }

    fn start(&self) {
        let Some(blocker) = self.blocker.lock().unwrap_or_else(PoisonError::into_inner).take() else {
            return;
        };
        let shared = self.shared.clone();
        let started = std::thread::Builder::new().name("awake".to_owned()).spawn(move || keep_awake(&shared, blocker));
        if let Err(error) = started {
            logger::warn("server", &format!("this computer may go to sleep while a device plays from it: {error}"));
        }
    }
}

impl Drop for Awake {
    fn drop(&mut self) {
        self.shared.wanted().is_closed = true;
        self.shared.changed.notify_one();
    }
}

fn keep_awake(shared: &Shared, mut blocker: Box<dyn Blocker>) {
    let mut is_held = false;
    let mut wanted = shared.wanted();
    while !wanted.is_closed {
        let left = wanted.until.map(|until| until.saturating_duration_since(Instant::now()));
        wanted = match left.filter(|left| !left.is_zero()) {
            Some(left) => {
                is_held = is_held || blocker.hold();
                shared.changed.wait_timeout(wanted, left).unwrap_or_else(PoisonError::into_inner).0
            }
            None => {
                if std::mem::take(&mut is_held) {
                    blocker.release();
                }
                wanted.until = None;
                shared.changed.wait(wanted).unwrap_or_else(PoisonError::into_inner)
            }
        };
    }
    if is_held {
        blocker.release();
    }
}

#[cfg(windows)]
mod system {
    use windows_sys::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};

    use super::Blocker;

    struct ExecutionState;

    impl Blocker for ExecutionState {
        fn hold(&mut self) -> bool {
            unsafe { SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED) != 0 }
        }

        fn release(&mut self) {
            unsafe { SetThreadExecutionState(ES_CONTINUOUS) };
        }
    }

    pub fn blocker() -> Option<Box<dyn Blocker>> {
        Some(Box::new(ExecutionState))
    }
}

#[cfg(target_os = "macos")]
mod system {
    use std::ffi::{c_char, c_void, CStr};

    use super::Blocker;

    type CfString = *const c_void;

    const UTF8: u32 = 0x0800_0100;
    const LEVEL_ON: u32 = 255;
    const KIND: &CStr = c"PreventUserIdleSystemSleep";
    const REASON: &CStr = c"A device is playing music from this Mac with Flaccy";

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        fn CFStringCreateWithCString(allocator: *const c_void, text: *const c_char, encoding: u32) -> CfString;
        fn CFRelease(object: *const c_void);
    }

    #[link(name = "IOKit", kind = "framework")]
    extern "C" {
        fn IOPMAssertionCreateWithName(kind: CfString, level: u32, name: CfString, assertion: *mut u32) -> i32;
        fn IOPMAssertionRelease(assertion: u32) -> i32;
    }

    #[derive(Default)]
    struct PowerAssertion {
        held: Option<u32>,
    }

    impl Blocker for PowerAssertion {
        fn hold(&mut self) -> bool {
            let mut assertion = 0;
            let result = unsafe {
                let kind = CFStringCreateWithCString(std::ptr::null(), KIND.as_ptr(), UTF8);
                let reason = CFStringCreateWithCString(std::ptr::null(), REASON.as_ptr(), UTF8);
                let result = IOPMAssertionCreateWithName(kind, LEVEL_ON, reason, &mut assertion);
                CFRelease(kind);
                CFRelease(reason);
                result
            };
            self.held = (result == 0).then_some(assertion);
            self.held.is_some()
        }

        fn release(&mut self) {
            if let Some(assertion) = self.held.take() {
                unsafe { IOPMAssertionRelease(assertion) };
            }
        }
    }

    pub fn blocker() -> Option<Box<dyn Blocker>> {
        Some(Box::<PowerAssertion>::default())
    }
}

#[cfg(not(any(windows, target_os = "macos")))]
mod system {
    use super::Blocker;

    pub fn blocker() -> Option<Box<dyn Blocker>> {
        None
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc::{channel, Receiver, Sender};

    use super::*;

    const PATIENCE: Duration = Duration::from_secs(5);
    const SHORT: Duration = Duration::from_millis(120);

    struct Recorded(Sender<&'static str>);

    impl Blocker for Recorded {
        fn hold(&mut self) -> bool {
            self.0.send("held").is_ok()
        }

        fn release(&mut self) {
            let _ = self.0.send("released");
        }
    }

    fn recorded() -> (Awake, Receiver<&'static str>) {
        let (sender, calls) = channel();
        (Awake::with(Some(Box::new(Recorded(sender)))), calls)
    }

    #[test]
    fn a_song_holds_the_computer_awake_once_and_lets_go_when_its_time_is_over() {
        let (awake, calls) = recorded();
        let asked = Instant::now();
        awake.hold_for(SHORT);
        awake.hold_for(SHORT * 3);
        awake.hold_for(SHORT);
        assert_eq!(calls.recv_timeout(PATIENCE), Ok("held"));
        assert_eq!(calls.recv_timeout(PATIENCE), Ok("released"));
        assert!(asked.elapsed() >= SHORT * 3, "a shorter song never shortens the wait");
        awake.hold_for(SHORT);
        assert_eq!(calls.recv_timeout(PATIENCE), Ok("held"));
    }

    #[test]
    fn a_server_that_goes_away_lets_the_computer_sleep() {
        let (awake, calls) = recorded();
        awake.while_playing(240.0);
        assert_eq!(calls.recv_timeout(PATIENCE), Ok("held"));
        drop(awake);
        assert_eq!(calls.recv_timeout(PATIENCE), Ok("released"));
    }

    #[test]
    fn a_length_nobody_can_play_still_ends() {
        let (awake, _calls) = recorded();
        awake.while_playing(f64::NAN);
        awake.while_playing(-1.0);
        awake.while_playing(f64::MAX);
        let until = awake.shared.wanted().until.unwrap();
        assert!(until <= Instant::now() + LONGEST_SONG + AFTERWARDS);
    }

    #[test]
    fn a_system_that_needs_no_asking_is_never_asked() {
        let awake = Awake::with(None);
        awake.while_playing(240.0);
        awake.while_playing(240.0);
    }

    #[cfg(any(windows, target_os = "macos"))]
    #[test]
    fn this_system_agrees_to_stay_awake() {
        let mut blocker = system::blocker().unwrap();
        assert!(blocker.hold());
        blocker.release();
    }
}
