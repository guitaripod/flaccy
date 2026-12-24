//! The offer to take over music another device plays, which every client shows while it is quiet itself.

use std::collections::BTreeSet;

use super::presence::State;
use super::roster::Device;

/// Which device's music this one offers to take over, and the offers the person put away. Mirrors FlaccyCore `PlayOn.Offer`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Offer {
    declined: BTreeSet<String>,
}

impl Offer {
    /// The person put the offer of `device` away; it stays away until that device stops playing.
    pub fn decline(&mut self, device: &str) {
        self.declined.insert(device.to_owned());
    }

    /// Forgets the offers put away for devices that have stopped playing since. A device missing from `devices` keeps its
    /// place, so a connection that drops and comes back does not bring an offer back with it.
    pub fn settle(&mut self, devices: &[&Device]) {
        self.declined
            .retain(|declined| !devices.iter().any(|device| &device.id == declined && device.state != State::Playing));
    }

    /// The device to offer: the first that plays and was not put away, while this device plays nothing itself and controls no
    /// other. `devices` come in the order a list shows them.
    pub fn device<'a>(&self, devices: &[&'a Device], own: State, controls: bool) -> Option<&'a str> {
        if own == State::Playing || controls {
            return None;
        }
        devices
            .iter()
            .find(|device| device.state == State::Playing && !self.declined.contains(&device.id))
            .map(|device| device.id.as_str())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn device(id: &str, state: State) -> Device {
        Device { id: id.to_owned(), state, song: None, position_ms: 0, at: 0, now: None }
    }

    #[test]
    fn a_quiet_device_offers_the_music_that_plays_elsewhere() {
        let (mac, pad) = (device("mac", State::Playing), device("pad", State::Paused));
        let offer = Offer::default();
        assert_eq!(offer.device(&[&mac, &pad], State::Idle, false), Some("mac"));
        assert_eq!(offer.device(&[&mac, &pad], State::Paused, false), Some("mac"));
        assert_eq!(offer.device(&[&pad], State::Idle, false), None);
    }

    #[test]
    fn a_device_that_plays_or_controls_another_offers_nothing() {
        let mac = device("mac", State::Playing);
        let offer = Offer::default();
        assert_eq!(offer.device(&[&mac], State::Playing, false), None);
        assert_eq!(offer.device(&[&mac], State::Idle, true), None);
    }

    #[test]
    fn an_offer_put_away_comes_back_only_after_the_music_stopped() {
        let mut offer = Offer::default();
        let (mac, linux) = (device("mac", State::Playing), device("linux", State::Playing));
        offer.decline("mac");
        assert_eq!(offer.device(&[&mac, &linux], State::Idle, false), Some("linux"));
        offer.settle(&[]);
        offer.settle(&[&mac]);
        assert_eq!(offer.device(&[&mac], State::Idle, false), None);
        offer.settle(&[&device("mac", State::Paused)]);
        assert_eq!(offer.device(&[&mac], State::Idle, false), Some("mac"));
    }
}
