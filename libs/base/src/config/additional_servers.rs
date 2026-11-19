use anyhow::{bail, Result};
use hbb_common::{
    config::{
        Config, DEFAULT_SETTINGS, EXE_RENDEZVOUS_SERVER, OVERWRITE_SETTINGS,
        PROD_RENDEZVOUS_SERVER, RELAY_PORT, RENDEZVOUS_PORT, RENDEZVOUS_SERVERS,
    },
    sodiumoxide::base64::{self, Variant},
};
use serde_derive::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    net::{Ipv4Addr, Ipv6Addr},
};

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct AdditionalServer {
    pub host: String,
    #[serde(default)]
    pub relay: String,
    #[serde(default)]
    pub key: String,
    #[serde(default = "enabled_by_default")]
    pub enabled: bool,
}

fn enabled_by_default() -> bool {
    true
}

/// Normalizes an ID server endpoint, adding the default rendezvous port when omitted.
pub fn canonicalize_host(host: &str) -> Result<String> {
    canonicalize_endpoint(host, RENDEZVOUS_PORT)
}

fn canonicalize_endpoint(endpoint: &str, default_port: i32) -> Result<String> {
    let endpoint = endpoint.trim();
    if endpoint.is_empty()
        || endpoint.contains(['/', '@', '?', '#', '\\'])
        || endpoint.chars().any(char::is_whitespace)
    {
        bail!("Invalid server endpoint: {endpoint:?}");
    }

    let (host, port) = if let Some(bracketed) = endpoint.strip_prefix('[') {
        let Some(end) = bracketed.find(']') else {
            bail!("Invalid IPv6 server endpoint: {endpoint:?}");
        };
        let address = bracketed[..end]
            .parse::<Ipv6Addr>()
            .map_err(|_| anyhow::anyhow!("Invalid IPv6 server endpoint: {endpoint:?}"))?;
        let suffix = &bracketed[end + 1..];
        let port = if suffix.is_empty() {
            default_port
        } else if let Some(port) = suffix.strip_prefix(':') {
            parse_port(port, endpoint)?
        } else {
            bail!("Invalid IPv6 server endpoint: {endpoint:?}");
        };
        (format!("[{address}]"), port)
    } else if let Ok(address) = endpoint.parse::<Ipv6Addr>() {
        (format!("[{address}]"), default_port)
    } else {
        let (host, port) = match endpoint.rsplit_once(':') {
            Some((host, port)) if !host.contains(':') => (host, parse_port(port, endpoint)?),
            Some(_) => bail!("Invalid server endpoint: {endpoint:?}"),
            None => (endpoint, default_port),
        };
        if host.is_empty() {
            bail!("Invalid server endpoint: {endpoint:?}");
        }
        let host = match host.parse::<Ipv4Addr>() {
            Ok(address) => address.to_string(),
            Err(_) => {
                if host.len() > 253
                    || !host.split('.').all(|label| {
                        !label.is_empty()
                            && label.len() <= 63
                            && label.as_bytes()[0].is_ascii_alphanumeric()
                            && label.as_bytes()[label.len() - 1].is_ascii_alphanumeric()
                            && label
                                .bytes()
                                .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
                    })
                {
                    bail!("Invalid server hostname: {host:?}");
                }
                host.to_ascii_lowercase()
            }
        };
        (host, port)
    };

    Ok(format!("{host}:{port}"))
}

fn parse_port(port: &str, endpoint: &str) -> Result<i32> {
    let port = port
        .parse::<i32>()
        .map_err(|_| anyhow::anyhow!("Invalid server port in {endpoint:?}"))?;
    if !(1..=65535).contains(&port) {
        bail!("Invalid server port in {endpoint:?}");
    }
    Ok(port)
}

pub fn parse_additional_servers(raw: &str, main_host: &str) -> Result<Vec<AdditionalServer>> {
    parse_additional_servers_with_primary_hosts(raw, &[main_host.to_owned()])
}

pub fn parse_additional_servers_with_primary_hosts(
    raw: &str,
    primary_hosts: &[String],
) -> Result<Vec<AdditionalServer>> {
    if raw.trim().is_empty() {
        return Ok(Vec::new());
    }
    let mut servers: Vec<AdditionalServer> = serde_json::from_str(raw)
        .map_err(|err| anyhow::anyhow!("Invalid additional-rendezvous-servers JSON: {err}"))?;
    let main_hosts: std::collections::HashSet<_> = primary_hosts
        .iter()
        .map(|host| canonicalize_host(host))
        .collect::<Result<_>>()?;
    let mut hosts = std::collections::HashSet::with_capacity(servers.len());
    for server in &mut servers {
        server.host = canonicalize_host(&server.host)?;
        if main_hosts.contains(&server.host) {
            bail!(
                "Additional ID server duplicates the primary server: {}",
                server.host
            );
        }
        if !hosts.insert(server.host.clone()) {
            bail!("Duplicate additional ID server: {}", server.host);
        }
        if !server.relay.is_empty() {
            server.relay = canonicalize_endpoint(&server.relay, RELAY_PORT)?;
        }
        if !server.key.is_empty() {
            let key = base64::decode(&server.key, Variant::Original)
                .map_err(|_| anyhow::anyhow!("Invalid public key for {}", server.host))?;
            if key.len() != 32 {
                bail!("Invalid public key length for {}", server.host);
            }
        }
    }
    Ok(servers)
}

