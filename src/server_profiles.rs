use base::config::{
    additional_servers::{
        canonicalize_additional_servers_with_primary_hosts, canonicalize_host,
        parse_additional_servers_with_primary_hosts,
    },
    keys,
};
use hbb_common::{
    anyhow::{bail, Context},
    config::{Config, EXE_RENDEZVOUS_SERVER, PROD_RENDEZVOUS_SERVER, RENDEZVOUS_SERVERS},
    ResultType,
};
use serde_derive::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub(crate) struct ServerProfile {
    pub name: String,
    #[serde(rename = "host")]
    pub id_server: String,
    pub relay: String,
    pub api: String,
    pub key: String,
    #[serde(default = "enabled_by_default")]
    pub enabled: bool,
}

fn enabled_by_default() -> bool {
    true
}

impl ServerProfile {
    fn from_options(name: String, options: &HashMap<String, String>) -> Self {
        Self {
            name,
            id_server: option(options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER),
            relay: option(options, keys::OPTION_RELAY_SERVER),
            api: option(options, keys::OPTION_API_SERVER),
            key: option(options, keys::OPTION_KEY),
            enabled: true,
        }
    }

    fn same_config(&self, other: &Self) -> bool {
        self.id_server == other.id_server
            && self.relay == other.relay
            && self.api == other.api
            && self.key == other.key
    }
}

fn option(options: &HashMap<String, String>, key: &str) -> String {
    options.get(key).cloned().unwrap_or_default()
}

fn add_unique(profiles: &mut Vec<ServerProfile>, profile: ServerProfile) {
    if let Some(existing) = profiles
        .iter_mut()
        .find(|existing| existing.same_config(&profile))
    {
        existing.enabled |= profile.enabled;
    } else {
        profiles.push(profile);
    }
}

fn validate_profile(profile: &ServerProfile) -> ResultType<()> {
    if !profile.id_server.is_empty() {
        canonicalize_host(&profile.id_server)?;
    }
    if !profile.relay.is_empty() {
        let probe = serde_json::to_string(&[serde_json::json!({
            "host": "profile-validation.example",
            "relay": profile.relay,
        })])?;
        parse_additional_servers_with_primary_hosts(&probe, &[])?;
    }
    if !profile.api.is_empty()
        && !profile.api.starts_with("http://")
        && !profile.api.starts_with("https://")
    {
        bail!("API server must use http:// or https://");
    }
    Ok(())
}

#[derive(Deserialize)]
struct LegacyAdditionalServer {
    host: String,
    #[serde(default)]
    relay: String,
    #[serde(default)]
    key: String,
    #[serde(default = "enabled_by_default")]
    enabled: bool,
}

fn migrate_legacy_profiles(
    options: &HashMap<String, String>,
    profiles: &mut Vec<ServerProfile>,
) -> ResultType<bool> {
    if !option(options, keys::OPTION_SERVER_PROFILES)
        .trim()
        .is_empty()
    {
        return Ok(false);
    }

    let current = ServerProfile::from_options(
        if option(options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER).is_empty() {
            "Default server".to_owned()
        } else {
            option(options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER)
        },
        options,
    );
    add_unique(profiles, current);

    let legacy = option(options, keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS);
    let servers = if legacy.trim().is_empty() {
        Vec::new()
    } else {
        serde_json::from_str::<Vec<LegacyAdditionalServer>>(&legacy).map_err(|error| {
            hbb_common::anyhow::anyhow!("Invalid additional-rendezvous-servers JSON: {error}")
        })?
    };
    for LegacyAdditionalServer {
        host,
        relay,
        key,
        enabled,
    } in servers
    {
        add_unique(
            profiles,
            ServerProfile {
                name: host.clone(),
                id_server: host,
                relay,
                api: String::new(),
                key,
                enabled,
            },
        );
    }
    Ok(true)
}

fn enable_profile(profiles: &mut Vec<ServerProfile>, profile: ServerProfile) {
    if let Some(existing) = profiles
        .iter_mut()
        .find(|existing| existing.same_config(&profile))
    {
        existing.enabled = true;
    } else {
        profiles.push(profile);
    }
}

fn default_primary_hosts(options: &HashMap<String, String>) -> ResultType<Vec<String>> {
    let mut hosts: Vec<_> = RENDEZVOUS_SERVERS
        .iter()
        .map(|host| (*host).to_owned())
        .collect();
    hosts.extend(
        option(options, "rendezvous-servers")
            .split(',')
            .filter(|host| host.contains('.'))
            .map(str::to_owned),
    );
    hosts.iter().map(|host| canonicalize_host(host)).collect()
}

