//! Asking for this computer's `.local` name the way a phone on the same network does.
//!
//! Bonjour on a Mac and avahi on Linux can be asked what they publish. Windows answers for its own name by itself and
//! has nobody to ask, so the question goes out on the network and only a reply from this very computer counts.

use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::time::{Duration, Instant};

const GROUP: (Ipv4Addr, u16) = (Ipv4Addr::new(224, 0, 0, 251), 5353);
const PATIENCE: Duration = Duration::from_millis(400);
const ATTEMPTS: usize = 2;
const LONGEST_LABEL: usize = 63;
const HEADER_BYTES: usize = 12;
const ADDRESS_RECORD: [u8; 2] = [0, 1];
const INTERNET: [u8; 2] = [0, 1];

/// Whether this computer answers for `name.local` on the network `address` is on.
pub fn answers(name: &str, address: Ipv4Addr) -> bool {
    let id: [u8; 2] = rand::random();
    question(name, id).is_some_and(|packet| (0..ATTEMPTS).any(|_| asks_and_hears(&packet, id, address).unwrap_or(false)))
}

fn asks_and_hears(packet: &[u8], id: [u8; 2], address: Ipv4Addr) -> std::io::Result<bool> {
    let socket = UdpSocket::bind((address, 0))?;
    socket.send_to(packet, GROUP)?;
    let deadline = Instant::now() + PATIENCE;
    let mut reply = [0u8; 1500];
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Ok(false);
        }
        socket.set_read_timeout(Some(left))?;
        let (length, sender) = socket.recv_from(&mut reply)?;
        if sender.ip() == IpAddr::V4(address) && is_answer(&reply[..length], id) {
            return Ok(true);
        }
    }
}

/// One question for the IPv4 address of `name.local`; `None` when the name cannot be one label.
fn question(name: &str, id: [u8; 2]) -> Option<Vec<u8>> {
    if name.is_empty() || name.len() > LONGEST_LABEL || name.contains('.') {
        return None;
    }
    let mut packet = Vec::with_capacity(HEADER_BYTES + name.len() + 12);
    packet.extend(id);
    packet.extend([0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    for label in [name, "local"] {
        packet.push(label.len() as u8);
        packet.extend(label.as_bytes());
    }
    packet.push(0);
    packet.extend(ADDRESS_RECORD);
    packet.extend(INTERNET);
    Some(packet)
}

/// Whether `reply` answers the question sent under `id` with at least one record and no error.
fn is_answer(reply: &[u8], id: [u8; 2]) -> bool {
    reply.len() > HEADER_BYTES && reply[..2] == id && reply[2] & 0x80 != 0 && reply[3] & 0x0F == 0 && (reply[6], reply[7]) != (0, 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: [u8; 2] = [0x46, 0x4C];

    #[test]
    fn the_question_names_one_label_under_local() {
        let packet = question("DESKTOP-4F", ID).unwrap();
        assert_eq!(packet[..12], [0x46, 0x4C, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
        assert_eq!(packet[12..], *b"\x0ADESKTOP-4F\x05local\x00\x00\x01\x00\x01");
        assert_eq!(question("my.box", ID), None);
        assert_eq!(question("", ID), None);
        assert_eq!(question(&"x".repeat(64), ID), None);
    }

    #[test]
    fn only_a_reply_to_this_question_with_a_record_counts() {
        let reply = |id: [u8; 2], flags: [u8; 2], records: u8| {
            let mut packet = vec![id[0], id[1], flags[0], flags[1], 0, 1, 0, records, 0, 0, 0, 0];
            packet.extend(b"\x04arch\x05local\x00\x00\x01\x00\x01");
            packet
        };
        assert!(is_answer(&reply(ID, [0x84, 0], 1), ID));
        assert!(!is_answer(&reply([0, 0], [0x84, 0], 1), ID), "another question");
        assert!(!is_answer(&reply(ID, [0, 0], 1), ID), "a question of somebody else");
        assert!(!is_answer(&reply(ID, [0x84, 3], 0), ID), "no such name");
        assert!(!is_answer(&reply(ID, [0x84, 0], 0), ID), "no record");
        assert!(!is_answer(&[0x46, 0x4C, 0x84], ID));
    }
}
