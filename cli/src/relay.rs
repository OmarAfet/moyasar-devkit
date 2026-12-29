//! Client for the relay's JSON API (Bearer CLI token).

use crate::config::{self, Config};
use anyhow::{Context, Result, bail};
use serde::Deserialize;
use std::time::Duration;

#[derive(Debug, Deserialize)]
pub struct EndpointInfo {
    pub name: String,
    pub webhook_url: String,
    pub shared_secret: String,
    pub events_count: u64,
}

#[derive(Debug, Deserialize)]
struct EventsPage {
    events: Vec<EventSummary>,
}

#[derive(Debug, Deserialize)]
pub struct EventSummary {
    pub id: i64,
    pub event_type: String,
    pub payment_id: Option<String>,
    pub payment_status: Option<String>,
    pub verification_code: Option<String>,
    pub webhook_id: Option<String>,
    pub received_at: String,
    pub last_delivery: Option<DeliverySummary>,
}

#[derive(Debug, Deserialize)]
pub struct DeliverySummary {
    pub status_code: Option<u16>,
    pub duration_ms: Option<u64>,
    pub error: Option<String>,
}

pub struct Client {
    http: reqwest::Client,
    base: String,
    token: String,
}

pub fn http_client() -> Result<reqwest::Client> {
    Ok(reqwest::Client::builder()
        .user_agent(concat!("mdk/", env!("CARGO_PKG_VERSION")))
        .timeout(Duration::from_secs(30))
        .build()?)
}

impl Client {
    pub fn new(config: &Config) -> Result<Self> {
        Ok(Self {
            http: http_client()?,
            base: config.relay_url.clone(),
            token: config.cli_token.clone(),
        })
    }

    pub fn from_saved_config() -> Result<Self> {
        Self::new(&config::load()?)
    }

    async fn get<T: serde::de::DeserializeOwned>(&self, path: &str) -> Result<T> {
        let response = self
            .http
            .get(format!("{}{path}", self.base))
            .bearer_auth(&self.token)
            .send()
            .await
            .with_context(|| format!("could not reach the relay at {}", self.base))?;
        check(response)
            .await?
            .json()
            .await
            .context("the relay sent an unexpected response")
    }

    pub async fn endpoint(&self) -> Result<EndpointInfo> {
        self.get("/api/v1/endpoint").await
    }

    pub async fn events(&self, limit: u32) -> Result<Vec<EventSummary>> {
        Ok(self
            .get::<EventsPage>(&format!("/api/v1/events?limit={limit}"))
            .await?
            .events)
    }

    pub async fn replay(&self, event_id: i64) -> Result<()> {
        let response = self
            .http
            .post(format!("{}/api/v1/events/{event_id}/replay", self.base))
            .bearer_auth(&self.token)
            .send()
            .await
            .context("could not reach the relay")?;
        check(response).await?;
        Ok(())
    }
}

async fn check(response: reqwest::Response) -> Result<reqwest::Response> {
    match response.status().as_u16() {
        200..=299 => Ok(response),
        401 => bail!("the relay rejected the CLI token; run `mdk login` again"),
        404 => bail!("not found on the relay"),
        code => bail!("the relay answered HTTP {code}"),
    }
}

pub async fn status() -> Result<()> {
    let client = Client::from_saved_config()?;
    let info = client.endpoint().await?;
    println!("Relay:       {}", client.base);
    println!("Endpoint:    {}", info.name);
    println!("Webhook URL: {}", info.webhook_url);
    println!("Events:      {}", info.events_count);
    Ok(())
}

pub async fn list_events(limit: u32) -> Result<()> {
    let events = Client::from_saved_config()?.events(limit).await?;
    if events.is_empty() {
        println!("No events yet. Try: mdk trigger payment_paid");
        return Ok(());
    }
    println!(
        "{:<8} {:<24} {:<26} {:<38} {:<10} FORWARDED",
        "ID", "RECEIVED (UTC)", "TYPE", "PAYMENT", "STATUS"
    );
    for event in events {
        let payment = match &event.verification_code {
            Some(code) => format!("verification code {code}"),
            None => event.payment_id.clone().unwrap_or_else(|| "-".into()),
        };
        println!(
            "{:<8} {:<24} {:<26} {:<38} {:<10} {}",
            event.id,
            event
                .received_at
                .get(..19)
                .unwrap_or(&event.received_at)
                .replace('T', " "),
            event.event_type,
            payment,
            event.payment_status.as_deref().unwrap_or("-"),
            describe_delivery(event.last_delivery.as_ref()),
        );
    }
    Ok(())
}

fn describe_delivery(delivery: Option<&DeliverySummary>) -> String {
    match delivery {
        None => "not yet".into(),
        Some(d) => match (d.status_code, &d.error) {
            (Some(code), _) => format!("{code} in {} ms", d.duration_ms.unwrap_or(0)),
            (None, Some(err)) => format!("failed: {err}"),
            (None, None) => "unknown".into(),
        },
    }
}

pub async fn replay(event_id: i64) -> Result<()> {
    Client::from_saved_config()?.replay(event_id).await?;
    println!("Event {event_id} sent again to connected CLIs.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn describes_deliveries() {
        assert_eq!(describe_delivery(None), "not yet");
        let ok = DeliverySummary {
            status_code: Some(200),
            duration_ms: Some(12),
            error: None,
        };
        assert_eq!(describe_delivery(Some(&ok)), "200 in 12 ms");
        let failed = DeliverySummary {
            status_code: None,
            duration_ms: Some(3),
            error: Some("connection refused".into()),
        };
        assert_eq!(
            describe_delivery(Some(&failed)),
            "failed: connection refused"
        );
    }
}
