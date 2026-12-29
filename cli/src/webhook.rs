//! `mdk webhook`: register the relay endpoint's URL in the Moyasar sandbox account.

use crate::moyasar::{self, DEFAULT_EVENTS};
use crate::relay;
use anyhow::{Result, bail};
use std::time::{Duration, Instant};

pub fn is_public_https(url: &str) -> bool {
    url.starts_with("https://") && !url.contains("://localhost") && !url.contains("://127.0.0.1")
}

pub async fn setup() -> Result<()> {
    let relay = relay::Client::from_saved_config()?;
    let info = relay.endpoint().await?;
    if !is_public_https(&info.webhook_url) {
        bail!(
            "Moyasar can only reach a public HTTPS URL, and {} is not one. Deploy the relay first (see the README).",
            info.webhook_url
        );
    }

    let moyasar = moyasar::Client::new()?;
    if let Some(hook) = moyasar
        .list_webhooks()
        .await?
        .into_iter()
        .find(|h| h.url == info.webhook_url)
    {
        println!("Already registered: webhook {} -> {}", hook.id, hook.url);
        return Ok(());
    }

    let hook = moyasar
        .create_webhook(&info.webhook_url, &info.shared_secret, DEFAULT_EVENTS)
        .await?;
    println!("Registered webhook {} -> {}", hook.id, hook.url);

    // Moyasar may hold a new webhook until its 6-digit code comes back (valid 30 minutes).
    // The code arrives at the relay as a webhook_verification event, so the CLI can finish it.
    if hook.verified == Some(false) {
        println!("Moyasar asks to verify this webhook. Waiting for the code to reach the relay...");
        let code = wait_for_verification_code(&relay, &hook.id).await?;
        let verified = moyasar.verify_webhook(&hook.id, &code).await?;
        println!("Verified: {}", verified.verified == Some(true));
    }
    Ok(())
}

async fn wait_for_verification_code(relay: &relay::Client, webhook_id: &str) -> Result<String> {
    let deadline = Instant::now() + Duration::from_secs(90);
    while Instant::now() < deadline {
        for event in relay.events(20).await? {
            if event.webhook_id.as_deref() == Some(webhook_id)
                && let Some(code) = event.verification_code
            {
                return Ok(code);
            }
        }
        tokio::time::sleep(Duration::from_secs(3)).await;
    }
    bail!(
        "no verification code reached the relay within 90 s; check that the relay is reachable, then run `mdk webhook setup` again"
    )
}

pub async fn list() -> Result<()> {
    let hooks = moyasar::Client::new()?.list_webhooks().await?;
    if hooks.is_empty() {
        println!("No webhooks in this Moyasar sandbox account.");
        return Ok(());
    }
    println!("{:<38} {:<9} {:<7} URL", "ID", "VERIFIED", "EVENTS");
    for hook in hooks {
        let verified = match hook.verified {
            Some(true) => "yes",
            Some(false) => "no",
            None => "-",
        };
        println!(
            "{:<38} {:<9} {:<7} {}",
            hook.id,
            verified,
            hook.events.len(),
            hook.url
        );
    }
    Ok(())
}

pub async fn delete(id: &str) -> Result<()> {
    moyasar::Client::new()?.delete_webhook(id).await?;
    println!("Deleted webhook {id}.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_public_https_urls_can_receive_moyasar_webhooks() {
        assert!(is_public_https("https://relay.example.com/hooks/abc"));
        assert!(!is_public_https("http://relay.example.com/hooks/abc"));
        assert!(!is_public_https("https://localhost:3000/hooks/abc"));
        assert!(!is_public_https("http://127.0.0.1:3000/hooks/abc"));
    }
}
