# Assistant: todos, events, reminders

```
Telegram ─> reminder bot ─(voice: Whisper in Open WebUI)─> n8n /webhook/inbox
                                                             │ ik-llama: words -> actions
                                                             │ code checks them
                                                             ├─> Postgres `assistant`
                                                             └─> Radicale, calendar "Assistant"
n8n every 5 min: due reminders ─> Telegram        n8n 21:00: recap ─> Telegram
```

- `workflows/`: the two n8n workflows. `db/schema.sql`: tables and the functions that change them.
- An event goes to the calendar if the message says so ("в календар", "to calendar")
  or if it is an event with a day and a clock time in the message.
- Events are announced one hour ahead, todos when they are due (no time given: 09:00).
- `/add`, `/weekdays`, `/once` and `/list` stay in the bot's own SQLite. Repeating
  reminders live only there.
- Todos are separate per Telegram chat, but every chat in `ALLOWED_CHAT_IDS`
  writes to the one calendar of user `alex`.

## Deploy

Needs: Radicale running with user `alex`, and an Open WebUI API key
(Settings > Account), which can be the one already in `open-webui-users`.

```bash
A=roles/master/ai/n8n/scripts/assistant.sh
$A db                             # asks for the Radicale password and the API key
kubectl apply -k roles/master/ai  # restarts ik-llama and Open WebUI too
kubectl -n ai get pods -w         # wait until n8n and ik-llama are 1/1
```

Open n8n over Tailscale (on l590, tailnet only), then make the owner account right away:

```bash
sudo tailscale serve --bg --https=5678 \
  http://$(kubectl -n ai get svc n8n -o jsonpath='{.spec.clusterIP}'):5678
tailscale serve status            # prints the address
```

```bash
$A import
$A calendar
$A test купити хліб завтра
$A test в календар: дантист пт 10:00
$A bot                            # after the new bot image is running
```

Open WebUI keeps saved settings over the env. If chat does not show the model, set
Admin > Settings > Connections to `http://ik-llama.ai.svc.cluster.local:8080/v1`.

## Change a workflow

Edit it in n8n, publish, then `$A export` and commit. `$A import` goes the other way
and overwrites what is in n8n.

## Backup

Databases `n8n` and `assistant` are covered by the nightly dump of every database
(suspended until the new backup location is set). `N8N_ENCRYPTION_KEY` goes in the USB vault.
