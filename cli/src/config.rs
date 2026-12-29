//! Where the CLI keeps the relay URL and CLI token: ~/.config/moyasar-devkit/config.json,
//! readable only by the user (mode 600). MDK_CONFIG overrides the path (used by tests).

use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Config {
    pub relay_url: String,
    pub cli_token: String,
}

pub fn path() -> Result<PathBuf> {
    if let Ok(custom) = std::env::var("MDK_CONFIG") {
        return Ok(PathBuf::from(custom));
    }
    let home = std::env::var("HOME").context("HOME is not set")?;
    Ok(PathBuf::from(home).join(".config/moyasar-devkit/config.json"))
}

pub fn load() -> Result<Config> {
    let file = path()?;
    let raw = std::fs::read_to_string(&file).with_context(|| {
        format!(
            "no config at {}; run `mdk login --relay <URL> --token <CLI token>` first",
            file.display()
        )
    })?;
    serde_json::from_str(&raw).context("the config file is not valid JSON")
}

pub fn save(config: &Config) -> Result<PathBuf> {
    let file = path()?;
    if let Some(dir) = file.parent() {
        std::fs::create_dir_all(dir)?;
    }
    std::fs::write(&file, serde_json::to_string_pretty(config)?)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(file)
}

/// Accepts https:// (and http:// for a relay on localhost) and drops a trailing slash.
pub fn normalize_relay_url(input: &str) -> Result<String> {
    let url = input.trim().trim_end_matches('/');
    let is_local = url.starts_with("http://localhost") || url.starts_with("http://127.0.0.1");
    if !(url.starts_with("https://") || is_local) {
        bail!("the relay URL must start with https:// (http:// is allowed only for localhost)");
    }
    Ok(url.to_string())
}

pub async fn login(relay: &str, token: &str) -> Result<()> {
    let config = Config {
        relay_url: normalize_relay_url(relay)?,
        cli_token: token.trim().to_string(),
    };
    if !config.cli_token.starts_with("mdk_") {
        bail!("a CLI token starts with mdk_; create one in the relay dashboard");
    }
    let info = crate::relay::Client::new(&config)?
        .endpoint()
        .await
        .context("the relay did not accept this token")?;
    let file = save(&config)?;
    println!(
        "Logged in to {} as endpoint \"{}\".",
        config.relay_url, info.name
    );
    println!("Webhook URL: {}", info.webhook_url);
    println!("Config saved to {} (readable only by you).", file.display());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_accepts_https_and_local_http_only() {
        assert_eq!(
            normalize_relay_url("https://relay.example.com/").unwrap(),
            "https://relay.example.com"
        );
        assert_eq!(
            normalize_relay_url(" http://localhost:3000 ").unwrap(),
            "http://localhost:3000"
        );
        assert!(normalize_relay_url("http://relay.example.com").is_err());
        assert!(normalize_relay_url("relay.example.com").is_err());
    }

    #[test]
    fn save_and_load_round_trip_with_private_permissions() {
        let dir = std::env::temp_dir().join(format!("mdk-test-{}", std::process::id()));
        let file = dir.join("config.json");
        // SAFETY: tests in this module are the only code that reads MDK_CONFIG.
        unsafe { std::env::set_var("MDK_CONFIG", &file) };
        let config = Config {
            relay_url: "https://relay.example.com".into(),
            cli_token: "mdk_abc".into(),
        };

        save(&config).unwrap();
        assert_eq!(load().unwrap(), config);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&file).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
        }
        std::fs::remove_dir_all(dir).ok();
    }
}
