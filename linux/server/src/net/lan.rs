//! Sharing on the local network: which of this host's addresses to bind when the
//! `lan` setting is on, who may connect to them, and the address a device on the
//! same network is told to use.
//!
//! Connections from the local network are served over TLS with the key in
//! [`crate::lan_identity`], so a device token never crosses Wi-Fi in clear text.

use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::path::Path;

use flaccy_library::os;
use flaccy_shared::remote::local_network::{is_bindable_local_network, is_local_network};

use super::{mdns, tailnet};
use crate::native::machine_name;

const BONJOUR_SUFFIX: &str = ".local";
const AVAHI_SOCKETS: [&str; 2] = ["/run/avahi-daemon/socket", "/var/run/avahi-daemon/socket"];
const LINUX_ROUTES: &str = "/proc/net/route";
const DEFAULT_DESTINATION: &str = "00000000";
/// Interfaces that carry containers, virtual machines, VPNs or Apple's peer links: devices on the Wi-Fi never reach them.
const VIRTUAL_INTERFACE_PREFIXES: &[&str] = &[
    "docker", "br-", "veth", "virbr", "vnet", "vmnet", "vboxnet", "cni", "flannel", "cali", "kube", "podman", "lxc", "lxd",
    "incusbr", "zt", "wg", "tun", "tap", "tailscale", "utun", "ppp", "ipsec", "nordlynx", "proton", "mullvad", "cscotun",
    "gpd", "ham", "bridge", "awdl", "llw", "anpi", "vmenet",
];

/// The same on Windows, where an adapter goes by the name a person reads in the network settings, compared in lower case.
const VIRTUAL_ADAPTER_PREFIXES: &[&str] = &[
    "vethernet", "vmware", "virtualbox", "tailscale", "wireguard", "openvpn", "tap-windows", "nordlynx", "nordvpn", "protonvpn",
    "mullvad", "expressvpn", "surfshark", "zerotier", "hamachi", "radmin", "npcap", "bluetooth", "local area connection*",
];
/// A Hyper-V switch. One that is bridged to the network card takes the card's address over.
const SWITCH_PREFIX: &str = "vethernet";
/// An address nobody has. A socket pointed at it sends nothing and learns which of this computer's addresses it would use.
const ELSEWHERE: (Ipv4Addr, u16) = (Ipv4Addr::new(192, 0, 2, 1), 9);

/// What one look at the interfaces found.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Found {
    pub tailnet: Vec<IpAddr>,
    pub local: Vec<IpAddr>,
}

/// The tailnet addresses and, when `lan` is on, the bindable local network addresses of this host's real interfaces.
pub fn discover(lan: bool) -> io::Result<Found> {
    Ok(classify(reachable_addresses(&if_addrs::get_if_addrs()?), lan))
}

/// The addresses a device elsewhere could use: the tailnet's, on whatever interface Tailscale made, and every address of
/// the real interfaces. `doctor` reads the same list, so it names the addresses the server binds.
pub fn reachable_addresses(interfaces: &[if_addrs::Interface]) -> Vec<IpAddr> {
    let outward = if cfg!(windows) { outward_address() } else { None };
    interfaces
        .iter()
        .filter(|interface| {
            let is_real = if cfg!(windows) {
                !is_virtual_adapter(&interface.name, outward == Some(interface.ip()))
            } else {
                !is_virtual_interface(&interface.name)
            };
            is_real || tailnet::is_tailnet(interface.ip())
        })
        .map(if_addrs::Interface::ip)
        .collect()
}

/// Whether an interface name belongs to a container, virtual machine, VPN or peer link rather than the network a person is on.
pub fn is_virtual_interface(name: &str) -> bool {
    VIRTUAL_INTERFACE_PREFIXES.iter().any(|prefix| name.starts_with(prefix))
}

/// The same for the name of a Windows adapter; `leads_out` when it carries the default route.
fn is_virtual_adapter(name: &str, leads_out: bool) -> bool {
    let name = name.to_lowercase();
    let is_bridged_switch = leads_out && name.starts_with(SWITCH_PREFIX);
    !is_bridged_switch && VIRTUAL_ADAPTER_PREFIXES.iter().any(|prefix| name.starts_with(prefix))
}

