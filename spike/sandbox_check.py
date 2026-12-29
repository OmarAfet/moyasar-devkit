#!/usr/bin/env python3
"""Sandbox check for moyasar-devkit: can a test payment and its webhooks run fully by API?

Run:  python3 -I spike/sandbox_check.py      (from the repo root; reads .env, test keys only)

What it does, in order, and why (2026-12-30): the whole devkit idea (a CLI that triggers test
events and forwards webhooks to localhost) depends on this loop working with no browser step.
  1. Starts a local receiver on 127.0.0.1:8787 and a cloudflared quick tunnel to it.
  2. Lists existing webhooks (read-only), then registers a temporary webhook to the tunnel and
     verifies it with the 6-digit code if Moyasar asks for one.
  3. Pays 1 SAR with STC Pay test data (mobile 05..., OTP 123456), then refunds it.
  4. Starts a second STC Pay payment with OTP 111111, which the sandbox fails.
  5. Waits for payment_paid, payment_refunded and payment_failed to arrive.
  6. Always deletes the temporary webhook and stops the tunnel and receiver.
Keys are never printed. secret_token is checked in constant time and redacted in the output.
"""
import base64
import hmac
import json
import os
import queue
import re
import secrets
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = "https://api.moyasar.com/v1"
PORT = 8787
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "spike", "out")
EVENTS = ["payment_paid", "payment_failed", "payment_refunded",
          "payment_voided", "payment_authorized", "payment_captured"]

# The python.org build of Python on this Mac has no CA bundle (CERTIFICATE_VERIFY_FAILED,
# found 2026-12-30), so every HTTPS call uses macOS's bundle at /etc/ssl/cert.pem when present.
SSL_CTX = (ssl.create_default_context(cafile="/etc/ssl/cert.pem")
           if os.path.exists("/etc/ssl/cert.pem") else ssl.create_default_context())

events = []                      # redacted webhook deliveries
events_lock = threading.Lock()
SHARED_SECRET = secrets.token_urlsafe(24)


def log(msg):
    print(f"[{datetime.now().strftime('%H:%M:%S')}] {msg}", flush=True)


def load_env():
    vals = {}
    with open(os.path.join(ROOT, ".env")) as f:
        for line in f:
            m = re.match(r"\s*([A-Z_]+)\s*=\s*(.*?)\s*$", line)
            if m:
                vals[m.group(1)] = m.group(2).strip("\"'")
    pk, sk = vals.get("MOYASAR_PUBLISHABLE_KEY", ""), vals.get("MOYASAR_SECRET_KEY", "")
    if not (pk.startswith("pk_test_") and sk.startswith("sk_test_")):
        sys.exit("STOP: .env must hold TEST keys (pk_test_..., sk_test_...).")
    return pk, sk


def api(method, url, body=None, key=None):
    if not url.startswith("http"):
        url = BASE + url
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    req.add_header("Accept", "application/json")
    req.add_header("User-Agent", "moyasar-devkit-spike/0.1")
    if key:
        req.add_header("Authorization", "Basic " + base64.b64encode(f"{key}:".encode()).decode())
    try:
        with urllib.request.urlopen(req, timeout=30, context=SSL_CTX) as r:
            status, raw = r.status, r.read()
    except urllib.error.HTTPError as e:
        status, raw = e.code, e.read()
    try:
        payload = json.loads(raw or b"null")
    except ValueError:
        payload = {"raw": raw[:300].decode(errors="replace")}
    log(f"{method} {url.split('?')[0]} -> HTTP {status}")   # query (otp_token) never logged
    return status, payload


class Receiver(BaseHTTPRequestHandler):
    def log_message(self, *args):          # keep the console clean
        pass

    def do_GET(self):                       # tunnel health check
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            ev = json.loads(raw)
        except ValueError:
            self.send_response(400)
            self.end_headers()
            return
        token = str(ev.get("secret_token", ""))
        match = hmac.compare_digest(token.encode(), SHARED_SECRET.encode())
        ev["secret_token"] = "<redacted>"
        rec = {"received_at": datetime.now(timezone.utc).isoformat(), "secret_ok": match,
               "type": ev.get("type"), "live": ev.get("live"), "event": ev}
        with events_lock:
            events.append(rec)
        data = ev.get("data") or {}
        log(f"  webhook in: type={ev.get('type')} live={ev.get('live')} secret_ok={match} "
            f"payment={data.get('id', '-')} status={data.get('status', '-')}")
        self.send_response(200 if match else 401)
        self.end_headers()


