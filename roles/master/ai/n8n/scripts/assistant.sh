#!/usr/bin/env bash
# Sets up the assistant. Run it where kubectl works, from anywhere in the repo.
# Every command can be run again: existing secrets, databases and data are kept.
#
#   assistant.sh db         secret, both databases, tables (before n8n starts)
#   assistant.sh import     credentials + workflows into n8n, overwriting the
#                           copies in n8n (after you made the owner account)
#   assistant.sh calendar   creates the "Assistant" calendar in Radicale
#   assistant.sh bot        gives the Telegram bot its inbox and Whisper keys
#   assistant.sh test TEXT  sends TEXT to the inbox and prints the answer
#   assistant.sh export     saves the workflows from n8n back into the repo
set -euo pipefail

dir="$(cd "$(dirname "$0")/.." && pwd)"

secret() { # namespace name key
  kubectl -n "$1" get secret "$2" -o jsonpath="{.data.$3}" | base64 -d
}
n8n() { kubectl -n ai exec -i deploy/n8n -- "$@"; }
super() { # psql as the postgres superuser over the pod's local socket
  kubectl -n database exec -i deploy/postgres -- psql -U postgres -v ON_ERROR_STOP=1 -q "$@"
}

cmd_db() {
  if ! kubectl -n ai get secret n8n-secret >/dev/null 2>&1; then
    read -rsp "Radicale password of user alex: " radicale; echo
    read -rsp "Open WebUI API key for Whisper (sk-...): " whisper; echo
    kubectl -n ai create secret generic n8n-secret \
      --from-literal=N8N_ENCRYPTION_KEY="$(openssl rand -hex 32)" \
      --from-literal=N8N_DB_PASSWORD="$(openssl rand -hex 24)" \
      --from-literal=ASSISTANT_DB_PASSWORD="$(openssl rand -hex 24)" \
      --from-literal=INBOX_KEY="$(openssl rand -hex 32)" \
      --from-literal=RADICALE_PASSWORD="$radicale" \
      --from-literal=WHISPER_KEY="$whisper"
    echo "Copy N8N_ENCRYPTION_KEY from n8n-secret into the USB vault."
  fi
  for db in n8n assistant; do
    key="$(tr '[:lower:]' '[:upper:]' <<<"$db")_DB_PASSWORD"
    pw="$(secret ai n8n-secret "$key")"
    if [ -z "$(super -Atc "SELECT 1 FROM pg_roles WHERE rolname = '$db'")" ]; then
      super <<<"CREATE ROLE $db LOGIN PASSWORD '$pw';"
    fi
    if [ -z "$(super -Atc "SELECT 1 FROM pg_database WHERE datname = '$db'")" ]; then
      super <<<"CREATE DATABASE $db OWNER $db;"
    fi
  done
  { echo "SET ROLE assistant;"; cat "$dir/db/schema.sql"; } | super -d assistant
  echo "Databases n8n and assistant are ready."
}

cmd_import() {
  # Values travel through the environment and stdin, never the command line.
  PG="$(secret ai n8n-secret ASSISTANT_DB_PASSWORD)" \
  INBOX="$(secret ai n8n-secret INBOX_KEY)" \
  RADICALE="$(secret ai n8n-secret RADICALE_PASSWORD)" \
  LLM="$(secret ai ik-llama-secret API_KEY)" \
  TELEGRAM="$(secret reminder reminder-secret BOT_TOKEN)" \
  python3 -c '
import json, os
e = os.environ
bearer = lambda v: {"name": "Authorization", "value": "Bearer " + v}
print(json.dumps([
  {"id": "assistantPg000001", "name": "Assistant DB", "type": "postgres", "data": {
    "host": "postgres.database.svc.cluster.local", "port": 5432, "ssl": "disable",
    "database": "assistant", "user": "assistant", "password": e["PG"]}},
  {"id": "assistantLlm00001", "name": "ik-llama key", "type": "httpHeaderAuth", "data": bearer(e["LLM"])},
  {"id": "assistantInbox001", "name": "Inbox key", "type": "httpHeaderAuth", "data": bearer(e["INBOX"])},
  {"id": "assistantCal00001", "name": "Radicale", "type": "httpBasicAuth", "data": {
    "user": "alex", "password": e["RADICALE"]}},
  {"id": "assistantTg000001", "name": "Telegram bot", "type": "telegramApi", "data": {
    "accessToken": e["TELEGRAM"], "baseUrl": "https://api.telegram.org"}},
]))' | n8n n8n import:credentials --input=/dev/stdin
  for wf in inbox:assistantInbox01 reminders:assistantRemind01; do
    n8n n8n import:workflow --input=/dev/stdin < "$dir/workflows/${wf%%:*}.json"
    n8n n8n publish:workflow --id="${wf##*:}" </dev/null
  done
}