/// The address of this computer that carries the default route.
fn outward_address() -> Option<IpAddr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect(ELSEWHERE).ok()?;
    socket.local_addr().ok().map(|address| address.ip()).filter(|address| !address.is_unspecified())
}

/// `local` with the addresses of the interface that carries the default route first, so a link names the address
/// a phone on the same Wi-Fi can reach. Keeps the order otherwise.
pub fn by_preference(local: Vec<IpAddr>) -> Vec<IpAddr> {
    let Some(interface) = default_route_interface() else {
        return local;
    };
    let on_default: Vec<IpAddr> = if_addrs::get_if_addrs()
        .map(|found| found.into_iter().filter(|candidate| candidate.name == interface).map(|candidate| candidate.ip()).collect())
        .unwrap_or_default();
    let (first, rest): (Vec<IpAddr>, Vec<IpAddr>) = local.into_iter().partition(|ip| on_default.contains(ip));
    first.into_iter().chain(rest).collect()
}

/// The interface the default route leaves through: `/proc/net/route` on Linux, `route -n get default` on a Mac, the one
/// with the outward address on Windows.
fn default_route_interface() -> Option<String> {
    if cfg!(windows) {
        let outward = outward_address()?;
        return if_addrs::get_if_addrs().ok()?.into_iter().find(|candidate| candidate.ip() == outward).map(|found| found.name);
    }
    if cfg!(target_os = "linux") {
        return default_route_in(&std::fs::read_to_string(LINUX_ROUTES).ok()?);
    }
    if cfg!(target_os = "macos") {
        let output = std::process::Command::new("/sbin/route").args(["-n", "get", "default"]).output().ok()?;
        let text = String::from_utf8(output.stdout).ok()?;
        return text.lines().find_map(|line| line.trim().strip_prefix("interface:").map(|name| name.trim().to_owned()));
    }
    None
}

/// The interface of the lowest-metric default route in a `/proc/net/route` table.
fn default_route_in(table: &str) -> Option<String> {
    table
        .lines()
        .skip(1)
        .filter_map(|line| {
            let fields: Vec<&str> = line.split_whitespace().collect();
            let metric = fields.get(6)?.parse::<u32>().ok()?;
            (fields.get(1) == Some(&DEFAULT_DESTINATION)).then(|| (metric, fields[0].to_owned()))
        })
        .min()
        .map(|(_, interface)| interface)
}

/// Splits `candidates` into tailnet and local network addresses, each sorted with IPv4 first and deduplicated.
pub fn classify(candidates: impl IntoIterator<Item = IpAddr>, lan: bool) -> Found {
    let candidates: Vec<IpAddr> = candidates.into_iter().collect();
    let tailnet = tailnet::tailnet_only(candidates.iter().copied());
    let mut local: Vec<IpAddr> = if lan {
        candidates.into_iter().filter(|ip| is_bindable_local_network(*ip)).collect()
    } else {
        Vec::new()
    };
    local.sort_by_key(|ip| (ip.is_ipv6(), *ip));
    local.dedup();
    Found { tailnet, local }
}

/// Whether a peer may connect while the server also shares on the local network.
pub fn source_allowed_with_lan(peer: IpAddr) -> bool {
    tailnet::source_allowed(peer) || is_local_network(peer)
}

/// Whether a connection from `peer` is served over TLS: every local network peer is, tailnet and loopback ones are not.
pub fn wants_tls(peer: IpAddr) -> bool {
    is_local_network(peer) && !tailnet::source_allowed(peer)
}

/// The host a device on this network should use: the Bonjour name when this machine answers to one,
/// otherwise the first local IPv4 address, otherwise the first local address, in the order `bound` lists them.
pub fn device_host(bound: &[SocketAddr], machine_name: &str, answers_bonjour: bool) -> Option<String> {
    let local: Vec<IpAddr> = bound.iter().map(SocketAddr::ip).filter(|ip| is_bindable_local_network(*ip)).collect();
    if local.is_empty() {
        return None;
    }
    if answers_bonjour {
        if let Some(name) = bonjour_name(machine_name) {
            return Some(name);
        }
    }
    let chosen = local.iter().find(|ip| ip.is_ipv4()).or_else(|| local.first())?;
    Some(match chosen {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => format!("[{v6}]"),
    })
}