/// Returns the current primary hosts plus any primary host selected by pending options.
/// The union deliberately rejects a few atomic primary/additional server swaps.
pub fn primary_hosts_with_pending_options(options: &HashMap<String, String>) -> Vec<String> {
    let mut hosts = Config::get_rendezvous_servers();
    if !EXE_RENDEZVOUS_SERVER.read().unwrap().is_empty() {
        return hosts;
    }

    let mut effective_options = DEFAULT_SETTINGS.read().unwrap().clone();
    effective_options.extend(options.clone());
    effective_options.extend(OVERWRITE_SETTINGS.read().unwrap().clone());
    let custom_key = crate::config::keys::OPTION_CUSTOM_RENDEZVOUS_SERVER;
    let custom = effective_options
        .get(custom_key)
        .cloned()
        .unwrap_or_default();
    if !custom.is_empty() {
        hosts.push(custom);
        return hosts;
    }

    let production = PROD_RENDEZVOUS_SERVER.read().unwrap().clone();
    if !production.is_empty() {
        hosts.push(production);
        return hosts;
    }

    hosts.extend(RENDEZVOUS_SERVERS.iter().map(|host| (*host).to_owned()));
    let rendezvous_servers = effective_options
        .get("rendezvous-servers")
        .cloned()
        .unwrap_or_default();
    hosts.extend(
        rendezvous_servers
            .split(',')
            .filter(|host| host.contains('.'))
            .map(str::to_owned),
    );
    hosts
}

pub fn canonicalize_additional_servers_with_primary_hosts(
    raw: &str,
    primary_hosts: &[String],
) -> Result<String> {
    let servers = parse_additional_servers_with_primary_hosts(raw, primary_hosts)?;
    Ok(serde_json::to_string(&servers)?)
}

/// Returns a matching enabled profile, rejects a known disabled profile, or leaves an
/// unconfigured explicit `id@host` to the legacy external-server behavior.
pub fn find_additional_server(
    host: &str,
    raw: &str,
    main_host: &str,
) -> Result<Option<AdditionalServer>> {
    let host = canonicalize_host(host)?;
    let servers = parse_additional_servers(raw, main_host)?;
    let Some(server) = servers.into_iter().find(|server| server.host == host) else {
        return Ok(None);
    };
    if !server.enabled {
        bail!("Additional ID server is disabled: {host}");
    }
    Ok(Some(server))
}

#[cfg(test)]
mod tests {
    use super::{
        canonicalize_host, find_additional_server, parse_additional_servers,
        parse_additional_servers_with_primary_hosts,
    };

    const MAIN: &str = "primary.example:21116";

    #[test]
    fn parses_defaults_and_canonicalizes_hosts() {
        let servers = parse_additional_servers(
            r#"[{"host":" HBBS.Example.COM ","relay":"Relay.Example.com","key":"","enabled":true},{"host":"[2001:0db8::1]","enabled":false}]"#,
            MAIN,
        )
        .unwrap();
        assert_eq!(servers[0].host, "hbbs.example.com:21116");
        assert_eq!(servers[0].relay, "relay.example.com:21117");
        assert!(servers[0].enabled);
        assert_eq!(servers[1].host, "[2001:db8::1]:21116");
        assert!(!servers[1].enabled);
    }

    #[test]
    fn rejects_invalid_json_duplicate_and_primary_hosts() {
        assert!(parse_additional_servers("", MAIN).unwrap().is_empty());
        assert!(parse_additional_servers("  ", MAIN).unwrap().is_empty());
        assert!(parse_additional_servers("not json", MAIN).is_err());
        assert!(parse_additional_servers(
            r#"[{"host":"edge.example"},{"host":"EDGE.EXAMPLE:21116"}]"#,
            MAIN
        )
        .is_err());
        assert!(parse_additional_servers(r#"[{"host":"PRIMARY.EXAMPLE"}]"#, MAIN).is_err());
        assert!(parse_additional_servers_with_primary_hosts(
            r#"[{"host":"fallback.example"}]"#,
            &[MAIN.to_owned(), "fallback.example:21116".to_owned()],
        )
        .is_err());
    }

    #[test]
    fn rejects_invalid_keys_and_endpoints() {
        assert!(
            parse_additional_servers(r#"[{"host":"edge.example","key":"not a key"}]"#, MAIN)
                .is_err()
        );
        assert!(canonicalize_host("https://edge.example").is_err());
        assert!(canonicalize_host("edge.example:0").is_err());
        assert!(canonicalize_host("[not-ipv6]").is_err());
    }

    #[test]
    fn lookup_distinguishes_enabled_disabled_and_unknown_servers() {
        let raw = r#"[{"host":"edge.example"},{"host":"off.example","enabled":false}]"#;
        assert_eq!(
            find_additional_server("EDGE.EXAMPLE:21116", raw, MAIN)
                .unwrap()
                .unwrap()
                .host,
            "edge.example:21116"
        );
        assert!(find_additional_server("off.example", raw, MAIN).is_err());
        assert!(find_additional_server("legacy.example", raw, MAIN)
            .unwrap()
            .is_none());
    }
}
