//! `mdk listen`: a small Action Cable client.
//!
//! The relay is a Rails app, so events arrive over Action Cable (JSON over a WebSocket):
//! connect with "Authorization: Bearer <CLI token>", wait for "welcome", subscribe to
//! ForwardChannel, then forward every event to the local app and report the result back
//! with the channel's "ack" action. Action Cable checks the Origin header, so it is set to the
//! relay's own URL.

use crate::config::{self, Config};
use anyhow::{Context, Result, bail};
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use serde_json::{Value, json};
use std::time::{Duration, Instant};
use tokio_tungstenite::tungstenite::{Message, client::IntoClientRequest, http::HeaderValue};

const IDENTIFIER: &str = r#"{"channel":"ForwardChannel"}"#;
/// Action Cable pings every 3 s; no ping for this long means the connection is dead.
const PING_TIMEOUT: Duration = Duration::from_secs(15);

pub fn cable_url(relay_url: &str) -> String {
    if let Some(rest) = relay_url.strip_prefix("https://") {
        format!("wss://{rest}/cable")
    } else if let Some(rest) = relay_url.strip_prefix("http://") {
        format!("ws://{rest}/cable")
    } else {
        format!("{relay_url}/cable")
    }
}

pub fn subscribe_command() -> String {
    json!({ "command": "subscribe", "identifier": IDENTIFIER }).to_string()
}

#[derive(Debug, PartialEq)]
pub struct Ack {
    pub event_id: i64,
    pub target_url: String,
    pub status_code: Option<u16>,
    pub duration_ms: u64,
    pub error: Option<String>,
}

/// Action Cable wants "data" as a JSON string inside the JSON message.
pub fn ack_command(ack: &Ack) -> String {
    let data = json!({
        "action": "ack",
        "event_id": ack.event_id,
        "target_url": ack.target_url,
        "status_code": ack.status_code,
        "duration_ms": ack.duration_ms,
        "error": ack.error,
    });
    json!({ "command": "message", "identifier": IDENTIFIER, "data": data.to_string() }).to_string()
}

#[derive(Debug, Deserialize, PartialEq)]
pub struct ForwardedEvent {
    pub event_id: i64,
    pub moyasar_event_id: String,
    pub event_type: String,
    pub received_at: String,
    pub body: Value,
}

#[derive(Debug, PartialEq)]
pub enum Incoming {
    Welcome,
    Ping,
    Confirmed,
    Rejected,
    Disconnect { reason: String, reconnect: bool },
    Event(ForwardedEvent),
    Other,
}

pub fn parse(text: &str) -> Incoming {
    let Ok(value) = serde_json::from_str::<Value>(text) else {
        return Incoming::Other;
    };
    match value.get("type").and_then(Value::as_str) {
        Some("welcome") => Incoming::Welcome,
        Some("ping") => Incoming::Ping,
        Some("confirm_subscription") => Incoming::Confirmed,
        Some("reject_subscription") => Incoming::Rejected,
        Some("disconnect") => Incoming::Disconnect {
            reason: value
                .get("reason")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string(),
            reconnect: value
                .get("reconnect")
                .and_then(Value::as_bool)
                .unwrap_or(true),
        },
        _ => match value.get("message") {
            Some(message) if message.get("type").and_then(Value::as_str) == Some("event") => {
                serde_json::from_value(message.clone())
                    .map(Incoming::Event)
                    .unwrap_or(Incoming::Other)
            }
            _ => Incoming::Other,
        },
    }
}

/// The body as printed on screen: the shared secret never goes to the terminal.
pub fn redacted(body: &Value) -> Value {
    let mut copy = body.clone();
    if let Some(object) = copy.as_object_mut()
        && object.contains_key("secret_token")
    {
        object.insert("secret_token".into(), Value::String("<redacted>".into()));
    }
    copy
}

enum SessionEnd {
    Interrupted,
    Unauthorized,
    Closed { was_ready: bool },
}

