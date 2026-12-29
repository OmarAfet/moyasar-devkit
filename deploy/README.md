# Deploying the relay for free

Moyasar can only deliver webhooks to a public HTTPS URL, so the relay must run somewhere
reachable. Two zero-cost paths. Facts about providers were read from their own pages on
2026-12-30; check them again before you rely on them.

| Path | Card needed | Always on | Cost |
|---|---|---|---|
| A. Oracle Cloud Always Free VM + Docker Compose (this folder) | Yes, for identity (temporary hold) | Yes | 0 |
| B. Render free web service | No | No: sleeps after 15 min idle, wakes in about 1 min | 0 |

GitHub Pages cannot host the relay: it serves static files only and cannot receive a POST.

## A. Oracle Cloud Always Free (recommended)

Always Free includes Ampere A1 compute up to 2 OCPU and 12 GB RAM in total (since about
2026-06), 200 GB block storage and 2 VCNs
([Oracle docs](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm)).
Sign-up needs a credit or debit card for a temporary hold; prepaid and virtual cards are refused
([FAQ](https://www.oracle.com/cloud/free/faq/)). Oracle may reclaim an Always Free VM that stays
under 20% CPU, network and memory use for 7 days, so give the VM about 1 OCPU / 4–6 GB, not more.

1. **Create the VM.** Shape `VM.Standard.A1.Flex` (1 OCPU, 6 GB), image Ubuntu 24.04 (aarch64),
   in a public subnet, with your SSH key. If the console says "out of host capacity", try again
   later (Riyadh and Jeddah each have one availability domain).
2. **Open ports 80 and 443** in the subnet's security list (ingress from `0.0.0.0/0`, TCP).
   Oracle's Ubuntu images also block them in iptables; on the VM:
   ```sh
   sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT
   sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
   sudo netfilter-persistent save
   ```
3. **Get a free host name.** Create a subdomain at [duckdns.org](https://www.duckdns.org) and point
   it at the VM's public IP, e.g. `mdk-relay.duckdns.org`. Caddy gets the HTTPS certificate.
4. **Install Docker and start the stack:**
   ```sh
   curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker "$USER" && newgrp docker
   git clone https://github.com/OmarAfet/moyasar-devkit.git && cd moyasar-devkit/deploy
   RELAY_HOST=mdk-relay.duckdns.org ./generate-env.sh
   docker compose up -d --build
   curl -fsS https://mdk-relay.duckdns.org/up    # 200 when ready
   ```
   Back up `deploy/.env`: it holds the encryption keys for stored secrets.
5. **Create an endpoint and connect the CLI:**
   ```sh
   docker compose exec web bin/rails relay:endpoint NAME=laptop BASE_URL=https://mdk-relay.duckdns.org
   # on your laptop:
   mdk login --relay https://mdk-relay.duckdns.org --token mdk_...
   mdk webhook setup && mdk doctor
   ```
   The dashboard is at `https://mdk-relay.duckdns.org/` (user and password in `deploy/.env`).

Update: `git pull && docker compose up -d --build`. Logs: `docker compose logs -f web worker`.

## B. Render (no card)

Render's free web service has 512 MB RAM and sleeps after 15 minutes without traffic; the first
request then takes about a minute ([Render docs](https://render.com/docs/free)). Moyasar retries a
failed delivery after about 1 and 10 minutes, so a sleeping relay still gets the event, a little
late. Free PostgreSQL on Render expires after 30 days; a free PostgreSQL from another provider
(for example Aiven) avoids that.

1. New **Key Value** (free) → copy its internal URL as `REDIS_URL`.
2. New **PostgreSQL** (free, or an external free one) → `DATABASE_URL`.
3. New **Web Service** from this repository: runtime Docker, root directory `relay`,
   plan Free. Environment variables: `DATABASE_URL`, `REDIS_URL`, `SIDEKIQ_EMBEDDED=1`
   (one process runs both web and jobs), `RELAY_HOST` (the `onrender.com` host name),
   `RELAY_ADMIN_USER`, `RELAY_ADMIN_PASSWORD`, `SECRET_KEY_BASE` and the three
   `ACTIVE_RECORD_ENCRYPTION_*` keys (generate them with `deploy/generate-env.sh` locally and copy).
4. Create an endpoint from the Render shell: `bin/rails relay:endpoint NAME=laptop BASE_URL=https://<host>`.

While `mdk listen` is connected the relay can still sleep, because Render counts only incoming
traffic. Run `mdk listen` when you test, and expect the first event after a pause to be late.
