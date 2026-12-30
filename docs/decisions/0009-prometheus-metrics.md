# 9. Prometheus metrics: token, action labels, scrape-time gauges

Date: 2026-12-30. Status: accepted.

## Context
The relay must show whether webhooks arrive, are refused, or wait in the queue. The standard
Rack collector labels requests by path, and the webhook path holds the endpoint's secret token.
In `deploy/compose.yaml` Sidekiq runs in its own container, so counters in that process are not
visible on the web process's `/metrics`.

## Decision
- Official `prometheus-client` gem; `/metrics` served by a controller.
- Requests labelled by `controller#action`, method and status class, never by path.
- Webhook results counted where the controller decides (`relay_webhooks_received_total{result}`).
- Sidekiq, PostgreSQL and Redis state read at scrape time through the Sidekiq API and two counts.
- `/metrics` needs a bearer token (`METRICS_TOKEN`); without one it answers 404. Caddy blocks it
  from the internet as well, and Rails host authorization skips it like `/up` so Prometheus can
  call the container by name.

## Consequences
- No token leaks into metrics (checked: the token appears in no series).
- One scrape costs a few small queries; fine at a 15 s interval.
- Counters reset on deploy; Prometheus `rate()` and `increase()` handle resets.