/// The `https://` URL for a host and port.
pub fn url(host: &str, port: u16) -> String {
    format!("https://{host}:{port}")
}

/// `name.local` for a host name, or `None` when the name cannot be one Bonjour label.
pub fn bonjour_name(machine_name: &str) -> Option<String> {
    let trimmed = machine_name.trim().trim_end_matches('.');
    let label = trimmed.strip_suffix(BONJOUR_SUFFIX).unwrap_or(trimmed);
    let label = label.split('.').next().unwrap_or_default();
    let valid = !label.is_empty() && label.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-');
    valid.then(|| format!("{label}{BONJOUR_SUFFIX}"))
}

/// The name this machine answers to over Bonjour, without `.local`: the Mac's LocalHostName, the name avahi publishes on
/// Linux, which avahi renames (`arch-2`) when another machine already holds the host name, or the computer's own name on
/// Windows when a question for it is answered. `None` when nothing answers for
/// this machine over Bonjour, so devices are given its IP address instead.
pub fn local_host_name() -> Option<String> {
    if cfg!(target_os = "macos") {
        return command_output("/usr/sbin/scutil", &["--get", "LocalHostName"]).filter(|name| !name.is_empty());
    }
    if cfg!(windows) {
        let IpAddr::V4(address) = outward_address()? else {
            return None;
        };
        let name = machine_name();
        return mdns::answers(name, address).then(|| name.to_owned());
    }
    if !AVAHI_SOCKETS.iter().any(|socket| Path::new(socket).exists()) {
        return None;
    }
    let reply = command_output("busctl", &["--system", "call", "org.freedesktop.Avahi", "/", "org.freedesktop.Avahi.Server", "GetHostNameFqdn"])?;
    avahi_host_name(&reply)
}

/// The label of the name in a `busctl` reply such as `s "arch-2.local"`.
fn avahi_host_name(reply: &str) -> Option<String> {
    let quoted = reply.trim().strip_prefix("s ")?.trim().trim_matches('"');
    let label = quoted.trim_end_matches('.').strip_suffix(BONJOUR_SUFFIX).unwrap_or(quoted);
    (!label.is_empty() && !label.contains('.')).then(|| label.to_owned())
}

