//! mdk: the moyasar-devkit command-line tool. Unofficial; not affiliated with Moyasar.
//!
//! It works with Moyasar sandbox (test) keys only. Live keys are refused on purpose.

mod cable;
mod config;
mod doctor;
mod keys;
mod moyasar;
mod relay;
mod trigger;
mod webhook;

use anyhow::Result;
use clap::{Parser, Subcommand};

#[derive(Parser)]
#[command(
    name = "mdk",
    version,
    about = "Unofficial developer toolkit for Moyasar: forward sandbox webhooks to localhost and trigger test payments."
)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Save the relay URL and your CLI token (create both in the relay dashboard).
    Login {
        #[arg(long, value_name = "URL")]
        relay: String,
        #[arg(long, value_name = "CLI_TOKEN")]
        token: String,
    },
    /// Show the relay endpoint behind your CLI token.
    Status,
    /// Receive webhooks from the relay and forward each one to your local app.
    Listen {
        /// Your app's webhook URL, e.g. http://localhost:3000/webhooks/moyasar
        #[arg(long, value_name = "URL")]
        forward_to: String,
        /// Also print each forwarded body (secret_token redacted).
        #[arg(long)]
        print_body: bool,
    },
    /// List recent events stored by the relay.
    Events {
        #[arg(long, default_value_t = 20)]
        limit: u32,
    },
    /// Send a stored event to the connected CLIs again.
    Replay { event_id: i64 },
    /// Manage the Moyasar webhook that points at your relay endpoint.
    Webhook {
        #[command(subcommand)]
        action: WebhookAction,
    },
    /// Make a sandbox payment that causes Moyasar to send the given event.
    Trigger {
        #[arg(value_enum)]
        event: trigger::Event,
    },
    /// Check keys, relay, webhook registration and recent delivery attempts.
    Doctor,
}

#[derive(Subcommand)]
enum WebhookAction {
    /// Register your relay endpoint's URL in your Moyasar sandbox account.
    Setup,
    /// List the webhooks in your Moyasar sandbox account.
    List,
    /// Delete a webhook from your Moyasar sandbox account.
    Delete { id: String },
}

#[tokio::main]
async fn main() {
    // One TLS crypto provider for both HTTP (reqwest) and WebSocket (tungstenite): aws-lc-rs,
    // rustls's default, which supports post-quantum key exchange (rustls deprecates ring's).
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();

    if let Err(err) = run(Cli::parse()).await {
        eprintln!("error: {err:#}");
        std::process::exit(1);
    }
}

async fn run(cli: Cli) -> Result<()> {
    match cli.command {
        Command::Login { relay, token } => config::login(&relay, &token).await,
        Command::Status => relay::status().await,
        Command::Listen {
            forward_to,
            print_body,
        } => cable::listen(&forward_to, print_body).await,
        Command::Events { limit } => relay::list_events(limit).await,
        Command::Replay { event_id } => relay::replay(event_id).await,
        Command::Webhook { action } => match action {
            WebhookAction::Setup => webhook::setup().await,
            WebhookAction::List => webhook::list().await,
            WebhookAction::Delete { id } => webhook::delete(&id).await,
        },
        Command::Trigger { event } => trigger::run(event).await,
        Command::Doctor => doctor::run().await,
    }
}
