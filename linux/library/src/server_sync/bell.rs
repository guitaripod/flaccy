//! What wakes the live channel's thread when a frame is queued for it: on Linux and macOS a pair of sockets the thread
//! waits on together with the server's, on Windows, where the two cannot be waited on together, a look every few
//! hundredths of a second.

use std::net::TcpStream;
use std::time::Duration;

const LOOK_EVERY_MS: i32 = 40;

/// The bell of one outbox.
#[cfg(unix)]
pub(super) struct Bell {
    ends: Option<(std::os::unix::net::UnixStream, std::os::unix::net::UnixStream)>,
}

#[cfg(unix)]
impl Bell {
    pub(super) fn new() -> Self {
        let ends = std::os::unix::net::UnixStream::pair()
            .ok()
            .filter(|(ring, hear)| ring.set_nonblocking(true).is_ok() && hear.set_nonblocking(true).is_ok());
        Self { ends }
    }

    /// Wakes the thread in [`wait`](Self::wait).
    pub(super) fn ring(&self) {
        if let Some((ring, _)) = &self.ends {
            let mut ring = ring;
            let _ = std::io::Write::write(&mut ring, &[1]);
        }
    }

    /// Sleeps until the socket has something to read, the bell rings, or `timeout` passes.
    pub(super) fn wait(&self, socket: &TcpStream, timeout: Duration) {
        use std::os::fd::AsRawFd;
        let hear = self.ends.as_ref().map(|(_, hear)| hear);
        let mut watched = [
            libc::pollfd { fd: socket.as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: hear.map_or(-1, AsRawFd::as_raw_fd), events: libc::POLLIN, revents: 0 },
        ];
        let millis = if hear.is_some() { timeout.as_millis().min(i32::MAX as u128) as i32 } else { LOOK_EVERY_MS };
        poll(&mut watched, millis);
        if let Some(mut hear) = hear {
            let mut rung = [0u8; 64];
            while matches!(std::io::Read::read(&mut hear, &mut rung), Ok(count) if count > 0) {}
        }
    }
}

/// Waits for either descriptor to be readable. Sound for any input: the array outlives the call, its length is what is passed,
/// and `poll` skips a negative descriptor.
#[cfg(unix)]
fn poll(watched: &mut [libc::pollfd; 2], millis: i32) {
    unsafe { libc::poll(watched.as_mut_ptr(), watched.len() as libc::nfds_t, millis) };
}

/// The bell of one outbox.
#[cfg(windows)]
pub(super) struct Bell;

#[cfg(windows)]
impl Bell {
    pub(super) fn new() -> Self {
        Self
    }

    /// Nothing to do: [`wait`](Self::wait) never sleeps long.
    pub(super) fn ring(&self) {}

    /// Sleeps until the socket has something to read or it is time to look at the queue again.
    pub(super) fn wait(&self, socket: &TcpStream, timeout: Duration) {
        use std::os::windows::io::AsRawSocket;
        use windows_sys::Win32::Networking::WinSock::{WSAPoll, POLLRDNORM, WSAPOLLFD};
        let mut watched = WSAPOLLFD { fd: socket.as_raw_socket() as usize, events: POLLRDNORM, revents: 0 };
        let millis = LOOK_EVERY_MS.min(timeout.as_millis().min(i32::MAX as u128) as i32);
        unsafe { WSAPoll(&mut watched, 1, millis) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::net::TcpListener;
    use std::time::Instant;

    fn connected() -> (TcpStream, TcpStream) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let near = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
        (near, listener.accept().unwrap().0)
    }

    #[test]
    fn a_ring_or_a_byte_ends_the_wait_long_before_its_time() {
        let bell = Bell::new();
        let (near, mut far) = connected();
        let started = Instant::now();
        bell.ring();
        bell.wait(&near, Duration::from_secs(20));
        far.write_all(&[7]).unwrap();
        bell.wait(&near, Duration::from_secs(20));
        assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    }

    #[cfg(unix)]
    #[test]
    fn a_ring_heard_once_does_not_end_the_next_wait() {
        let bell = Bell::new();
        let (near, _far) = connected();
        for _ in 0..200 {
            bell.ring();
        }
        bell.wait(&near, Duration::from_secs(20));
        let started = Instant::now();
        bell.wait(&near, Duration::from_millis(80));
        assert!(started.elapsed() >= Duration::from_millis(60), "{:?}", started.elapsed());
    }
}
