//! `mdk doctor`: checks each link a sandbox webhook needs, and says how to fix a broken one.
//! Exit code 1 if any check fails.

use crate::moyasar::{self, Attempt};
use crate::{config, keys, relay, webhook};
use anyhow::{Result, bail};

#[derive(Default)]
struct Report {
    failures: usize,
}

impl Report {
    fn pass(&mut self, text: &str) {
        println!("PASS  {text}");
    }

    fn warn(&mut self, text: &str, fix: &str) {
        println!("WARN  {text}\n      fix: {fix}");
    }

    fn fail(&mut self, text: &str, fix: &str) {
        self.failures += 1;
        println!("FAIL  {text}\n      fix: {fix}");
    }
}

pub async fn run() -> Result<()> {
    let mut report = Report::default();

    let secret_ok = match keys::secret_key() {
        Ok(_) => {
            report.pass("Moyasar secret key found, and it is a sandbox key");
            true
        }
        Err(err) => {
            report.fail(
                &err.to_string(),
                "put MOYASAR_SECRET_KEY=sk_test_... in ./.env or the environment",
            );
            false
        }
    };
    match keys::publishable_key() {
        Ok(_) => report.pass("Moyasar publishable key found, and it is a sandbox key"),
        Err(err) => report.warn(
            &err.to_string(),
            "`mdk trigger` needs MOYASAR_PUBLISHABLE_KEY=pk_test_...",
        ),
    }

    let info = match config::load() {
        Err(err) => {
            report.fail(
                &format!("{err:#}"),
                "run `mdk login --relay <URL> --token <CLI token>`",
            );
            None
        }
        Ok(cfg) => match relay::Client::new(&cfg)?.endpoint().await {
            Ok(info) => {
                report.pass(&format!(
                    "relay {} accepts the CLI token (endpoint \"{}\")",
                    cfg.relay_url, info.name
                ));
                Some(info)
            }
            Err(err) => {
                report.fail(
                    &format!("{err:#}"),
                    "check the relay URL and token, then run `mdk login` again",
                );
                None
            }
        },
    };

    if let Some(info) = &info {
        if webhook::is_public_https(&info.webhook_url) {
            report.pass(&format!(
                "webhook URL is public HTTPS: {}",
                info.webhook_url
            ));
        } else {
            report.fail(
                &format!("Moyasar cannot reach {}", info.webhook_url),
                "deploy the relay to a public HTTPS host (see the README)",
            );
        }
    }

    if let (true, Some(info)) = (secret_ok, &info) {
        let moyasar = moyasar::Client::new()?;
        match moyasar.list_webhooks().await {
            Err(err) => report.fail(&format!("{err:#}"), "check the secret key"),
            Ok(hooks) => match hooks.iter().find(|hook| hook.url == info.webhook_url) {
                None => report.fail(
                    "no Moyasar webhook points at the relay URL",
                    "run `mdk webhook setup`",
                ),
                Some(hook) => {
                    report.pass(&format!("Moyasar webhook {} points at the relay", hook.id));
                    if hook.verified == Some(false) {
                        report.fail(
                            "the webhook is not verified, so it receives no events",
                            "run `mdk webhook setup` again",
                        );
                    }
                    if !hook.events.iter().any(|event| event == "payment_paid") {
                        report.warn(
                            "the webhook does not subscribe to payment_paid",
                            "delete it and run `mdk webhook setup`",
                        );
                    }
                    match moyasar.attempts().await {
                        Ok(attempts) => check_attempts(&mut report, &hook.id, &attempts),
                        Err(err) => report.warn(
                            &format!("could not read delivery attempts: {err:#}"),
                            "try again later",
                        ),
                    }
                }
            },
        }
    }

    println!("\nBefore going live, also read Moyasar's go-live checklist:");
    println!("https://docs.moyasar.com/docs/getting-started/go-live-checklist");
    if report.failures > 0 {
        bail!("{} check(s) failed", report.failures);
    }
    Ok(())
}

/// Moyasar logs every delivery attempt with a result ("success", "dns_error", ...).
fn check_attempts(report: &mut Report, webhook_id: &str, attempts: &[Attempt]) {
    let mine: Vec<&Attempt> = attempts
        .iter()
        .filter(|a| a.webhook_id == webhook_id)
        .collect();
    if mine.is_empty() {
        report.warn(
            "Moyasar has not tried to deliver an event yet",
            "run `mdk trigger payment_paid`",
        );
        return;
    }
    let failed: Vec<&&Attempt> = mine.iter().filter(|a| a.result != "success").collect();
    if failed.is_empty() {
        report.pass(&format!(
            "all {} recent delivery attempts succeeded",
            mine.len()
        ));
        return;
    }
    let latest = failed[0];
    report.fail(
        &format!(
            "{} of {} recent delivery attempts failed; latest: {} {} ({}) at {}",
            failed.len(),
            mine.len(),
            latest.event_type,
            latest.result,
            latest.message.as_deref().unwrap_or("-"),
            latest.created_at
        ),
        match latest.result.as_str() {
            "dns_error" => "the relay's hostname does not resolve; check its DNS",
            _ if latest.response_code == Some(401) => {
                "the relay rejected the secret; delete the webhook and run `mdk webhook setup`"
            }
            _ => "check that the relay is up: curl <relay>/up",
        },
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn attempt(webhook_id: &str, result: &str) -> Attempt {
        Attempt {
            webhook_id: webhook_id.into(),
            event_type: "payment_paid".into(),
            result: result.into(),
            message: None,
            response_code: None,
            created_at: "2026-12-30T00:00:00Z".into(),
        }
    }

    #[test]
    fn counts_only_failed_attempts_of_the_relay_webhook() {
        let attempts = vec![
            attempt("hook_1", "dns_error"),
            attempt("hook_1", "success"),
            attempt("other", "dns_error"),
        ];
        let mut report = Report::default();
        check_attempts(&mut report, "hook_1", &attempts);
        assert_eq!(report.failures, 1);

        let mut clean = Report::default();
        check_attempts(&mut clean, "hook_1", &[attempt("hook_1", "success")]);
        assert_eq!(clean.failures, 0);
    }
}