cmd_calendar() {
  secret ai n8n-secret RADICALE_PASSWORD | n8n node -e '
    const pw = require("fs").readFileSync(0, "utf8");
    fetch("http://radicale-svc.radicale.svc.cluster.local/alex/assistant/", {
      method: "MKCALENDAR",
      headers: { authorization: "Basic " + Buffer.from("alex:" + pw).toString("base64"), "content-type": "application/xml" },
      body: `<?xml version="1.0"?><C:mkcalendar xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:set><D:prop><D:displayname>Assistant</D:displayname></D:prop></D:set></C:mkcalendar>`,
    }).then((r) => {
      const text = { 201: "Calendar created.", 409: "Calendar already exists.", 401: "Wrong Radicale password." }[r.status];
      console.log(text ?? "Radicale answered HTTP " + r.status);
      process.exit(r.status === 201 || r.status === 409 ? 0 : 1);
    });'
}

cmd_bot() {
  # Through stdin, so the keys do not show up in the process list.
  kubectl -n reminder patch secret reminder-secret --patch-file=/dev/stdin <<EOF
{"data":{"INBOX_KEY":"$(kubectl -n ai get secret n8n-secret -o jsonpath='{.data.INBOX_KEY}')","WHISPER_KEY":"$(kubectl -n ai get secret n8n-secret -o jsonpath='{.data.WHISPER_KEY}')"}}
EOF
  kubectl -n reminder rollout restart deploy/reminder
}

cmd_test() {
  [ $# -gt 0 ] || { echo "usage: assistant.sh test TEXT" >&2; exit 1; }
  chat="$(secret reminder reminder-secret ALLOWED_CHAT_IDS | cut -d, -f1)"
  { secret ai n8n-secret INBOX_KEY; echo; echo "$chat"; echo "$*"; } | n8n node -e '
    const [key, chat, ...text] = require("fs").readFileSync(0, "utf8").trimEnd().split("\n");
    const start = Date.now();
    fetch("http://127.0.0.1:5678/webhook/inbox", {
      method: "POST",
      headers: { authorization: "Bearer " + key, "content-type": "application/json" },
      body: JSON.stringify({ chat_id: Number(chat), text: text.join("\n") }),
    }).then(async (r) => {
      const body = await r.text();
      let reply; try { reply = JSON.parse(body).reply; } catch {}
      console.log(`HTTP ${r.status}, ${((Date.now() - start) / 1000).toFixed(1)} s\n${reply ?? body}`);
    });'
}

cmd_export() {
  for wf in inbox:assistantInbox01 reminders:assistantRemind01; do
    n8n sh -c "n8n export:workflow --id=${wf##*:} --pretty --output=/tmp/wf.json >&2 && cat /tmp/wf.json" \
      </dev/null > "$dir/workflows/${wf%%:*}.json.new"
    mv "$dir/workflows/${wf%%:*}.json.new" "$dir/workflows/${wf%%:*}.json"
  done
}

case "${1:-}" in
  db|import|calendar|bot|test|export) c="cmd_$1"; shift; "$c" "$@" ;;
  *) sed -n '2,11p' "$0"; exit 1 ;;
esac
