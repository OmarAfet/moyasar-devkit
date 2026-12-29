//! Moyasar API keys for `mdk webhook` and `mdk trigger`, from the environment or ./.env.
//!
//! Only sandbox keys are accepted (sk_test_..., pk_test_...). A live key is refused, so the
//! tool can never create a real payment or touch a production webhook.

use anyhow::{Result, bail};

pub const SECRET_VAR: &str = "MOYASAR_SECRET_KEY";
pub const PUBLISHABLE_VAR: &str = "MOYASAR_PUBLISHABLE_KEY";

/// Reads KEY=VALUE lines; ignores blank lines and comments; strips matching quotes.
pub fn parse_env_file(content: &str, key: &str) -> Option<String> {
    content.lines().find_map(|line| {
        let line = line.trim();
        if line.starts_with('#') {
            return None;
        }
        let (name, value) = line.split_once('=')?;
        if name.trim() != key {
            return None;
        }
        let value = value.trim().trim_matches('"').trim_matches('\'');
        (!value.is_empty()).then(|| value.to_string())
    })
}

fn lookup(key: &str) -> Option<String> {
    std::env::var(key)
        .ok()
        .filter(|v| !v.is_empty())
        .or_else(|| {
            std::fs::read_to_string(".env")
                .ok()
                .and_then(|content| parse_env_file(&content, key))
        })
}

pub fn check_sandbox(key: &str, value: &str, prefix: &str) -> Result<()> {
    if value.starts_with(prefix) {
        return Ok(());
    }
    if value.contains("_live_") {
        bail!("{key} is a LIVE key; mdk works with sandbox keys only ({prefix}...)");
    }
    bail!("{key} must be a sandbox key that starts with {prefix}");
}

pub fn secret_key() -> Result<String> {
    let Some(value) = lookup(SECRET_VAR) else {
        bail!("set {SECRET_VAR} (a sk_test_ key) in the environment or in ./.env");
    };
    check_sandbox(SECRET_VAR, &value, "sk_test_")?;
    Ok(value)
}

pub fn publishable_key() -> Result<String> {
    let Some(value) = lookup(PUBLISHABLE_VAR) else {
        bail!("set {PUBLISHABLE_VAR} (a pk_test_ key) in the environment or in ./.env");
    };
    check_sandbox(PUBLISHABLE_VAR, &value, "pk_test_")?;
    Ok(value)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_values_from_an_env_file() {
        let content = "# comment\nMOYASAR_SECRET_KEY=\"sk_test_abc\"\nOTHER=1\nEMPTY=\n";
        assert_eq!(
            parse_env_file(content, "MOYASAR_SECRET_KEY").as_deref(),
            Some("sk_test_abc")
        );
        assert_eq!(parse_env_file(content, "EMPTY"), None);
        assert_eq!(parse_env_file(content, "MISSING"), None);
    }

    #[test]
    fn refuses_live_and_unknown_keys() {
        assert!(check_sandbox("K", "sk_test_abc", "sk_test_").is_ok());
        let live = check_sandbox("K", "sk_live_abc", "sk_test_")
            .unwrap_err()
            .to_string();
        assert!(live.contains("LIVE"));
        assert!(check_sandbox("K", "abc", "sk_test_").is_err());
    }
}