fn command_output(program: &str, arguments: &[&str]) -> Option<String> {
    let output = os::background_command(program).args(arguments).output().ok()?;
    output.status.success().then(|| String::from_utf8_lossy(&output.stdout).trim().to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(text: &str) -> IpAddr {
        text.parse().unwrap()
    }

    fn at(text: &str) -> SocketAddr {
        text.parse().unwrap()
    }

    #[test]
    fn local_addresses_are_found_only_when_lan_is_on() {
        let candidates = [ip("192.168.1.5"), ip("100.91.211.44"), ip("127.0.0.1"), ip("fe80::1"), ip("fd12::5"), ip("8.8.8.8")];
        let off = classify(candidates, false);
        assert_eq!(off.tailnet, vec![ip("100.91.211.44")]);
        assert!(off.local.is_empty());
        let on = classify(candidates, true);
        assert_eq!(on.local, vec![ip("192.168.1.5"), ip("fd12::5")]);
    }

    #[test]
    fn local_peers_are_allowed_and_served_over_tls() {
        assert!(source_allowed_with_lan(ip("192.168.1.20")));
        assert!(source_allowed_with_lan(ip("100.64.0.9")));
        assert!(source_allowed_with_lan(ip("127.0.0.1")));
        assert!(!source_allowed_with_lan(ip("8.8.8.8")));
        assert!(wants_tls(ip("192.168.1.20")));
        assert!(wants_tls(ip("fe80::2")));
        assert!(!wants_tls(ip("100.64.0.9")));
        assert!(!wants_tls(ip("127.0.0.1")));
    }

    #[test]
    fn the_device_host_prefers_the_bonjour_name_then_ipv4() {
        let bound = [at("127.0.0.1:4545"), at("[fd12::5]:4545"), at("192.168.1.5:4545")];
        assert_eq!(device_host(&bound, "Marcuss-Mac.local", true).as_deref(), Some("Marcuss-Mac.local"));
        assert_eq!(device_host(&bound, "arch", true).as_deref(), Some("arch.local"));
        assert_eq!(device_host(&bound, "arch", false).as_deref(), Some("192.168.1.5"));
        assert_eq!(device_host(&[at("[fd12::5]:4545")], "arch", false).as_deref(), Some("[fd12::5]"));
        assert_eq!(device_host(&[at("127.0.0.1:4545"), at("100.64.0.1:4545")], "arch", true), None);
    }

    #[test]
    fn a_name_that_cannot_be_a_label_falls_back_to_the_address() {
        assert_eq!(bonjour_name("my box"), None);
        assert_eq!(bonjour_name(""), None);
        assert_eq!(bonjour_name("arch.example.org").as_deref(), Some("arch.local"));
        let bound = [at("192.168.1.5:4545")];
        assert_eq!(device_host(&bound, "my box", true).as_deref(), Some("192.168.1.5"));
    }

    #[test]
    fn container_vm_and_vpn_interfaces_are_virtual() {
        for name in ["docker0", "br-3cd57705626c", "veth12ab", "virbr0", "tailscale0", "utun3", "bridge100", "awdl0", "wg0"] {
            assert!(is_virtual_interface(name), "{name}");
        }
        for name in ["enp7s0", "eth0", "wlan0", "wlp2s0", "en0", "en1"] {
            assert!(!is_virtual_interface(name), "{name}");
        }
    }

    #[test]
    fn windows_adapters_of_virtual_machines_and_vpns_are_virtual() {
        for name in [
            "vEthernet (WSL (Hyper-V firewall))",
            "vEthernet (Default Switch)",
            "VMware Network Adapter VMnet8",
            "VirtualBox Host-Only Network",
            "Tailscale",
            "Local Area Connection* 2",
            "Bluetooth Network Connection",
            "NordLynx",
        ] {
            assert!(is_virtual_adapter(name, false), "{name}");
        }
        for name in ["Ethernet", "Ethernet 2", "Wi-Fi", "WLAN", "Local Area Connection", "Ethernet (Kabel)"] {
            assert!(!is_virtual_adapter(name, false), "{name}");
        }
        assert!(!is_virtual_adapter("vEthernet (External)", true), "a switch bridged to the network card");
        assert!(is_virtual_adapter("NordLynx", true), "a VPN that carries everything is still no way in");
    }

    #[test]
    fn the_outward_address_is_one_of_this_computers_own() {
        if let Some(address) = outward_address() {
            let own: Vec<IpAddr> = if_addrs::get_if_addrs().unwrap().iter().map(if_addrs::Interface::ip).collect();
            assert!(own.contains(&address), "{address} in {own:?}");
        }
    }

    #[test]
    fn the_default_route_is_the_lowest_metric_zero_destination() {
        let table = "Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\n\
            docker0\t000011AC\t00000000\t0001\t0\t0\t0\t0000FFFF\n\
            wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\n\
            enp7s0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\n";
        assert_eq!(default_route_in(table).as_deref(), Some("enp7s0"));
        assert_eq!(default_route_in("Iface\tDestination\n"), None);
    }

    #[test]
    fn avahi_renames_are_read_from_its_reply() {
        assert_eq!(avahi_host_name("s \"arch-2.local\"").as_deref(), Some("arch-2"));
        assert_eq!(avahi_host_name("s \"arch.local.\"\n").as_deref(), Some("arch"));
        assert_eq!(avahi_host_name("s \"\""), None);
        assert_eq!(avahi_host_name("garbage"), None);
    }

    #[test]
    fn urls_are_https_with_the_port() {
        assert_eq!(url("arch.local", 4545), "https://arch.local:4545");
    }
}
