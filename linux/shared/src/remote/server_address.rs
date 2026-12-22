//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Remote/ServerAddress.swift`.
//!
//! What a person types into the server field becomes the base every request is
//! built on: a scheme (https unless typed otherwise), a host with an optional
//! port, and an optional path prefix for a server behind a reverse proxy. A
//! trailing `/rest` is dropped because the request builder adds it.

use super::local_network::{self, Place};

/// Where Navidrome and Jellyfin listen unless told otherwise.
const USUAL_PORTS: [u16; 2] = [4533, 8096];

/// The base URL for a typed server address, or `None` when it cannot be used.
pub fn normalize(input: &str) -> Option<String> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    let with_scheme = if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("https://{trimmed}")
    };
    let (scheme, rest) = with_scheme.split_once("://")?;
    let scheme = scheme.to_ascii_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let rest = rest.split(['?', '#']).next().unwrap_or_default();
    let (authority, path) = match rest.find('/') {
        Some(slash) => (&rest[..slash], &rest[slash..]),
        None => (rest, ""),
    };
    if !is_valid_authority(authority) {
        return None;
    }
    let path = strip_rest_suffix(path.trim_end_matches('/'));
    Some(format!("{scheme}://{authority}{path}"))
}

/// Where else the server may answer when nothing at the typed address is one,
/// in the order worth looking.
///
/// An address copied from the browser leads to a page of the server, so the
/// folders above it are tried. A server at home rarely has a certificate, so an
/// address typed without a scheme is tried without encryption when it names a
/// machine of the person's own, and one without a port on the ports Navidrome
/// and Jellyfin listen on. A server out on the internet is never tried without
/// encryption unless the person typed `http://`.
pub fn alternatives(input: &str) -> Vec<String> {
    let Some(typed) = normalize(input) else {
        return Vec::new();
    };
    let Some((scheme, rest)) = typed.split_once("://") else {
        return Vec::new();
    };
    let (authority, path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
    let (host, has_port) = split_authority(authority);
    let is_own = local_network::place(host) != Place::Anywhere;
    let is_bare = !input.contains("://");
    let schemes = if is_bare && is_own { vec!["http", scheme] } else { vec![scheme] };
    let mut found: Vec<String> = Vec::new();
    for scheme in schemes {
        found.extend(folders_above(path).iter().map(|path| format!("{scheme}://{authority}{path}")));
    }
    if is_own && !has_port && (is_bare || scheme == "http") {
        found.extend(USUAL_PORTS.iter().map(|port| format!("http://{authority}:{port}")));
    }
    let mut kept: Vec<String> = Vec::new();
    for address in found {
        if address != typed && !kept.contains(&address) {
            kept.push(address);
        }
    }
    kept
}

/// Whether two addresses name the same place however they were typed: a host
/// name ignores the case of its letters and the dot that may end it.
pub fn is_same(one: &str, other: &str) -> bool {
    match (normalize(one), normalize(other)) {
        (Some(one), Some(other)) => with_plain_host(&one) == with_plain_host(&other),
        _ => false,
    }
}

/// The base URL with its host in small letters and without a dot at its end. A
/// name and password before the host, and the path after it, stay as typed.
fn with_plain_host(base: &str) -> String {
    let Some((scheme, rest)) = base.split_once("://") else {
        return base.to_string();
    };
    let (authority, path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
    let (login, place) = authority.split_at(authority.rfind('@').map_or(0, |at| at + 1));
    let typed = split_authority(place).0;
    let lowered = typed.to_lowercase();
    let host = lowered.strip_suffix('.').filter(|host| !host.is_empty()).unwrap_or(&lowered);
    format!("{scheme}://{login}{host}{}{path}", &place[typed.len()..])
}

/// The path itself, then each folder above it, down to none.
fn folders_above(path: &str) -> Vec<&str> {
    let mut paths = vec![path];
    while let Some(slash) = paths.last().and_then(|path| path.rfind('/')) {
        paths.push(&path[..slash]);
    }
    paths
}

/// The host of `host:port` and whether a port follows it; the colons inside an
/// IPv6 literal's brackets are its own.
fn split_authority(authority: &str) -> (&str, bool) {
    let end = authority.rfind(']').unwrap_or(0);
    match authority[end..].rfind(':') {
        Some(colon) => (&authority[..end + colon], true),
        None => (authority, false),
    }
}

/// The host a base URL names, without the brackets of an IPv6 literal; `None` when it names none.
pub fn host(url: &str) -> Option<&str> {
    let rest = url.split_once("://").map_or(url, |(_, rest)| rest);
    let authority = rest.split(['/', '?', '#']).next()?;
    let host = match authority.strip_prefix('[') {
        Some(inside) => inside.split(']').next()?,
        None => authority.rsplit_once(':').map_or(authority, |(host, _)| host),
    };
    (!host.is_empty()).then_some(host)
}

/// Whether the host is present and any port after it is all digits.
fn is_valid_authority(authority: &str) -> bool {
    let after_ipv6_host = authority.rfind(']').map_or(0, |bracket| bracket + 1);
    let (host, port) = match authority[after_ipv6_host..].rfind(':') {
        Some(colon) => (
            &authority[..after_ipv6_host + colon],
            Some(&authority[after_ipv6_host + colon + 1..]),
        ),
        None => (authority, None),
    };
    let port_is_valid = match port {
        Some(port) => !port.is_empty() && port.bytes().all(|byte| byte.is_ascii_digit()),
        None => true,
    };
    !host.is_empty() && port_is_valid
}

/// Drops a trailing `/rest` the person pasted from the server's API address.
fn strip_rest_suffix(path: &str) -> &str {
    path.strip_suffix("/rest")
        .unwrap_or(path)
        .trim_end_matches('/')
}

#[cfg(test)]
mod tests {
    use super::{alternatives, host, is_same, normalize};

    #[test]
    fn a_bare_address_at_home_is_tried_without_encryption_and_on_the_usual_ports() {
        assert_eq!(alternatives("192.168.1.20:4533"), ["http://192.168.1.20:4533"]);
        assert_eq!(alternatives(" nas "), ["http://nas", "http://nas:4533", "http://nas:8096"]);
        assert_eq!(alternatives("http://nas.local"), ["http://nas.local:4533", "http://nas.local:8096"]);
        assert_eq!(alternatives("[fd12::5]:4533"), ["http://[fd12::5]:4533"]);
        assert!(alternatives("https://nas.local").is_empty());
    }

    #[test]
    fn an_address_copied_from_the_browser_leads_to_the_server_above_it() {
        assert_eq!(alternatives("http://nas:4533/app/#/album/all?view=grid"), ["http://nas:4533"]);
        assert_eq!(
            alternatives("https://h.example/navidrome/app/"),
            ["https://h.example/navidrome", "https://h.example"]
        );
        assert_eq!(
            alternatives("nas:4533/app"),
            ["http://nas:4533/app", "http://nas:4533", "https://nas:4533"]
        );
    }

    #[test]
    fn a_server_on_the_internet_is_never_tried_without_encryption() {
        assert!(alternatives("music.example.com").is_empty());
        assert_eq!(alternatives("music.example.com:4533/app"), ["https://music.example.com:4533"]);
        assert!(alternatives("").is_empty());
    }

    #[test]
    fn a_place_is_the_same_however_its_host_was_typed() {
        assert!(is_same("https://Nas.local:4533/Music/", "HTTPS://nas.LOCAL.:4533/Music/rest"));
        assert!(is_same("Studio-PC.local", "https://studio-pc.local"));
        assert!(is_same("http://[FD12::5]:4533", "http://[fd12::5]:4533"));
        assert!(!is_same("https://nas.local/Music", "https://nas.local/music"));
        assert!(!is_same("https://Ana:Pw@nas.local", "https://ana:pw@nas.local"));
        assert!(!is_same("http://nas.local", "https://nas.local"));
        assert!(!is_same("nas.local:4533", "nas.local"));
        assert!(!is_same("", ""));
    }

    #[test]
    fn the_host_of_a_base_url_drops_scheme_port_path_and_brackets() {
        assert_eq!(host("https://arch.local:4545"), Some("arch.local"));
        assert_eq!(host("http://100.64.0.1:4545/rest"), Some("100.64.0.1"));
        assert_eq!(host("https://[fd12::5]:4545"), Some("fd12::5"));
        assert_eq!(host("https://music.example.com"), Some("music.example.com"));
        assert_eq!(host("https://"), None);
    }

    #[test]
    fn a_bare_host_gets_https() {
        assert_eq!(
            normalize("music.example.ts.net").as_deref(),
            Some("https://music.example.ts.net")
        );
    }

    #[test]
    fn keeps_an_http_scheme_port_and_drops_the_trailing_slash() {
        assert_eq!(
            normalize("http://192.168.1.5:4533/").as_deref(),
            Some("http://192.168.1.5:4533")
        );
    }

    #[test]
    fn keeps_a_path_prefix_and_drops_a_trailing_rest() {
        assert_eq!(
            normalize("https://h.example/navidrome/rest/").as_deref(),
            Some("https://h.example/navidrome")
        );
        assert_eq!(
            normalize("https://h.example/rest").as_deref(),
            Some("https://h.example")
        );
    }

    #[test]
    fn rejects_other_schemes_and_empty_input() {
        assert_eq!(normalize("ftp://x"), None);
        assert_eq!(normalize(""), None);
        assert_eq!(normalize("   "), None);
        assert_eq!(normalize("https://"), None);
        assert_eq!(normalize("https://:4533"), None);
        assert_eq!(normalize("https://h.example:port"), None);
    }

    #[test]
    fn drops_query_and_fragment_and_trims_whitespace() {
        assert_eq!(
            normalize("  https://h.example:8443?x=1#y ").as_deref(),
            Some("https://h.example:8443")
        );
    }

    #[test]
    fn keeps_a_bracketed_ipv6_host_with_a_port() {
        assert_eq!(
            normalize("http://[::1]:4533").as_deref(),
            Some("http://[::1]:4533")
        );
    }
}
