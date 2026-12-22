//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/ImportFailure.swift`.
//!
//! Why songs of an import could not be copied, told apart only where the
//! person's next step differs.

use std::io::{self, ErrorKind};

/// EIO, ENXIO and ENODEV, and on Linux ENETRESET and EHOSTDOWN: what a drive
/// that was pulled out or a share whose server is gone answers with, and what
/// `ErrorKind` has no name for.
const NAMELESS_UNREACHABLE: &[i32] = if cfg!(target_os = "linux") {
    &[5, 6, 19, 102, 112]
} else {
    &[5, 6, 19]
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ImportFailure {
    /// The disk the library lies on filled up.
    NoSpace,
    /// The place the songs are in stopped handing them over: a network share or
    /// a drive that went away.
    Unreachable,
    /// They are no longer where they were picked: moved or deleted since, or on
    /// a drive that was pulled out.
    Missing,
    /// Anything else, in the system's own words.
    Other(String),
}

impl ImportFailure {
    pub fn of(error: &io::Error) -> Self {
        match error.kind() {
            ErrorKind::StorageFull | ErrorKind::QuotaExceeded => Self::NoSpace,
            ErrorKind::NotFound => Self::Missing,
            ErrorKind::TimedOut
            | ErrorKind::NotConnected
            | ErrorKind::ConnectionReset
            | ErrorKind::ConnectionAborted
            | ErrorKind::ConnectionRefused
            | ErrorKind::HostUnreachable
            | ErrorKind::NetworkUnreachable
            | ErrorKind::NetworkDown
            | ErrorKind::StaleNetworkFileHandle => Self::Unreachable,
            _ if error
                .raw_os_error()
                .is_some_and(|code| NAMELESS_UNREACHABLE.contains(&code)) =>
            {
                Self::Unreachable
            }
            _ => Self::Other(error.to_string()),
        }
    }

    /// The one cause an import tells when songs failed for several: a full disk
    /// first, then a place out of reach, then songs that are gone, then whatever
    /// came first.
    pub fn outweighing(self, earlier: Option<Self>) -> Self {
        match earlier {
            Some(earlier) if earlier.weight() >= self.weight() => earlier,
            _ => self,
        }
    }

    fn weight(&self) -> u8 {
        match self {
            Self::NoSpace => 3,
            Self::Unreachable => 2,
            Self::Missing => 1,
            Self::Other(_) => 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::ImportFailure::{self, Missing, NoSpace, Other, Unreachable};
    use std::io::{Error, ErrorKind};

    #[test]
    fn a_full_disk_is_named() {
        let disk_full = if cfg!(windows) { 112 } else { 28 };
        assert_eq!(ImportFailure::of(&Error::from_raw_os_error(disk_full)), NoSpace);
        assert_eq!(ImportFailure::of(&Error::from(ErrorKind::QuotaExceeded)), NoSpace);
    }

    #[test]
    fn a_place_that_went_away_is_unreachable() {
        for code in NAMELESS {
            assert_eq!(ImportFailure::of(&Error::from_raw_os_error(*code)), Unreachable, "{code}");
        }
        for kind in [
            ErrorKind::TimedOut,
            ErrorKind::NotConnected,
            ErrorKind::HostUnreachable,
            ErrorKind::NetworkUnreachable,
            ErrorKind::StaleNetworkFileHandle,
        ] {
            assert_eq!(ImportFailure::of(&Error::from(kind)), Unreachable, "{kind:?}");
        }
    }

    const NAMELESS: &[i32] = super::NAMELESS_UNREACHABLE;

    #[test]
    fn anything_else_keeps_the_systems_words() {
        let denied = Error::from_raw_os_error(13);
        assert_eq!(ImportFailure::of(&denied), Other(denied.to_string()));
    }

    #[test]
    fn one_cause_stands_for_several() {
        assert_eq!(Unreachable.outweighing(None), Unreachable);
        assert_eq!(NoSpace.outweighing(Some(Unreachable)), NoSpace);
        assert_eq!(Unreachable.outweighing(Some(NoSpace)), NoSpace);
        assert_eq!(Unreachable.outweighing(Some(Missing)), Unreachable);
        assert_eq!(Other("B".into()).outweighing(Some(Missing)), Missing);
        assert_eq!(Other("B".into()).outweighing(Some(Other("A".into()))), Other("A".into()));
    }

    /// The error a real copy gives, so the rule rests on what the system does
    /// and not only on codes typed here.
    #[test]
    fn a_real_copy_of_a_file_that_is_gone_says_so() {
        let gone = std::env::temp_dir().join(format!("flaccy-gone-{}", std::process::id()));
        let error = std::fs::copy(&gone, gone.with_extension("part")).expect_err("there is no such file");
        assert_eq!(ImportFailure::of(&error), Missing);
    }
}
