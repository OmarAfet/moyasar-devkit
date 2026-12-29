# 3. Sandbox only

Date: 2026-12-30. Status: accepted.

## Context
Webhooks carry payment data. A developer tool that stores and forwards them must not become a
place where live payment data leaks or a live payment is created by mistake.

## Decision
Refuse live data everywhere: the relay answers 422 to events with `live: true` and stores
nothing; the relay and the CLI accept only `sk_test_`/`pk_test_` keys.

## Consequences
- The tool is safe to self-host and to demo.
- It cannot debug production webhooks. That is intended.