def wait_for(pred, timeout, what):
    end = time.time() + timeout
    while time.time() < end:
        with events_lock:
            for rec in events:
                if pred(rec):
                    return rec
        time.sleep(1)
    log(f"  TIMEOUT after {timeout}s waiting for {what}")
    return None


def start_tunnel(wait_dns=True):
    cmd = ["cloudflared", "tunnel", "--no-autoupdate", "--url", f"http://127.0.0.1:{PORT}"]
    log("+ " + " ".join(cmd))
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    # Read cloudflared's output in a thread: on 2026-12-30 one run hung for 10 min on a blocking
    # readline() while cloudflared waited on trycloudflare.com and printed nothing.
    lines = queue.Queue()
    threading.Thread(target=lambda: [lines.put(l) for l in proc.stdout], daemon=True).start()
    url, end = None, time.time() + 60
    while time.time() < end and url is None:
        try:
            line = lines.get(timeout=1)
        except queue.Empty:
            continue
        m = re.search(r"https://[a-z0-9-]+\.trycloudflare\.com", line)
        if m:
            url = m.group(0)
    if not url:
        proc.terminate()
        sys.exit("STOP: cloudflared gave no URL within 60 s.")
    # A new quick-tunnel hostname answers NXDOMAIN for about 1-1.5 minutes, and resolvers cache
    # that NXDOMAIN for 60 s (measured 2026-12-30). So: do not touch the system resolver early;
    # poll Cloudflare DNS-over-HTTPS (port 53 to 1.1.1.1 is blocked on this network) until the
    # name resolves, and only then use it. Moyasar must also see it only after it exists.
    host = url.removeprefix("https://")
    if not wait_dns:
        log(f"  tunnel URL (DNS not awaited, --no-dns-wait): {url}")
        return proc, url
    log("  waiting for the tunnel hostname to appear in DNS (about 1-2 min)")
    time.sleep(45)
    end = time.time() + 240
    while time.time() < end:
        try:
            req = urllib.request.Request(
                f"https://cloudflare-dns.com/dns-query?name={host}&type=A",
                headers={"accept": "application/dns-json"})
            with urllib.request.urlopen(req, timeout=5, context=SSL_CTX) as r:
                if json.load(r).get("Answer"):
                    break
        except Exception as e:
            log(f"  DNS check error: {type(e).__name__}: {str(e)[:100]}")
        time.sleep(10)
    else:
        proc.terminate()
        sys.exit("STOP: tunnel hostname did not resolve within about 5 minutes.")
    for _ in range(10):
        try:
            with urllib.request.urlopen(url + "/health", timeout=5, context=SSL_CTX) as r:
                if r.status == 200:
                    log(f"  tunnel up: {url}")
                    return proc, url
        except Exception as e:
            log(f"  health check error: {type(e).__name__}: {str(e)[:100]}")
            time.sleep(3)
    proc.terminate()
    sys.exit("STOP: tunnel hostname resolves, but /health did not answer.")


def stcpay(pk, otp, label):
    st, pay = api("POST", "/payments", {
        "publishable_api_key": pk, "amount": 100, "currency": "SAR",
        "description": f"moyasar-devkit sandbox check ({label})",
        "source": {"type": "stcpay", "mobile": "0501234567"}})
    src = (pay or {}).get("source") or {}
    log(f"  created: status={pay.get('status') if isinstance(pay, dict) else pay} "
        f"id={pay.get('id') if isinstance(pay, dict) else '-'} message={src.get('message')}")
    if st >= 300 or not src.get("transaction_url"):
        log(f"  response: {json.dumps(pay)[:400]}")
        return None
    st2, done = api("POST", src["transaction_url"], {"otp_value": otp})
    log(f"  after OTP {otp}: status={done.get('status')} message={(done.get('source') or {}).get('message')}")
    return done


