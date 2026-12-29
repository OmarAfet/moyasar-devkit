#!/usr/bin/env bash
# End-to-end test on one machine, no Moyasar account needed:
#   fake Moyasar webhook (curl) -> relay (Rails + Sidekiq + Action Cable) -> mdk listen -> fake app
# Checks: the app gets the event with secret_token restored, the relay records the delivery,
# and `mdk replay` sends the event again.
#
# Needs: PostgreSQL and Redis running, `bin/rails db:prepare` done in relay/, `cargo build` done in cli/.
# Usage: scripts/e2e-local.sh        Prints each step; exits non-zero on the first failed check.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
RELAY_PORT="${RELAY_PORT:-3999}"
APP_PORT="${APP_PORT:-4567}"
MDK="$ROOT/cli/target/debug/mdk"
export MDK_CONFIG="$WORK/config.json"   # keep the user's real CLI config untouched
PIDS=()

cleanup() {
  for pid in "${PIDS[@]:-}"; do kill "$pid" 2>/dev/null || true; done
  wait 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

step() { printf '\n+ %s\n' "$*"; }
fail() { echo "FAIL: $*"; exit 1; }

step "start fake app on 127.0.0.1:$APP_PORT (logs each body to $WORK/app.log)"
python3 -I -c "
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0))
        open(sys.argv[1], 'ab').write(body + b'\n')
        self.send_response(200); self.end_headers(); self.wfile.write(b'ok')
http.server.HTTPServer(('127.0.0.1', int(sys.argv[2])), H).serve_forever()
" "$WORK/app.log" "$APP_PORT" &
PIDS+=($!)

cd "$ROOT/relay"
step "start relay: bin/rails server -p $RELAY_PORT, and bundle exec sidekiq"
bin/rails server -p "$RELAY_PORT" -b 127.0.0.1 >"$WORK/rails.log" 2>&1 &
PIDS+=($!)
bundle exec sidekiq -q default >"$WORK/sidekiq.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 1 60); do
  curl -fs "http://127.0.0.1:$RELAY_PORT/up" >/dev/null 2>&1 && break
  sleep 1
done
curl -fs "http://127.0.0.1:$RELAY_PORT/up" >/dev/null || fail "relay did not start (see $WORK/rails.log)"

step "bin/rails relay:endpoint NAME=e2e BASE_URL=http://localhost:$RELAY_PORT"
OUT="$(bin/rails relay:endpoint NAME=e2e "BASE_URL=http://localhost:$RELAY_PORT")"
# sed, not awk -F': ': the URL itself contains ":".
TOKEN="$(sed -n 's/^CLI token: *//p' <<<"$OUT")"
SECRET="$(sed -n 's/^Shared secret: *//p' <<<"$OUT")"
HOOK_URL="$(sed -n 's/^Webhook URL: *//p' <<<"$OUT")"
[[ "$TOKEN" == mdk_* && -n "$SECRET" && -n "$HOOK_URL" ]] || fail "could not read the endpoint details"
echo "endpoint created; CLI token mdk_****, webhook $HOOK_URL"

step "mdk login --relay http://localhost:$RELAY_PORT --token mdk_****"
"$MDK" login --relay "http://localhost:$RELAY_PORT" --token "$TOKEN"

step "mdk listen --forward-to http://127.0.0.1:$APP_PORT/webhooks"
"$MDK" listen --forward-to "http://127.0.0.1:$APP_PORT/webhooks" >"$WORK/listen.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 1 30); do grep -q "Ready" "$WORK/listen.log" 2>/dev/null && break; sleep 1; done
grep -q "Ready" "$WORK/listen.log" || fail "mdk listen did not connect (see $WORK/listen.log)"

EVENT_ID="evt_e2e_$(date +%s)"
step "POST a Moyasar-shaped payment_paid webhook to the relay (curl)"
BODY="{\"id\":\"$EVENT_ID\",\"type\":\"payment_paid\",\"created_at\":\"2026-12-30T00:00:00Z\",\"secret_token\":\"$SECRET\",\"account_name\":\"e2e\",\"live\":false,\"data\":{\"id\":\"pay_e2e\",\"status\":\"paid\",\"amount\":100}}"
CODE="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$HOOK_URL" -H 'Content-Type: application/json' -d "$BODY" || true)"
[[ "$CODE" == 200 ]] || fail "relay answered $CODE"
echo "relay answered 200"

step "wait for the event to reach the fake app"
for _ in $(seq 1 30); do grep -q "$EVENT_ID" "$WORK/app.log" 2>/dev/null && break; sleep 1; done
grep -q "$EVENT_ID" "$WORK/app.log" || fail "the app never got the event (see $WORK/listen.log, $WORK/sidekiq.log)"
python3 -I -c "
import json, sys
body = json.loads(open(sys.argv[1]).read().splitlines()[0])
assert body['secret_token'] == sys.argv[2], 'secret_token was not restored'
assert body['data']['id'] == 'pay_e2e'
print('app got the event; secret_token matches the endpoint secret')
" "$WORK/app.log" "$SECRET"

step "mdk events (the relay recorded the delivery)"
sleep 1
"$MDK" events --limit 5 | tee "$WORK/events.txt"
grep -q "200 in" "$WORK/events.txt" || fail "no recorded delivery"

step "mdk replay <id> (the app gets the same event again)"
RELAY_EVENT_ID="$(awk 'NR==2 {print $1}' "$WORK/events.txt")"
"$MDK" replay "$RELAY_EVENT_ID"
for _ in $(seq 1 30); do [[ "$(grep -c "$EVENT_ID" "$WORK/app.log")" -ge 2 ]] && break; sleep 1; done
[[ "$(grep -c "$EVENT_ID" "$WORK/app.log")" -ge 2 ]] || fail "replay did not reach the app"
echo "replay reached the app"

step "duplicate delivery (Moyasar retry) is ignored"
curl -s -o /dev/null -X POST "$HOOK_URL" -H 'Content-Type: application/json' -d "$BODY"
sleep 2
[[ "$(grep -c "$EVENT_ID" "$WORK/app.log")" -eq 2 ]] || fail "a retried delivery was forwarded twice"
echo "retry ignored"

echo
echo "E2E PASSED"