pub async fn listen(forward_to: &str, print_body: bool) -> Result<()> {
    if !(forward_to.starts_with("http://") || forward_to.starts_with("https://")) {
        bail!("--forward-to must be an http:// or https:// URL");
    }
    let config = config::load()?;
    let http = crate::relay::http_client()?;
    let mut backoff = Duration::from_secs(1);

    loop {
        match session(&config, forward_to, print_body, &http).await {
            Ok(SessionEnd::Interrupted) => return Ok(()),
            Ok(SessionEnd::Unauthorized) => {
                bail!("the relay rejected the CLI token; run `mdk login` again")
            }
            Ok(SessionEnd::Closed { was_ready }) => {
                if was_ready {
                    backoff = Duration::from_secs(1);
                }
                eprintln!(
                    "Connection closed. Reconnecting in {} s.",
                    backoff.as_secs()
                );
            }
            Err(err) => eprintln!(
                "Connection error: {err:#}. Reconnecting in {} s.",
                backoff.as_secs()
            ),
        }
        tokio::select! {
            _ = tokio::time::sleep(backoff) => {}
            _ = tokio::signal::ctrl_c() => return Ok(()),
        }
        backoff = (backoff * 2).min(Duration::from_secs(30));
    }
}

async fn session(
    config: &Config,
    forward_to: &str,
    print_body: bool,
    http: &reqwest::Client,
) -> Result<SessionEnd> {
    let mut request = cable_url(&config.relay_url).into_client_request()?;
    let headers = request.headers_mut();
    headers.insert(
        "Authorization",
        HeaderValue::from_str(&format!("Bearer {}", config.cli_token))?,
    );
    headers.insert("Origin", HeaderValue::from_str(&config.relay_url)?);

    let (socket, _) = tokio_tungstenite::connect_async(request)
        .await
        .with_context(|| format!("could not open a WebSocket to {}", config.relay_url))?;
    let (mut write, mut read) = socket.split();
    let mut last_ping = Instant::now();
    let mut ready = false;

    loop {
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {
                let _ = write.send(Message::Close(None)).await;
                println!("Stopped.");
                return Ok(SessionEnd::Interrupted);
            }
            _ = tokio::time::sleep(PING_TIMEOUT) => {
                if last_ping.elapsed() >= PING_TIMEOUT {
                    bail!("no ping from the relay for {} s", PING_TIMEOUT.as_secs());
                }
            }
            next = read.next() => {
                let Some(message) = next else { return Ok(SessionEnd::Closed { was_ready: ready }) };
                match message? {
                    Message::Text(text) => match parse(text.as_str()) {
                        Incoming::Welcome => write.send(Message::Text(subscribe_command().into())).await?,
                        Incoming::Ping => last_ping = Instant::now(),
                        Incoming::Confirmed => {
                            ready = true;
                            println!("Ready. Forwarding sandbox events to {forward_to} (Ctrl-C to stop).");
                        }
                        Incoming::Rejected => bail!("the relay refused the subscription"),
                        Incoming::Disconnect { reason, reconnect } => {
                            if reason == "unauthorized" || !reconnect {
                                return Ok(SessionEnd::Unauthorized);
                            }
                            return Ok(SessionEnd::Closed { was_ready: ready });
                        }
                        Incoming::Event(event) => {
                            let ack = forward(http, forward_to, &event, print_body).await;
                            write.send(Message::Text(ack_command(&ack).into())).await?;
                        }
                        Incoming::Other => {}
                    },
                    Message::Close(_) => return Ok(SessionEnd::Closed { was_ready: ready }),
                    _ => {}
                }
            }
        }
    }
}

