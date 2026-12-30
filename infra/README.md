# Infrastructure as code: Oracle Cloud VM, Ansible, monitoring

The path from an empty Oracle Cloud tenancy to a monitored relay, with each step in code:

```
terraform apply (infra/terraform/oci)   VCN, internet gateway, route table, security list,
        |                               public subnet, A1 VM (Oracle Linux 9, Riyadh)
        v  writes infra/ansible/inventory/oci.ini
ansible-playbook site.yml               OS hardening, firewalld, automatic security updates,
        |                               Docker CE, checkout, secrets, docker compose up
        v
deploy/compose.yaml --profile monitoring
                                        Caddy -> Rails + Sidekiq, PostgreSQL, Redis,
                                        Prometheus, Alertmanager, Grafana, 3 exporters
```

The live relay runs on Render's free plan (`render.yaml`) because Oracle's Always Free sign-up
needs a card (zero-cost rule, [ADR 8](../docs/decisions/0008-terraform-ansible-oci.md)).
**This Terraform has not been applied to a real tenancy.** It is checked in CI with
`terraform validate`, TFLint and `terraform test` against a mocked provider.

## 1. Terraform (`terraform/oci`)

```sh
oci setup config                                   # API key in ~/.oci/config, not in this repo
cd infra/terraform/oci
cp terraform.tfvars.example terraform.tfvars       # compartment, SSH key, your IP/32
terraform init && terraform plan && terraform apply
```

- SSH (22) is open to `admin_cidr` only; a validation refuses `0.0.0.0/0`. Only 80 and 443 are
  open to the internet. PostgreSQL, Redis and the monitoring ports are never in the security list.
- A `precondition` refuses any size outside Always Free (2 OCPU, 12 GB, 200 GB in total).
- Legacy instance metadata (IMDSv1) is off.
- `ignore_changes` on the image: a newer Oracle Linux image does not replace a running server.
- `terraform test` (5 runs, mocked provider): SSH limited to the admin address, only 80/443
  public, newest OL9 Arm image, Always Free guard, refusal of SSH open to all, inventory written.

## 2. Ansible (`ansible`)

```sh
cd infra/ansible
ansible-galaxy collection install -r requirements.yml
ansible-playbook site.yml -e relay_host=mdk-relay.duckdns.org \
  -e '{"deploy_user_ssh_keys": ["ssh-ed25519 AAAA... you@laptop"]}'
```

Targets RHEL 9 family hosts: CentOS Stream 9, Rocky, Alma, Oracle Linux 9.

| Role | Does |
|---|---|
| `base` | OS check, chrony, time zone, deploy user with keys, sshd: keys only and no root login (validated with `sshd -t` before it is written), firewalld with ssh/http/https only (cockpit closed), dnf-automatic security updates, kernel network sysctls |
| `docker` | Docker CE and the Compose plugin from Docker's repository, log rotation, `live-restore` |
| `relay` | Checkout as the deploy user, secrets generated once (never overwritten), `docker compose up` only when the checkout changed, then waits for `https://<host>/up` |

`tests/converge.sh` runs the whole playbook (`base`, `docker`, `relay`) against a CentOS Stream 9
container with systemd, twice. The `relay` role deploys the commit under test with
`relay_host=localhost` and Caddy's local certificate. It passes only if the relay answers `/up`
through Caddy, the second run reports `changed=0`, Docker runs a container inside the host,
firewalld allows exactly what it should, and `sshd -T` shows the hardening. CI runs it on every
push; ansible-lint passes at the `production` profile. The monitoring profile is off in this test:
node_exporter needs the host's `/` as a shared mount, which a container does not have.

## 3. Monitoring (`deploy/monitoring`)

`docker compose --profile monitoring up -d` adds Prometheus, Alertmanager, Grafana,
node_exporter, postgres_exporter and redis_exporter. Grafana (3000), Prometheus (9090) and
Alertmanager (9093) bind to 127.0.0.1: reach them with
`ssh -L 3000:localhost:3000 -L 9090:localhost:9090 opc@<ip>`.

- The relay exposes `/metrics` with a bearer token (`METRICS_TOKEN`), passed to Prometheus as a
  Compose secret. Caddy answers 404 for `/metrics` from the internet
  ([ADR 9](../docs/decisions/0009-prometheus-metrics.md)).
- Relay metrics: webhook results (`accepted`, `duplicate`, `unauthorized`, `live_refused`,
  `queue_unavailable`, ...), request latency per controller action, Sidekiq queue size, latency,
  retry and dead sets, live Sidekiq processes, PostgreSQL and Redis reachability.
- 14 alert rules (`rules/`), each with what breaks and what to check first. 7 promtool unit
  tests (`tests/rules_test.yml`) check thresholds and `for:` durations.
- Grafana starts with the Prometheus data source and a relay dashboard provisioned from files.

Checked on 2026-12-30 by running the full stack locally: all 5 scrape targets up, 14 rules
loaded, three wrong-secret webhooks through Caddy counted as `unauthorized`, the endpoint token
absent from every series, `/metrics` 404 through Caddy, dashboard provisioned.

## Controls, and where SAMA-CSF fits

SAMA's Cyber Security Framework (v1.0, 2017) applies to payment service providers. This table is
my own mapping of what this code does to general control areas in its "Operations and
Technology" domain. It is not an assessment.

| Control area | In this code |
|---|---|
| Access control | SSH keys only, no root login, SSH from one CIDR, Grafana sign-up off, token on `/metrics` |
| Network security | Only 80/443 public; data stores and monitoring on the private Docker network or 127.0.0.1 |
| Patch management | dnf-automatic security updates; pinned image versions updated on purpose |
| Logging and monitoring | Prometheus alerts for availability, queue health, secret-guessing, disk, memory |
| Cryptography | TLS by Caddy (Let's Encrypt); endpoint secrets encrypted at rest (Active Record encryption) |
| Change management | Everything in git, CI on every push, Terraform plan before apply, idempotent Ansible |
