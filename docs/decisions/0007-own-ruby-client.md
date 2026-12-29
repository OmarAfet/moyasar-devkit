# 7. A small Moyasar client in the relay, not the official gem

Date: 2026-12-30. Status: accepted.

## Context
Moyasar archived its server libraries on 2025-06-26. The last `moyasar` gem (0.9.0, 2021) fails
on Ruby 3.4.4: without `require "ostruct"` every call raises NameError; with it, an unknown id
raises TypeError, and `Payment.create` raises NoMethodError. Reproduced in
`spike/old_gem_check.rb`. The gem also lacks webhooks, payouts and newer payment sources.

## Decision
Write `Moyasar::Client` on Net::HTTP (no extra gems), covering only what the relay uses:
webhooks, verification, attempts, STC Pay payments, refunds. Errors become
`Moyasar::Client::Error` with status and type. Tests stub the API with WebMock.

## Consequences
- No dependency on an unmaintained gem.
- New Moyasar endpoints must be added by hand.