fn effective_primary_hosts(options: &HashMap<String, String>) -> ResultType<Vec<String>> {
    let exe = EXE_RENDEZVOUS_SERVER
        .read()
        .map_err(|_| hbb_common::anyhow::anyhow!("Failed to read rendezvous server settings"))?
        .clone();
    if !exe.is_empty() {
        return Ok(vec![canonicalize_host(&exe)?]);
    }

    let custom = option(options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER);
    if !custom.trim().is_empty() {
        return Ok(vec![canonicalize_host(&custom)?]);
    }

    let production = PROD_RENDEZVOUS_SERVER
        .read()
        .map_err(|_| hbb_common::anyhow::anyhow!("Failed to read rendezvous server settings"))?
        .clone();
    if !production.is_empty() {
        return Ok(vec![canonicalize_host(&production)?]);
    }

    // Applying the default profile can clear a previous custom primary before Config is updated.
    if !Config::get_option(keys::OPTION_CUSTOM_RENDEZVOUS_SERVER)
        .trim()
        .is_empty()
    {
        // Include configured candidates even if an older config serial may ignore them.
        return default_primary_hosts(options);
    }

    Config::get_rendezvous_servers()
        .iter()
        .map(|host| canonicalize_host(host))
        .collect()
}

fn project_additional_servers(
    profiles: &[ServerProfile],
    options: &HashMap<String, String>,
) -> ResultType<String> {
    let primary_hosts: HashSet<_> = effective_primary_hosts(options)?.into_iter().collect();
    let active = ServerProfile::from_options("Current server".to_owned(), options);
    let mut hosts = Vec::new();
    let mut projected_by_host: HashMap<String, &ServerProfile> = HashMap::new();

    for profile in profiles
        .iter()
        .filter(|profile| !profile.id_server.trim().is_empty())
    {
        let host = canonicalize_host(&profile.id_server)?;
        if primary_hosts.contains(&host) {
            if profile.enabled && !active.same_config(profile) {
                bail!("Server profile duplicates the active server host: {host}");
            }
            continue;
        }

        if let Some(existing) = projected_by_host.get_mut(&host) {
            if existing.enabled && profile.enabled && !existing.same_config(profile) {
                bail!("Duplicate enabled server profile host: {host}");
            }
            if !existing.enabled && profile.enabled {
                *existing = profile;
            }
        } else {
            hosts.push(host.clone());
            projected_by_host.insert(host, profile);
        }
    }

    let projected: Vec<_> = hosts
        .into_iter()
        .filter_map(|host| {
            projected_by_host.get(&host).map(|profile| {
                serde_json::json!({
                    "host": host,
                    "relay": profile.relay,
                    "key": profile.key,
                    "enabled": profile.enabled,
                })
            })
        })
        .collect();

    let raw = serde_json::to_string(&projected)?;
    canonicalize_additional_servers_with_primary_hosts(
        &raw,
        &primary_hosts.into_iter().collect::<Vec<_>>(),
    )
    .with_context(|| "Invalid enabled server profile configuration")
}

fn prepare_profile_projection(
    profiles: &[ServerProfile],
    options: &mut HashMap<String, String>,
) -> ResultType<()> {
    let projected = project_additional_servers(profiles, options)?;
    options.insert(
        keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS.to_owned(),
        projected,
    );
    Ok(())
}

pub(crate) fn sync_runtime_options() -> ResultType<bool> {
    let mut options = Config::get_options();
    let raw_profiles = option(&options, keys::OPTION_SERVER_PROFILES);
    if raw_profiles.trim().is_empty() {
        return Ok(false);
    }

    let previous = option(&options, keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS);
    let profiles = serde_json::from_str::<Vec<ServerProfile>>(&raw_profiles)?;
    for profile in &profiles {
        validate_profile(profile)?;
    }
    prepare_profile_projection(&profiles, &mut options)?;

    if previous == option(&options, keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS) {
        return Ok(false);
    }
    crate::trusted_devices::config::set_options(options)?;
    Ok(true)
}

fn management_allowed() -> ResultType<()> {
    if hbb_common::config::is_disable_settings()
        || crate::get_builtin_option(keys::OPTION_HIDE_SERVER_SETTINGS) == "Y"
        || crate::get_builtin_option(keys::OPTION_HIDE_NETWORK_SETTINGS) == "Y"
        || [
            keys::OPTION_SERVER_PROFILES,
            keys::OPTION_CUSTOM_RENDEZVOUS_SERVER,
            keys::OPTION_RELAY_SERVER,
            keys::OPTION_API_SERVER,
            keys::OPTION_KEY,
            keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS,
        ]
        .iter()
        .any(|key| crate::ui_interface::is_option_fixed(key))
    {
        bail!("Server profile settings are disabled by your administrator");
    }
    Ok(())
}

