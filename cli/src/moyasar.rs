//! A small client for the Moyasar API (https://api.moyasar.com/v1).
//! Auth is HTTP Basic: the secret key is the username and the password is empty.
//! Endpoints and fields follow docs.moyasar.com (checked 2026-12-30).

use crate::keys;
use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::{Value, json};

pub const BASE_URL: &str = "https://api.moyasar.com/v1";

/// Events a new webhook subscribes to (from GET /v1/webhooks/available_events).
pub const DEFAULT_EVENTS: &[&str] = &[
    "payment_paid",
    "payment_failed",
    "payment_refunded",
    "payment_voided",
    "payment_authorized",
    "payment_captured",
    "payment_verified",
    "payment_abandoned",
];

#[derive(Debug, Deserialize)]
pub struct Webhook {
    pub id: String,
    pub url: String,
    #[serde(default)]
    pub events: Vec<String>,
    pub verified: Option<bool>,
}

#[derive(Debug, Deserialize)]
struct WebhookList {
    webhooks: Vec<Webhook>,
}

#[derive(Debug, Deserialize)]
pub struct Attempt {
    pub webhook_id: String,
    pub event_type: String,
    pub result: String,
    pub message: Option<String>,
    pub response_code: Option<u16>,
    pub created_at: String,
}

#[derive(Debug, Deserialize)]
struct AttemptList {
    webhook_attempts: Vec<Attempt>,
}

#[derive(Debug, Deserialize)]
pub struct Payment {
    pub id: String,
    pub status: String,
    pub source: Option<Source>,
}

#[derive(Debug, Deserialize)]
pub struct Source {
    pub transaction_url: Option<String>,
    pub message: Option<String>,
}

pub struct Client {
    http: reqwest::Client,
    base: String,
}

impl Client {
    pub fn new() -> Result<Self> {
        Ok(Self {
            http: crate::relay::http_client()?,
            base: BASE_URL.to_string(),
        })
    }

    fn url(&self, path: &str) -> String {
        format!("{}{path}", self.base)
    }

    fn with_secret(&self, request: reqwest::RequestBuilder) -> Result<reqwest::RequestBuilder> {
        Ok(request.basic_auth(keys::secret_key()?, Some("")))
    }

    async fn send(&self, request: reqwest::RequestBuilder) -> Result<Value> {
        let response = request
            .send()
            .await
            .context("could not reach api.moyasar.com")?;
        let status = response.status();
        let body: Value = response.json().await.unwrap_or(Value::Null);
        if status.is_success() {
            return Ok(body);
        }
        let message = body
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("no message");
        let kind = body.get("type").and_then(Value::as_str).unwrap_or("error");
        bail!(
            "Moyasar answered HTTP {}: {message} ({kind})",
            status.as_u16()
        )
    }

    pub async fn list_webhooks(&self) -> Result<Vec<Webhook>> {
        let body = self
            .send(self.with_secret(self.http.get(self.url("/webhooks")))?)
            .await?;
        Ok(serde_json::from_value::<WebhookList>(body)?.webhooks)
    }

    pub async fn create_webhook(
        &self,
        url: &str,
        shared_secret: &str,
        events: &[&str],
    ) -> Result<Webhook> {
        let payload = json!({ "http_method": "post", "url": url, "shared_secret": shared_secret, "events": events });
        let body = self
            .send(self.with_secret(self.http.post(self.url("/webhooks")).json(&payload))?)
            .await?;
        Ok(serde_json::from_value(body)?)
    }

    pub async fn verify_webhook(&self, id: &str, code: &str) -> Result<Webhook> {
        let request = self
            .http
            .post(self.url(&format!("/webhooks/{id}/verify")))
            .json(&json!({ "code": code }));
        Ok(serde_json::from_value(
            self.send(self.with_secret(request)?).await?,
        )?)
    }

    pub async fn delete_webhook(&self, id: &str) -> Result<()> {
        self.send(self.with_secret(self.http.delete(self.url(&format!("/webhooks/{id}"))))?)
            .await?;
        Ok(())
    }

    pub async fn attempts(&self) -> Result<Vec<Attempt>> {
        let body = self
            .send(self.with_secret(self.http.get(self.url("/webhooks/attempts")))?)
            .await?;
        Ok(serde_json::from_value::<AttemptList>(body)?.webhook_attempts)
    }

    /// Starts an STC Pay payment. Like a browser checkout, it uses the publishable key.
    pub async fn create_stcpay_payment(
        &self,
        amount: u64,
        description: &str,
        mobile: &str,
    ) -> Result<Payment> {
        let payload = json!({
            "publishable_api_key": keys::publishable_key()?,
            "amount": amount,
            "currency": "SAR",
            "description": description,
            "source": { "type": "stcpay", "mobile": mobile },
        });
        Ok(serde_json::from_value(
            self.send(self.http.post(self.url("/payments")).json(&payload))
                .await?,
        )?)
    }

    /// Completes an STC Pay payment with the OTP. Only Moyasar URLs are followed.
    pub async fn submit_stcpay_otp(&self, transaction_url: &str, otp: &str) -> Result<Payment> {
        if !transaction_url.starts_with("https://api.moyasar.com/") {
            bail!("unexpected transaction_url host; refusing to send the OTP there");
        }
        let request = self
            .http
            .post(transaction_url)
            .json(&json!({ "otp_value": otp }));
        Ok(serde_json::from_value(self.send(request).await?)?)
    }

    pub async fn refund(&self, payment_id: &str) -> Result<Payment> {
        let request = self
            .http
            .post(self.url(&format!("/payments/{payment_id}/refund")))
            .json(&json!({}));
        Ok(serde_json::from_value(
            self.send(self.with_secret(request)?).await?,
        )?)
    }
}
