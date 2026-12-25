//! Announcing this server on the local network over Bonjour, so an Apple TV lists it by name and nobody types an address.
//!
//! The announcement carries only what a device on this network already learns by connecting: the server's name, its
//! `https` addresses here and the pin of its key. The tailnet address is never announced; a device learns it once it is in.

use std::net::{IpAddr, SocketAddr};
use std::time::Duration;

use flaccy_library::logger;

use super::EasyHandle;
use crate::reach::LocalReach;

const CATEGORY: &str = "server";
/// How often the announcement is compared with the addresses the server listens on.
const REVIEW_INTERVAL: Duration = Duration::from_secs(10);
const LONGEST_NAME: usize = 63;
/// A TXT entry is one length byte and at most 255 bytes of `key=value`.
const LONGEST_ENTRY: usize = 255;
const FORMAT: &str = "1";

/// What the network is told.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Advert {
    /// The name a person picks in a list.
    pub name: String,
    pub port: u16,
    /// The addresses behind [`entries`](Self::entries), for responders that publish host records themselves.
    pub addresses: Vec<IpAddr>,
    /// The TXT record, in order.
    pub entries: Vec<(&'static str, String)>,
}

impl Advert {
    /// The announcement for a server called `name` that `reach` describes; `None` while it has no local address.
    pub fn new(name: &str, bound: &[SocketAddr], reach: &LocalReach) -> Option<Self> {
        let port = bound.first()?.port();
        let entries = [
            Some(("v", FORMAT.to_owned())),
            Some(("url", reach.url.clone())),
            reach.ip_url.clone().map(|url| ("alt", url)),
            Some(("pin", reach.pin.clone())),
        ];
        let entries: Vec<_> = entries.into_iter().flatten().collect();
        let fits = entries.iter().all(|(key, value)| key.len() + 1 + value.len() <= LONGEST_ENTRY);
        fits.then(|| Self { name: instance_name(name), port, addresses: bound.iter().map(SocketAddr::ip).collect(), entries })
    }
}

/// `name` cut to what one DNS label holds, at a character's edge.
fn instance_name(name: &str) -> String {
    let mut end = name.len().min(LONGEST_NAME);
    while !name.is_char_boundary(end) {
        end -= 1;
    }
    name[..end].trim_end().to_owned()
}

/// Announces the server for as long as the task runs, following its addresses. A network that cannot be announced on is
/// logged once and tried again: everything but the list on the TV works without it.
pub async fn keep_announced(name: String, addresses: EasyHandle, reach: impl Fn(&[SocketAddr]) -> Option<LocalReach> + Send + Sync + Clone + 'static) {
    let mut published: Option<(Advert, platform::Announcement)> = None;
    let mut last_problem: Option<String> = None;
    loop {
        let bound = addresses.local_network();
        let reach = reach.clone();
        let named = name.clone();
        let wanted = tokio::task::spawn_blocking(move || Advert::new(&named, &bound, &reach(&bound)?)).await.ok().flatten();
        if published.as_ref().map(|(advert, _)| advert) != wanted.as_ref() {
            drop(published.take());
            if let Some(advert) = wanted {
                match platform::Announcement::publish(&advert) {
                    Ok(announcement) => {
                        logger::info(CATEGORY, &format!("announced as \"{}\" on this network", advert.name));
                        last_problem = None;
                        published = Some((advert, announcement));
                    }
                    Err(problem) if last_problem.as_ref() != Some(&problem) => {
                        logger::warn(CATEGORY, &format!("could not announce this server on the network: {problem}; an Apple TV can still be given its address"));
                        last_problem = Some(problem);
                    }
                    Err(_) => {}
                }
            }
        }
        tokio::time::sleep(REVIEW_INTERVAL).await;
    }
}

#[cfg(target_os = "macos")]
mod platform {
    //! The Mac's own responder, reached through `dns_sd.h` in libSystem, which is what a sandboxed app may use.

    use std::ffi::{c_char, c_void, CString};
    use std::ptr;

    use super::Advert;

    type ServiceRef = *mut c_void;

    extern "C" {
        fn DNSServiceRegister(
            service: *mut ServiceRef,
            flags: u32,
            interface: u32,
            name: *const c_char,
            kind: *const c_char,
            domain: *const c_char,
            host: *const c_char,
            port: u16,
            text_length: u16,
            text: *const c_void,
            callback: *const c_void,
            context: *mut c_void,
        ) -> i32;
        fn DNSServiceRefDeallocate(service: ServiceRef);
    }

    /// One registration; the responder forgets it when this is dropped.
    pub struct Announcement(ServiceRef);

    // SAFETY: the reference is used by one owner at a time, and dns_sd allows it to be released on any thread.
    unsafe impl Send for Announcement {}