async fn forward(
    http: &reqwest::Client,
    target: &str,
    event: &ForwardedEvent,
    print_body: bool,
) -> Ack {
    let started = Instant::now();
    let result = http
        .post(target)
        .header("Content-Type", "application/json")
        .body(event.body.to_string())
        .send()
        .await;
    let duration_ms = started.elapsed().as_millis() as u64;
    let (status_code, error) = match result {
        Ok(response) => (Some(response.status().as_u16()), None),
        Err(err) => (None, Some(short_error(&err))),
    };

    let payment = event
        .body
        .pointer("/data/id")
        .and_then(Value::as_str)
        .unwrap_or("-");
    let outcome = match (status_code, &error) {
        (Some(code), _) => format!("{code}"),
        (None, Some(err)) => format!("failed ({err})"),
        _ => "unknown".into(),
    };
    println!(
        "{}  {:<22} {}  -> {} in {} ms",
        event.received_at.get(11..19).unwrap_or(&event.received_at),
        event.event_type,
        payment,
        outcome,
        duration_ms
    );
    if print_body {
        println!(
            "{}",
            serde_json::to_string_pretty(&redacted(&event.body)).unwrap_or_default()
        );
    }

    Ack {
        event_id: event.event_id,
        target_url: target.to_string(),
        status_code,
        duration_ms,
        error,
    }
}

fn short_error(err: &reqwest::Error) -> String {
    if err.is_connect() {
        "connection refused: is your app running?".into()
    } else if err.is_timeout() {
        "timed out".into()
    } else {
        err.to_string().chars().take(120).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_the_cable_url_from_the_relay_url() {
        assert_eq!(
            cable_url("https://relay.example.com"),
            "wss://relay.example.com/cable"
        );
        assert_eq!(
            cable_url("http://localhost:3000"),
            "ws://localhost:3000/cable"
        );
    }

    #[test]
    fn parses_action_cable_control_messages() {
        assert_eq!(parse(r#"{"type":"welcome"}"#), Incoming::Welcome);
        assert_eq!(
            parse(r#"{"type":"ping","message":1767052800}"#),
            Incoming::Ping
        );
        assert_eq!(
            parse(r#"{"identifier":"x","type":"confirm_subscription"}"#),
            Incoming::Confirmed
        );
        assert_eq!(
            parse(r#"{"type":"disconnect","reason":"unauthorized","reconnect":false}"#),
            Incoming::Disconnect {
                reason: "unauthorized".into(),
                reconnect: false
            }
        );
        assert_eq!(parse("not json"), Incoming::Other);
    }

    #[test]
    fn parses_a_forwarded_event() {
        let text = r#"{"identifier":"{\"channel\":\"ForwardChannel\"}","message":{"type":"event","event_id":7,
            "moyasar_event_id":"evt_1","event_type":"payment_paid","received_at":"2026-12-30T01:02:03.000Z",
            "body":{"id":"evt_1","secret_token":"s3cret","data":{"id":"pay_1"}}}}"#;
        match parse(text) {
            Incoming::Event(event) => {
                assert_eq!(event.event_id, 7);
                assert_eq!(event.event_type, "payment_paid");
                assert_eq!(event.body["data"]["id"], "pay_1");
            }
            other => panic!("expected an event, got {other:?}"),
        }
    }

    #[test]
    fn ack_data_is_a_json_string_inside_the_message() {
        let ack = Ack {
            event_id: 7,
            target_url: "http://localhost:3000/hooks".into(),
            status_code: Some(200),
            duration_ms: 12,
            error: None,
        };
        let message: Value = serde_json::from_str(&ack_command(&ack)).unwrap();
        assert_eq!(message["command"], "message");
        assert_eq!(message["identifier"], IDENTIFIER);
        let data: Value = serde_json::from_str(message["data"].as_str().unwrap()).unwrap();
        assert_eq!(data["action"], "ack");
        assert_eq!(data["status_code"], 200);
    }

    #[test]
    fn redacts_the_secret_before_printing() {
        let body = json!({ "id": "evt_1", "secret_token": "s3cret" });
        assert_eq!(redacted(&body)["secret_token"], "<redacted>");
        assert_eq!(body["secret_token"], "s3cret");
    }
}