pub(crate) fn prepare_options(
    command: &str,
    value: &str,
    mut options: HashMap<String, String>,
) -> ResultType<HashMap<String, String>> {
    management_allowed()?;

    let applying = command == keys::OPTION_APPLY_SERVER_PROFILE;
    if !applying && command != keys::OPTION_SERVER_PROFILES {
        bail!("Unsupported server profile command");
    }

    let mut profiles = if applying {
        let saved = option(&options, keys::OPTION_SERVER_PROFILES);
        if saved.trim().is_empty() {
            Vec::new()
        } else {
            serde_json::from_str::<Vec<ServerProfile>>(&saved)?
        }
    } else {
        serde_json::from_str::<Vec<ServerProfile>>(value)?
    };
    migrate_legacy_profiles(&options, &mut profiles)?;

    if applying {
        let current = ServerProfile::from_options(
            if option(&options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER).is_empty() {
                "Default server".to_owned()
            } else {
                option(&options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER)
            },
            &options,
        );
        enable_profile(&mut profiles, current);

        let profile: ServerProfile = serde_json::from_str(value)?;
        validate_profile(&profile)?;
        let mut profile = profile;
        profile.enabled = true;
        enable_profile(&mut profiles, profile.clone());
        for (key, field) in [
            (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER, profile.id_server),
            (keys::OPTION_RELAY_SERVER, profile.relay),
            (keys::OPTION_API_SERVER, profile.api),
            (keys::OPTION_KEY, profile.key),
        ] {
            options.insert(key.to_owned(), field);
        }
    }

    for profile in &profiles {
        validate_profile(profile)?;
    }
    prepare_profile_projection(&profiles, &mut options)?;
    options.insert(
        keys::OPTION_SERVER_PROFILES.to_owned(),
        serde_json::to_string(&profiles)?,
    );
    Ok(options)
}

pub(crate) fn server_settings_changed(
    old: &HashMap<String, String>,
    new: &HashMap<String, String>,
) -> bool {
    [
        keys::OPTION_CUSTOM_RENDEZVOUS_SERVER,
        keys::OPTION_RELAY_SERVER,
        keys::OPTION_API_SERVER,
        keys::OPTION_KEY,
    ]
    .iter()
    .any(|key| option(old, key) != option(new, key))
}

#[cfg(test)]
mod tests {
    use super::{migrate_legacy_profiles, prepare_options, ServerProfile};
    use base::config::keys;
    use std::collections::HashMap;

