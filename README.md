# moyasar-devkit

Unofficial developer toolkit for the [Moyasar](https://moyasar.com) sandbox: receive webhooks at a
stable public URL, forward them to your app on `localhost`, and trigger test payments from the
terminal. **Not affiliated with Moyasar. Sandbox (test) keys and events only.**

Example session:

```
$ mdk trigger payment_paid
Payment 3188c01a-…: paid
$ mdk listen --forward-to http://localhost:3000/webhooks/moyasar
Ready. Forwarding sandbox events to http://localhost:3000/webhooks/moyasar (Ctrl-C to stop).
02:15:49  payment_paid           3188c01a-…  -> 200 in 14 ms
```

## Why

- Moyasar delivers webhooks only to a public URL, so testing them against `localhost` needs a
  tunnel. A free Cloudflare quick tunnel failed to publish its DNS name in 4 of 5 tries on
  2026-12-30, and Moyasar's own delivery log showed `dns_error` for every attempt.
- There is no Moyasar CLI (checked RubyGems, npm, PyPI, crates.io, Homebrew and GitHub on
  2026-12-30).
- Moyasar archived its five server libraries on 2025-06-26. The last Ruby gem (0.9.0, 2021) fails
  on Ruby 3.4: every API call raises `NameError` (OpenStruct), and `Payment.create` raises
  `NoMethodError`. Reproduced in [`spike/old_gem_check.rb`](spike/old_gem_check.rb).

## How it works

```
Moyasar sandbox --POST /hooks/:token--> relay (Rails 8.1)
                                          | 1. checks secret_token (constant time), refuses live events
                                          | 2. stores the event once (PostgreSQL, unique index)
                                          | 3. queues ForwardEventJob (Sidekiq + Redis), answers 200
                                          v
                                   Action Cable (WebSocket; Redis pub/sub between processes)
                                          v
                     mdk listen (Rust) --POST--> your app on localhost
                                          '-- ack: status code, duration --> relay dashboard (live)
```

| Part | Stack | Path |
|---|---|---|
| Relay | Ruby 3.4, Rails 8.1, PostgreSQL, Redis, Sidekiq, Action Cable, Hotwire | [`relay/`](relay) |
| CLI `mdk` | Rust, tokio, reqwest, tungstenite | [`cli/`](cli) |
| Deploy | Render Blueprint (free), or Docker Compose with Caddy (automatic HTTPS) | [`render.yaml`](render.yaml), [`deploy/`](deploy) |

The relay never needs your Moyasar keys for forwarding. Sandbox keys are optional: with them,
the dashboard can register its own webhook, finish Moyasar's 6-digit verification step without
a human, and trigger test payments.

## Quick start (local)

Needs Ruby 3.4.13, PostgreSQL, Redis and Rust (stable).

```sh
cd relay
bundle install && bin/rails db:prepare
bin/rails server                 # terminal 1
bundle exec sidekiq              # terminal 2
bin/rails relay:endpoint NAME=laptop
# prints the webhook URL, the shared secret, and a CLI token (shown once)

cd ../cli
cargo install --path .           # installs `mdk`
mdk login --relay http://localhost:3000 --token mdk_...
mdk listen --forward-to http://localhost:4000/webhooks/moyasar
```

Moyasar can only reach a public HTTPS URL, so real sandbox events need a deployed relay. The
free path is a Render Blueprint ([`render.yaml`](render.yaml)): New → Blueprint → this repository.
Details and a self-hosted option: [`deploy/README.md`](deploy/README.md).

## CLI

| Command | What it does |
|---|---|
| `mdk login --relay URL --token TOKEN` | Saves the relay URL and CLI token (`~/.config/moyasar-devkit/config.json`, mode 600) |
| `mdk status` | Shows the endpoint and its webhook URL |
| `mdk listen --forward-to URL [--print-body]` | Forwards each event to your app and reports the result to the relay |
| `mdk events [--limit N]` | Lists recent events and how your app answered |
| `mdk replay ID` | Sends a stored event again |
| `mdk webhook setup / list / delete ID` | Manages the webhook in your Moyasar sandbox account (verification included) |
| `mdk trigger payment_paid / payment_failed / payment_refunded` | Makes Moyasar send a real sandbox event (STC Pay test flow, no browser) |
| `mdk doctor` | Checks keys, relay, webhook registration and Moyasar's recent delivery attempts |

`webhook` and `trigger` read `MOYASAR_SECRET_KEY` and `MOYASAR_PUBLISHABLE_KEY` from the
environment or `./.env`. Live keys (`sk_live_`, `pk_live_`) are refused.

## Security

- Sandbox only: live keys are rejected by the CLI and the relay, and live events are refused (422).
- `secret_token` is compared in constant time and is not stored with the event; it is added back
  only when the event is forwarded, so your app verifies it exactly as in production.
- Shared secrets and sandbox keys are encrypted at rest (Active Record Encryption). CLI tokens are
  stored as SHA-256 digests and shown once.
- The dashboard is closed (403) unless admin credentials are set; live updates use a signed,
  HttpOnly, SameSite=Strict cookie.
- Per-endpoint rate limit, 256 KB body limit, Host-header allow list in production, and the OTP
  is sent only to `api.moyasar.com`.
- CI runs Brakeman, bundler-audit, RuboCop, Clippy, ansible-lint and TFLint.

## Tests

```sh
cd relay && bin/rails test          # 58 tests: webhooks, API, jobs, Action Cable, metrics, Moyasar client (WebMock)
cd cli && cargo test                # 12 tests: protocol parsing, config, keys, doctor
scripts/e2e-local.sh                # fake webhook -> relay -> mdk listen -> local app, replay, retry
cd infra/terraform/oci && terraform test   # 5 runs on a mocked OCI provider
infra/ansible/tests/converge.sh     # whole playbook twice on CentOS Stream 9: deploys, then must change nothing
cd deploy/monitoring/tests && promtool test rules rules_test.yml   # alert thresholds and timing
```

CI also starts the full Compose stack with monitoring and fails unless every Prometheus target
is up.

## Infrastructure

[`infra/`](infra/README.md): Terraform for an Oracle Cloud Always Free VM in Riyadh (VCN, subnet,
security list, A1 instance), an Ansible playbook that hardens a RHEL 9 family host and deploys
the stack, and a Prometheus, Alertmanager and Grafana stack with 14 tested alert rules. The live
relay runs on Render; the Terraform is tested but not applied (see the infra README).

## Design decisions

Each decision and its reason is recorded in [`docs/decisions/`](docs/decisions).
How every part works is explained in [`docs/LEARNING.md`](docs/LEARNING.md).

## Status

- **Verified end to end on 2026-12-30**, with the relay deployed on Render's free plan
  (`render.yaml`): `mdk trigger` made the Moyasar sandbox send `payment_paid`, `payment_failed`
  and `payment_refunded`; each reached a local app through the relay and `mdk listen` within
  about 2 seconds, with `secret_token` restored; Moyasar's attempts log showed every delivery
  succeeded, and `mdk doctor` passed all checks.
- Also checked against the real sandbox: `mdk webhook setup` (registered and verified), the
  live-key refusal, and the relay's Ruby client (triggers and 401 error mapping).
- Checked locally on every push in CI: [`scripts/e2e-local.sh`](scripts/e2e-local.sh).
- Not automated: card payments that need a 3-D Secure browser step, Apple Pay, Samsung Pay.

## License

MIT. By [Omar Afet](https://omarafet.vercel.app). Moyasar is a trademark of its owner; this
project is independent and unofficial.
