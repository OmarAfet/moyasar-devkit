# 2. Sidekiq and Redis instead of Rails 8 defaults

Date: 2026-12-30. Status: accepted.

## Context
Rails 8 defaults to Solid Queue, Solid Cache and Solid Cable (database-backed). Moyasar's job
posts name Ruby on Rails, PostgreSQL, Redis and Sidekiq. The relay must answer Moyasar fast and
push events from a background process to WebSockets held by the web process.

## Decision
Generate with `--skip-solid`; use Sidekiq for Active Job, Redis for Action Cable pub/sub, and
Redis for the cache that holds rate-limit counters.

## Consequences
- The webhook request only stores the event and enqueues a job, then answers 200.
- The Sidekiq process can broadcast to sockets held by Puma through Redis pub/sub.
- Redis is required. Free hosts with one process run Sidekiq inside Puma (`SIDEKIQ_EMBEDDED=1`).