    #[test]
    fn migration_deduplicates_full_config_and_keeps_distinct_keys() {
        let mut options = HashMap::from([
            (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(), "main.example:21116".to_owned()),
            (keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS.to_owned(), r#"[{"host":"edge.example:21116","key":"key-a"},{"host":"edge.example:21116","key":"key-b","enabled":false}]"#.to_owned()),
        ]);
        let mut profiles = vec![ServerProfile {
            name: "Existing label".to_owned(),
            id_server: "main.example:21116".to_owned(),
            relay: String::new(),
            api: String::new(),
            key: String::new(),
            enabled: true,
        }];

        assert!(migrate_legacy_profiles(&options, &mut profiles).unwrap());
        assert_eq!(profiles.len(), 3);
        assert_eq!(profiles[0].name, "Existing label");
        assert_eq!(profiles[1].key, "key-a");
        assert_eq!(profiles[2].key, "key-b");
        assert!(!profiles[2].enabled);
        assert_eq!(profiles[1].id_server, profiles[2].id_server);
        options.insert(keys::OPTION_SERVER_PROFILES.to_owned(), "[]".to_owned());
        profiles.clear();
        assert!(!migrate_legacy_profiles(&options, &mut profiles).unwrap());
        assert!(profiles.is_empty());
        options.insert(keys::OPTION_SERVER_PROFILES.to_owned(), String::new());
        assert!(migrate_legacy_profiles(&options, &mut profiles).unwrap());
        assert_eq!(profiles.len(), 3);
    }

    #[test]
    fn saving_profiles_preserves_current_server_options() {
        let options = HashMap::from([
            (
                keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(),
                "id.example:21116".to_owned(),
            ),
            (
                keys::OPTION_RELAY_SERVER.to_owned(),
                "relay.example:21117".to_owned(),
            ),
            (
                keys::OPTION_API_SERVER.to_owned(),
                "https://api.example".to_owned(),
            ),
            (keys::OPTION_KEY.to_owned(), "public-key".to_owned()),
            (keys::OPTION_SERVER_PROFILES.to_owned(), "[]".to_owned()),
        ]);

        let updated = prepare_options(keys::OPTION_SERVER_PROFILES, "[]", options).unwrap();

        assert_eq!(
            updated.get(keys::OPTION_CUSTOM_RENDEZVOUS_SERVER).unwrap(),
            "id.example:21116"
        );
        assert_eq!(
            updated.get(keys::OPTION_RELAY_SERVER).unwrap(),
            "relay.example:21117"
        );
        assert_eq!(
            updated.get(keys::OPTION_API_SERVER).unwrap(),
            "https://api.example"
        );
        assert_eq!(updated.get(keys::OPTION_KEY).unwrap(), "public-key");
    }

    #[test]
    fn applying_profile_persists_empty_fields_and_unrelated_options() {
        let options = HashMap::from([
            (
                keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(),
                "old.example:21116".to_owned(),
            ),
            (
                keys::OPTION_RELAY_SERVER.to_owned(),
                "old-relay.example:21117".to_owned(),
            ),
            (
                keys::OPTION_API_SERVER.to_owned(),
                "https://old.example".to_owned(),
            ),
            (keys::OPTION_KEY.to_owned(), String::new()),
            (keys::OPTION_SERVER_PROFILES.to_owned(), "[]".to_owned()),
            ("unrelated-option".to_owned(), "preserved".to_owned()),
        ]);

        let updated = prepare_options(
            keys::OPTION_APPLY_SERVER_PROFILE,
            r#"{"name":"Empty server","host":"","relay":"","api":"","key":""}"#,
            options,
        )
        .unwrap();

        for key in [
            keys::OPTION_CUSTOM_RENDEZVOUS_SERVER,
            keys::OPTION_RELAY_SERVER,
            keys::OPTION_API_SERVER,
            keys::OPTION_KEY,
        ] {
            assert_eq!(updated.get(key).unwrap(), "");
        }
        assert_eq!(updated.get("unrelated-option").unwrap(), "preserved");
    }

    #[test]
    fn projection_keeps_enabled_servers_and_disabled_entries() {
        let options = HashMap::from([(
            keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(),
            "main.example:21116".to_owned(),
        )]);
        let profiles = vec![
            ServerProfile {
                name: "one".to_owned(),
                id_server: "edge-one.example".to_owned(),
                relay: String::new(),
                api: String::new(),
                key: String::new(),
                enabled: true,
            },
            ServerProfile {
                name: "two".to_owned(),
                id_server: "edge-two.example".to_owned(),
                relay: String::new(),
                api: String::new(),
                key: String::new(),
                enabled: false,
            },
        ];

        let projected = super::project_additional_servers(&profiles, &options).unwrap();
        let projected = serde_json::from_str::<Vec<serde_json::Value>>(&projected).unwrap();

        assert_eq!(projected.len(), 2);
        assert_eq!(projected[0]["host"], "edge-one.example:21116");
        assert_eq!(projected[0]["enabled"], true);
        assert_eq!(projected[1]["host"], "edge-two.example:21116");
        assert_eq!(projected[1]["enabled"], false);
    }

    #[test]
    fn applying_profile_preserves_previous_primary_as_additional() {
        let options = HashMap::from([
            (
                keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(),
                "old.example:21116".to_owned(),
            ),
            (keys::OPTION_SERVER_PROFILES.to_owned(), "[]".to_owned()),
        ]);

        let updated = prepare_options(
            keys::OPTION_APPLY_SERVER_PROFILE,
            r#"{"name":"New server","host":"new.example:21116","relay":"","api":"","key":""}"#,
            options,
        )
        .unwrap();
        let additional = updated
            .get(keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS)
            .unwrap();
        let additional = serde_json::from_str::<Vec<serde_json::Value>>(additional).unwrap();

        assert_eq!(additional.len(), 1);
        assert_eq!(additional[0]["host"], "old.example:21116");
        assert_eq!(additional[0]["enabled"], true);
    }

    #[test]
    fn projection_rejects_two_enabled_profiles_for_one_host() {
        let options = HashMap::from([(
            keys::OPTION_CUSTOM_RENDEZVOUS_SERVER.to_owned(),
            "main.example:21116".to_owned(),
        )]);
        let profiles = vec![
            ServerProfile {
                name: "first".to_owned(),
                id_server: "edge.example:21116".to_owned(),
                relay: String::new(),
                api: String::new(),
                key: String::new(),
                enabled: true,
            },
            ServerProfile {
                name: "second".to_owned(),
                id_server: "EDGE.EXAMPLE".to_owned(),
                relay: "relay.example:21117".to_owned(),
                api: String::new(),
                key: String::new(),
                enabled: true,
            },
        ];

        assert!(super::project_additional_servers(&profiles, &options).is_err());
    }

    #[test]
    fn default_primary_candidates_include_configured_rendezvous_servers() {
        let options = HashMap::from([(
            "rendezvous-servers".to_owned(),
            "edge.example:21116, another.example".to_owned(),
        )]);

        let hosts = super::default_primary_hosts(&options).unwrap();

        assert!(hosts.contains(&"edge.example:21116".to_owned()));
        assert!(hosts.contains(&"another.example:21116".to_owned()));
    }
}
