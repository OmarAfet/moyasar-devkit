# How moyasar-devkit works: a study guide

Read it with the code open. Each section names the files, says what they do, and says why.
The last sections are payment concepts, likely interview questions, and exercises to do by hand.

## 1. One event, end to end

1. `mdk trigger payment_paid` (`cli/src/trigger.rs`) starts an STC Pay sandbox payment with the
   publishable key, then posts OTP `123456` to the returned `transaction_url`. Moyasar marks it
   `paid` and sends a `payment_paid` webhook.
2. Moyasar posts JSON to `https://<relay>/hooks/<token>` (`relay/config/routes.rb`).
3. `Webhooks::MoyasarController#create` (`relay/app/controllers/webhooks/moyasar_controller.rb`)
   checks, cheapest first: endpoint exists, body ≤ 256 KB, valid JSON object, `secret_token`
   matches (constant time), `live` is not true. It stores the event once and enqueues
   `ForwardEventJob`. It answers 200 at once.
4. Sidekiq runs `ForwardEventJob` (`relay/app/jobs/forward_event_job.rb`), which calls
   `ForwardChannel.broadcast_to(endpoint, ...)`. Redis pub/sub carries the message from the
   Sidekiq process to the Puma process that holds the WebSocket.
5. `mdk listen` (`cli/src/cable.rs`) receives it, posts `body` to your app, and sends an `ack`
   (status code, duration) back over the same socket.
6. `ForwardChannel#ack` (`relay/app/channels/forward_channel.rb`) saves a `Delivery`. Its
   `after_create_commit` callback re-renders the event's row on the dashboard (Turbo Streams).

## 2. Rails parts used, and why

**Routing** (`config/routes.rb`). `post "/hooks/:token"` for Moyasar; a namespaced JSON API
(`/api/v1/...`) for the CLI; nested resources for dashboard actions
(`/endpoints/:endpoint_id/test_events`).

**Two controller bases.** `ActionController::API` for the webhook and the CLI API: no cookies,
no CSRF, no views. `ApplicationController` (`ActionController::Base`) for the HTML dashboard,
which uses forms with CSRF tokens and HTTP basic auth (`app/controllers/concerns/admin_authentication.rb`).

**Rate limiting** (Rails 8 built-in): `rate_limit to:, within:, by:` in the webhook controller,
keyed by endpoint token. It counts in `Rails.cache` (Redis in production). Note the
`request.path_parameters[:token]` detail: reading `params` would make Rails parse the JSON body
first, and a broken body would raise before the controller could answer 400.

**Models** (`app/models`).
- `Endpoint`: `encrypts :shared_secret` (Active Record Encryption), validations, a class method
  `provision!` that returns the plain CLI token once and stores only its SHA-256 digest.
- `Event`: `belongs_to :endpoint`, a uniqueness validation scoped to the endpoint, a `recent`
  scope, `after_create_commit` to broadcast the new row, and `forward_body`, which puts the
  secret back before forwarding.
- `Delivery`: `belongs_to :event, touch: true` and a callback that refreshes the row.

**Migrations** (`db/migrate`). `null: false` on required columns; a composite unique index
`[endpoint_id, moyasar_event_id]`, so retries cannot create duplicates even under a race; an
index on `[endpoint_id, received_at]` for the newest-first list; `jsonb` for the payload.

**Idempotency.** Moyasar retries a delivery up to 6 times (about 0, 1 min, 10 min, 30 min, 1 h,
2 h). `store` in the webhook controller returns the existing event for a known id. If two
retries race past that check, the unique index raises `RecordNotUnique` (or the validation
raises `RecordInvalid` with `:taken`) and the code reads the winner's row. Result: one event,
one forward.

**Active Job + Sidekiq + Redis.** `config.active_job.queue_adapter = :sidekiq`
(`config/application.rb`). Jobs keep slow work (WebSocket fan-out, calls to Moyasar) out of the
request. `VerifyWebhookJob` uses `retry_on Moyasar::Client::Error`.

