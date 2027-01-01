//! What a Play On list offers: where the music in hand can go, and the music that already plays somewhere else.

use super::presence::State;
use super::roster::Device;

/// What pressing one of the places does.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Lead {
    /// There is music in hand, and it moves to the place.
    Send,
    /// There is none, so the place is controlled and what the person picks next starts there.
    #[default]
    Start,
}

impl Lead {
    pub fn word(self) -> &'static str {
        match self {
            Lead::Send => "send",
            Lead::Start => "start",
        }
    }
}

/// The two halves of a Play On list, so that sending music away and working music that plays elsewhere are never the same
/// press. Mirrors FlaccyCore `PlayOn.Board`.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Board {
    pub lead: Lead,
    /// Where the music can go, `None` for this device, which comes first while it controls another.
    pub places: Vec<Option<String>>,
    /// The other devices with music of their own, to control or to bring here.
    pub elsewhere: Vec<String>,
}

impl Board {
    /// `devices` are the person's others in the order a list shows them, `own` is what this device does itself, and `target`
    /// is the device it controls. A device that has music is no place to start from when there is none in hand: it stands in
    /// `elsewhere` alone.
    pub fn of(devices: &[&Device], own: State, target: Option<&str>) -> Board {
        let driven = match target {
            Some(target) => devices.iter().find(|device| device.id == target).map_or(State::Offline, |device| device.state),
            None => own,
        };
        let lead = if has_music(driven) { Lead::Send } else { Lead::Start };
        let others = || devices.iter().filter(|device| device.state != State::Offline && Some(device.id.as_str()) != target);
        let this = target.map(|_| None);
        Board {
            lead,
            places: this
                .into_iter()
                .chain(others().filter(|device| lead == Lead::Send || !has_music(device.state)).map(|device| Some(device.id.clone())))
                .collect(),
            elsewhere: others().filter(|device| has_music(device.state)).map(|device| device.id.clone()).collect(),
        }
    }
}

fn has_music(state: State) -> bool {
    matches!(state, State::Playing | State::Paused)
}
