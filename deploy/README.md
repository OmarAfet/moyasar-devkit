# Deploying the relay for free

Moyasar can only deliver webhooks to a public HTTPS URL, so the relay must run somewhere
reachable. Two zero-cost paths. Facts about providers were read from their own pages on
2026-12-30; check them again before you rely on them.

| Path | Card needed | Always on | Cost |
|---|---|---|---|
| A. Oracle Cloud Always Free VM + Docker Compose (this folder) | Yes, for identity (temporary hold) | Yes | 0 |
| B. Render free plan (`render.yaml`, chosen) | No | No: sleeps after 15 min idle, wakes in about 1 min | 0 |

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

## B. Render (no card): the chosen path

`render.yaml` at the repository root is a Render Blueprint. It creates the relay (Docker web
service), PostgreSQL and Key Value (Redis) on free plans in Frankfurt, Render's region closest to
Saudi Arabia, and generates every secret.

1. Sign in at [render.com](https://render.com) with GitHub, and let Render read this repository.
2. **New → Blueprint** → choose the repository → **Apply**.
3. Wait for the first deploy (the Docker build takes several minutes), then open
   `https://<service host>/up`; it answers 200. Render shows the host name on the service page
   (for example `moyasar-devkit-relay.onrender.com`; Render adds a suffix if the name is taken).
4. Open `https://<service host>/`. User `admin`; the password is `RELAY_ADMIN_PASSWORD` on the
   service's **Environment** page. Create an endpoint and copy the CLI token (shown once).
5. On your laptop:
   ```sh
   mdk login --relay https://<service host> --token mdk_...
   mdk webhook setup      # registers the relay URL in your Moyasar sandbox
   mdk doctor
   mdk listen --forward-to http://localhost:3000/webhooks/moyasar
   ```

Free-plan limits ([Render docs](https://render.com/docs/free), read 2026-12-30):
- The web service sleeps after 15 minutes without incoming traffic and takes about a minute to
  wake. Moyasar retries a failed delivery after about 1 and 10 minutes, so a sleeping relay still
  gets the event, a little late. Incoming traffic from `mdk listen` is light, so expect sleeps.
- Free PostgreSQL expires after 30 days. Then create a new free database (sandbox data only) or
  point `DATABASE_URL` at a free PostgreSQL elsewhere.
- Key Value is 25 MB and not persisted. Events are stored in PostgreSQL, so `mdk replay` can resend
  any job lost in a restart.
