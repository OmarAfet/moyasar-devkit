# 1. A relay with a stable URL instead of a tunnel

Date: 2026-12-30. Status: accepted.

## Context
Moyasar sends webhooks only to a public URL. The usual workaround is a tunnel to `localhost`.
On 2026-12-30 a free Cloudflare quick tunnel failed to publish its DNS name in 4 of 5 tries;
Moyasar's attempts log showed `dns_error` for every delivery. A tunnel URL also changes on each
run, and Moyasar may require a 6-digit verification for each new webhook URL.

## Decision
Run a small relay with one stable HTTPS URL per developer. Moyasar delivers to the relay; the
CLI holds a WebSocket to the relay and forwards each event to `localhost`.

## Consequences
- One webhook registration lasts; laptops can go offline; events wait in the relay and can be
  replayed.
- Someone must host the relay (see `deploy/README.md`, free options).
- The relay sees sandbox payment data, so it is sandbox-only (ADR 3).