**Action Cable** (`app/channels`). `ApplicationCable::Connection` authenticates once per socket:
a `Bearer` CLI token (CLI) or a signed admin cookie (dashboard). `identified_by :endpoint,
:admin` makes them available to channels. `ForwardChannel#subscribed` calls `stream_for
endpoint`; `ack` is an action the client can call. `config/cable.yml` uses the Redis adapter.

**Turbo Streams** (`app/views/endpoints/show.html.erb`, `app/views/events/_event.html.erb`).
`turbo_stream_from @endpoint, :events` subscribes the page; `broadcast_prepend_later_to` and
`broadcast_replace_later_to` render the partial in a job and push it.

**Service objects** (`app/services/moyasar`). `Moyasar::Client` wraps the HTTP API on Net::HTTP:
Basic auth, JSON, timeouts, one error class with `status` and `type`. `Moyasar::TestEvent`
holds the STC Pay test logic. Controllers stay thin.

**Configuration.** Env vars for production secrets (`deploy/.env`), fixed public keys in
development and test (`config/environments/*.rb`). `SIDEKIQ_EMBEDDED=1` (`config/puma.rb`) runs
Sidekiq inside Puma for one-process hosts. Production allows only `RELAY_HOST` (Host header).

**Tests** (`test/`, Minitest).
- Integration tests post real JSON to the webhook (`test/controllers/webhooks/...`).
- `assert_enqueued_with(job: ...)` checks that jobs are queued, not run.
- `ActionCable::Connection::TestCase` and `ActionCable::Channel::TestCase` test the socket code;
  `assert_broadcast_on` checks a broadcast.
- WebMock stubs Moyasar (`stub_request`), so tests never touch the network.

## 3. The Rust CLI

- `main.rs`: clap subcommands; installs one TLS provider (aws-lc-rs) for reqwest and tungstenite.
- `config.rs`: the saved relay URL and token, file mode 600.
- `relay.rs`: the relay's JSON API (`/api/v1/endpoint`, `/events`, `/replay`).
- `cable.rs`: the Action Cable client. Protocol: wait for `welcome`; send
  `{"command":"subscribe","identifier":"{\"channel\":\"ForwardChannel\"}"}`; treat `ping`
  (every 3 s) as a heartbeat; messages arrive as `{"identifier":..., "message": {...}}`; an action
  is `{"command":"message","identifier":..., "data":"<JSON string>"}`. A `tokio::select!` loop
  handles Ctrl-C, the heartbeat timeout and incoming frames; reconnects back off 1 s → 30 s.
  Action Cable checks `Origin`, so the CLI sends the relay's own URL.
- `moyasar.rs`, `trigger.rs`, `webhook.rs`: the Moyasar API, STC Pay triggers, webhook
  registration with automatic verification. `keys.rs` refuses live keys.
- `doctor.rs`: checks each link and reads Moyasar's attempts log to explain failures.

## 4. Payment concepts to know

- Payment states in Moyasar: `initiated` → `paid` or `failed`; with manual capture `authorized`
  → `captured`; `voided` cancels before settlement; `refunded` returns money after it.
- Amounts are in the smallest unit: 100 halalas = 1.00 SAR.
- Never trust the browser redirect alone: verify the payment server-side (fetch it by id and
  check `status`, `amount`, `currency`) before giving the customer anything. This is on
  Moyasar's go-live checklist.
- Webhooks are at-least-once: handle duplicates (idempotency) and out-of-order events.
- `given_id` on create calls makes retries of the same request safe (idempotency key).
- 3-D Secure adds a bank challenge in the browser; that is why card triggers are not automated.
- PCI DSS: card data must never touch your server. Moyasar's hosted form keeps you in a small
  scope; an embedded form on your own page puts the page scripts in scope (SAQ A-EP:
  requirements 6.4.3 and 11.6.1).

## 4b. Infrastructure: Terraform, Ansible, Prometheus

- **Terraform** (`infra/terraform/oci`) describes resources; `plan` shows the difference between
  the code and the state file, `apply` makes it real. Order comes from references
  (`oci_core_subnet.public` uses `oci_core_vcn.relay.id`, so the VCN is created first).
  `variable` validation and `lifecycle.precondition` stop a bad plan before any API call.
  `terraform test` with `mock_provider` runs the plan logic with fake API answers.