def main():
    print("command: python3 -I spike/sandbox_check.py " + " ".join(sys.argv[1:]))
    pk, sk = load_env()
    os.makedirs(OUT_DIR, exist_ok=True)
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Receiver)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    log(f"+ receiver listening on 127.0.0.1:{PORT}")
    no_dns_wait = "--no-dns-wait" in sys.argv   # quick-tunnel DNS failed 3 times on 2026-12-30
    tunnel, url = start_tunnel(wait_dns=not no_dns_wait)
    hook_id, results = None, {}
    try:
        st, hooks = api("GET", "/webhooks", key=sk)
        listed = hooks.get("webhooks", hooks) if isinstance(hooks, dict) else hooks
        if isinstance(listed, list):
            hosts = [re.sub(r"^https?://([^/]+).*$", r"\1", h.get("url", "")) for h in listed]
            log(f"  existing webhooks: {len(listed)} {hosts}")

        st, hook = api("POST", "/webhooks", {"http_method": "post", "url": url + "/moyasar",
                                             "shared_secret": SHARED_SECRET, "events": EVENTS}, key=sk)
        if st >= 300:
            log(f"  create webhook failed: {json.dumps(hook)[:400]}")
            return
        hook_id = hook.get("id")
        log(f"  webhook {hook_id} verified={hook.get('verified')}")
        results["webhook_created"] = True
        if hook.get("verified") is False:
            rec = wait_for(lambda r: r["type"] == "webhook_verification", 60, "webhook_verification")
            if not rec:
                return
            code = (rec["event"].get("data") or {}).get("verification_code")
            st, v = api("POST", f"/webhooks/{hook_id}/verify", {"code": code}, key=sk)
            log(f"  verify -> verified={v.get('verified')}")
            results["verification_flow"] = v.get("verified")

        paid = stcpay(pk, "123456", "pay")
        if paid and paid.get("status") == "paid":
            pid = paid["id"]
            results["paid_event"] = bool(wait_for(
                lambda r: r["type"] == "payment_paid" and (r["event"].get("data") or {}).get("id") == pid,
                90, "payment_paid"))
            st, ref = api("POST", f"/payments/{pid}/refund", {}, key=sk)
            log(f"  refund -> status={ref.get('status')} refunded={ref.get('refunded')}")
            results["refunded_event"] = bool(wait_for(
                lambda r: r["type"] == "payment_refunded" and (r["event"].get("data") or {}).get("id") == pid,
                90, "payment_refunded"))

        failed = stcpay(pk, "111111", "fail")
        if failed and failed.get("status") == "failed":
            fid = failed["id"]
            results["failed_event"] = bool(wait_for(
                lambda r: r["type"] == "payment_failed" and (r["event"].get("data") or {}).get("id") == fid,
                90, "payment_failed"))
        if hook_id:
            time.sleep(5)
            st, att = api("GET", "/webhooks/attempts", key=sk)
            rows = [a for a in (att.get("webhook_attempts") or []) if a.get("webhook_id") == hook_id]
            log(f"  delivery attempts for this webhook: {len(rows)}")
            for a in rows:
                log(f"    {a.get('event_type')}: result={a.get('result')} code={a.get('response_code')} "
                    f"retry={a.get('retry_number')} message={str(a.get('message'))[:90]}")
            results["attempts"] = sorted({a.get("event_type") for a in rows})
    finally:
        if hook_id:
            st, d = api("DELETE", f"/webhooks/{hook_id}", key=sk)
            log(f"  delete webhook -> {d}")
        tunnel.terminate()
        server.shutdown()
        log("+ tunnel and receiver stopped")
        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        path = os.path.join(OUT_DIR, f"events-{stamp}.jsonl")
        with open(path, "w") as f:
            for rec in events:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        print("\nRESULTS:", json.dumps(results))
        print(f"events saved (secret redacted): {os.path.relpath(path, ROOT)}")
        print("secret_ok on all events:", all(r["secret_ok"] for r in events) if events else None)
        print("any live=true event:", any(r.get("live") for r in events))


if __name__ == "__main__":
    main()
