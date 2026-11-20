use base::config::{
    additional_servers::{canonicalize_host, parse_additional_servers_with_primary_hosts},
    keys,
};
use hbb_common::{anyhow::bail, ResultType};
use serde_derive::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub(crate) struct ServerProfile {
    pub name: String,
    #[serde(rename = "host")]
    pub id_server: String,
    pub relay: String,
    pub api: String,
    pub key: String,
}

impl ServerProfile {
    fn from_options(name: String, options: &HashMap<String, String>) -> Self {
        Self {
            name,
            id_server: option(options, keys::OPTION_CUSTOM_RENDEZVOUS_SERVER),
            relay: option(options, keys::OPTION_RELAY_SERVER),
            api: option(options, keys::OPTION_API_SERVER),
            key: option(options, keys::OPTION_KEY),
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
    if !profiles
        .iter()
        .any(|existing| existing.same_config(&profile))
    {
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
    for LegacyAdditionalServer { host, relay, key } in servers {
        add_unique(
            profiles,
            ServerProfile {
                name: host.clone(),
                id_server: host,
                relay,
                api: String::new(),
                key,
            },
        );
    }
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
        let profiles = serde_json::from_str::<Vec<ServerProfile>>(value)?;
        for profile in &profiles {
            validate_profile(profile)?;
        }
        profiles
    };
    let migrated = migrate_legacy_profiles(&options, &mut profiles)?;

    if applying {
        let profile: ServerProfile = serde_json::from_str(value)?;
        validate_profile(&profile)?;
        add_unique(&mut profiles, profile.clone());
        for (key, field) in [
            (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER, profile.id_server),
            (keys::OPTION_RELAY_SERVER, profile.relay),
            (keys::OPTION_API_SERVER, profile.api),
            (keys::OPTION_KEY, profile.key),
        ] {
            options.insert(key.to_owned(), field);
        }
    }

    options.insert(
        keys::OPTION_SERVER_PROFILES.to_owned(),
        serde_json::to_string(&profiles)?,
    );
    if migrated {
        options.insert(
            keys::OPTION_ADDITIONAL_RENDEZVOUS_SERVERS.to_owned(),
            "[]".to_owned(),
        );
    }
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
        }];

        assert!(migrate_legacy_profiles(&options, &mut profiles).unwrap());
        assert_eq!(profiles.len(), 3);
        assert_eq!(profiles[0].name, "Existing label");
        assert_eq!(profiles[1].key, "key-a");
        assert_eq!(profiles[2].key, "key-b");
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
            (keys::OPTION_KEY.to_owned(), "old-key".to_owned()),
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
}