- **VCN pieces**: the internet gateway gives the VCN a route to the internet; the route table
  sends `0.0.0.0/0` there; the security list is a stateful firewall for the subnet (replies are
  allowed by themselves). In AWS terms: VPC, IGW, route table, security group/NACL.
- **Ansible** (`infra/ansible`) connects over SSH and runs modules that describe an end state
  ("package present", "service started"). Idempotent: a second run changes nothing. Handlers run
  once at the end, only if a task reported a change (sshd restarts only when its config changed).
  `validate: sshd -t -f %s` refuses a config that would lock you out.
- **Prometheus** pulls (`scrape`) `/metrics` every 15 s. Counter: only goes up
  (`relay_webhooks_received_total`); use `rate()` or `increase()`. Gauge: goes up and down
  (`relay_sidekiq_queue_size`). Histogram: buckets for `histogram_quantile(0.95, ...)`.
  An alert fires only after its expression is true for the whole `for:` duration.
  Alertmanager groups, silences and routes alerts; inhibition hides relay alerts while the relay
  is down.
- Why metric labels never hold a path here: the webhook path has the secret token, and every
  distinct label value is a new time series (cardinality).

## 5. Likely interview questions

1. *Why store the event before answering 200?* So a crash after the answer cannot lose it; the
   job can be retried from the stored row.
2. *How do you stop a retried webhook from being processed twice?* Known-id check plus a unique
   index; the race path reads the existing row.
3. *Why constant-time comparison?* `==` stops at the first different byte, so timing can leak
   the secret byte by byte.
4. *Why not store `secret_token`?* A database leak should not hand out working secrets. The
   endpoint's secret is encrypted; the event payload holds none.
5. *How does a job running in Sidekiq reach a WebSocket held by Puma?* Action Cable's Redis
   adapter: the job publishes, every Puma process subscribed to that stream delivers.
6. *What happens if Redis is down?* The job cannot be queued, so the relay deletes the event it
   just stored and answers 503. Moyasar retries later, and the retry stores and queues it
   again. Keeping the event would make the retry look like a duplicate, and it would never be
   forwarded (`enqueue_forward` in the webhook controller; tested).
7. *How would you scale the relay?* More Puma and Sidekiq processes behind a load balancer; all
   share PostgreSQL and Redis. Partition by endpoint if one gets hot.
8. *Why Rust for the CLI and Rails for the relay?* Rails is the server stack to match; the CLI
   must install without a runtime.
9. *How does the dashboard authenticate the WebSocket?* A signed, HttpOnly, SameSite=Strict
   cookie set after basic auth; the Connection accepts either it or a Bearer token.
10. *What would you add for production use?* Metrics (Prometheus), structured logs, alerting on
    forward failures, data retention (delete events after N days), per-endpoint quotas.

Infrastructure:
- Walk through what happens on `terraform apply` for this VM, and what the state file is for.
  Where would you keep state for a team? (Remote backend with locking, e.g. OCI Object Storage.)
- How do you stop someone opening SSH to the world? (Variable validation; review of `plan`.)
- What makes an Ansible role idempotent? Why are `command` tasks risky, and how do `creates:`
  and `changed_when:` help?
- Why is the dead set alert `for: 15m` but `RelayDown` `for: 2m`?
- A webhook p95 alert fires. What do you check, in order?
- CentOS 7/8 are end of life. What would you run instead, and why does the playbook still work?

## 6. Exercises (do these by hand)

1. Add `DELETE /api/v1/events/:id` with a test that another endpoint's token gets 404.
2. Add pagination (`?before=<received_at>`) to `GET /api/v1/events`.
3. Add a nightly job that deletes events older than 30 days, with a test using `travel_to`.
4. Trigger `payment_authorized` → `payment_captured` with a manual-capture card payment and
   document the 3-D Secure step.
5. Expose Prometheus metrics: webhooks received, forwards, failed deliveries.
