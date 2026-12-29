//! `mdk trigger`: make Moyasar send a real sandbox event, with no browser step.
//!
//! STC Pay is the one sandbox method that completes fully by API (checked 2026-12-30):
//! any mobile number outside 0515555555-0515555559 starts the payment, OTP 123456 pays it and
//! OTP 111111 fails it ("Insufficient Balance."). Source: docs.moyasar.com/docs/guides/stc-pay/testing

use crate::moyasar::{self, Payment};
use anyhow::{Context, Result, bail};

const TEST_MOBILE: &str = "0501234567";
const OTP_PAID: &str = "123456";
const OTP_FAILED: &str = "111111";
const AMOUNT_HALALAS: u64 = 100; // 1.00 SAR

#[derive(Clone, Copy, Debug, clap::ValueEnum)]
pub enum Event {
    #[value(name = "payment_paid")]
    Paid,
    #[value(name = "payment_failed")]
    Failed,
    #[value(name = "payment_refunded")]
    Refunded,
}

pub async fn run(event: Event) -> Result<()> {
    let moyasar = moyasar::Client::new()?;
    let payment = match event {
        Event::Paid => pay(&moyasar, OTP_PAID).await?,
        Event::Failed => pay(&moyasar, OTP_FAILED).await?,
        Event::Refunded => {
            let paid = pay(&moyasar, OTP_PAID).await?;
            if paid.status != "paid" {
                bail!(
                    "expected a paid payment before the refund, got {}",
                    paid.status
                );
            }
            moyasar.refund(&paid.id).await?
        }
    };
    println!("Payment {}: {}", payment.id, payment.status);
    println!("Moyasar now sends the webhook. If `mdk listen` is running, it reaches your app.");
    Ok(())
}

async fn pay(moyasar: &moyasar::Client, otp: &str) -> Result<Payment> {
    let started = moyasar
        .create_stcpay_payment(AMOUNT_HALALAS, "mdk trigger (sandbox)", TEST_MOBILE)
        .await?;
    let transaction_url = started
        .source
        .as_ref()
        .and_then(|source| source.transaction_url.clone())
        .with_context(|| {
            let reason = started
                .source
                .as_ref()
                .and_then(|s| s.message.clone())
                .unwrap_or_default();
            format!(
                "Moyasar did not start the STC Pay payment ({}) {reason}",
                started.status
            )
        })?;
    moyasar.submit_stcpay_otp(&transaction_url, otp).await
}