    impl Announcement {
        pub fn publish(advert: &Advert) -> Result<Self, String> {
            let name = CString::new(advert.name.as_str()).map_err(|_| "its name holds a zero byte".to_owned())?;
            let text = text_record(&advert.entries);
            let length = u16::try_from(text.len()).map_err(|_| "its addresses are too long".to_owned())?;
            let mut service: ServiceRef = ptr::null_mut();
            // SAFETY: every pointer outlives the call, which copies what it needs, and a null callback is allowed.
            let status = unsafe {
                DNSServiceRegister(
                    &mut service,
                    0,
                    0,
                    name.as_ptr(),
                    c"_flaccy._tcp".as_ptr(),
                    ptr::null(),
                    ptr::null(),
                    advert.port.to_be(),
                    length,
                    text.as_ptr().cast(),
                    ptr::null(),
                    ptr::null_mut(),
                )
            };
            if status == 0 { Ok(Self(service)) } else { Err(format!("Bonjour answered {status}")) }
        }
    }

    impl Drop for Announcement {
        fn drop(&mut self) {
            // SAFETY: the reference came from a successful registration and is released once.
            unsafe { DNSServiceRefDeallocate(self.0) }
        }
    }

    /// Each entry as a length byte followed by `key=value`; `Advert::new` keeps them within a byte's reach.
    fn text_record(entries: &[(&'static str, String)]) -> Vec<u8> {
        entries
            .iter()
            .flat_map(|(key, value)| {
                let entry = format!("{key}={value}");
                std::iter::once(entry.len() as u8).chain(entry.into_bytes())
            })
            .collect()
    }
}

#[cfg(not(target_os = "macos"))]
mod platform {
    //! A responder of our own beside avahi or Windows' own. It answers for a host name nobody else holds, so the two never
    //! argue about this computer's `.local` name.

    use mdns_sd::{ServiceDaemon, ServiceInfo};

    use super::Advert;

    const SERVICE: &str = "_flaccy._tcp.local.";

    /// One registration and the responder behind it; both end when this is dropped.
    pub struct Announcement {
        daemon: ServiceDaemon,
        full_name: String,
    }

    impl Announcement {
        pub fn publish(advert: &Advert) -> Result<Self, String> {
            let daemon = ServiceDaemon::new().map_err(|error| error.to_string())?;
            let service = service(advert)?;
            let full_name = service.get_fullname().to_owned();
            daemon.register(service).map_err(|error| error.to_string())?;
            Ok(Self { daemon, full_name })
        }
    }

    fn service(advert: &Advert) -> Result<ServiceInfo, String> {
        let entries: Vec<(&str, &str)> = advert.entries.iter().map(|(key, value)| (*key, value.as_str())).collect();
        ServiceInfo::new(SERVICE, &advert.name, &host_name(advert), advert.addresses.as_slice(), advert.port, entries.as_slice())
            .map_err(|error| error.to_string())
    }

    /// A host name of this server's own, the same on every start: `flaccy-` and the beginning of its key's pin.
    fn host_name(advert: &Advert) -> String {
        let pin = advert.entries.iter().find(|(key, _)| *key == "pin").map(|(_, value)| value.as_str()).unwrap_or_default();
        let label: String = pin.chars().filter(char::is_ascii_alphanumeric).take(12).collect();
        format!("flaccy-{}.local.", label.to_ascii_lowercase())
    }

    impl Drop for Announcement {
        fn drop(&mut self) {
            let _ = self.daemon.unregister(&self.full_name);
            let _ = self.daemon.shutdown();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(text: &str) -> SocketAddr {
        text.parse().unwrap()
    }

    fn reach(ip_url: Option<&str>) -> LocalReach {
        LocalReach { url: "https://arch.local:4545".into(), ip_url: ip_url.map(str::to_owned), pin: "PIN".into() }
    }

    #[test]
    fn the_record_holds_this_networks_addresses_and_the_pin() {
        let advert = Advert::new("arch", &[at("192.168.1.5:4545")], &reach(Some("https://192.168.1.5:4545"))).unwrap();
        assert_eq!((advert.name.as_str(), advert.port), ("arch", 4545));
        let keys: Vec<_> = advert.entries.iter().map(|(key, _)| *key).collect();
        assert_eq!(keys, ["v", "url", "alt", "pin"]);
        assert_eq!(advert.entries[1].1, "https://arch.local:4545");
    }

    #[test]
    fn a_server_without_a_local_address_is_not_announced() {
        assert_eq!(Advert::new("arch", &[], &reach(None)), None);
    }

    #[test]
    fn a_long_name_is_cut_between_characters() {
        let name = instance_name(&"ä".repeat(40));
        assert_eq!(name.chars().count(), 31);
        assert_eq!(instance_name("Living Room Mac"), "Living Room Mac");
    }
}
