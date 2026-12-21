# AI workflows (l590)

- [ ] A1  Ollama: `qwen3.6:35b-a3b`   [free]
  Depends on: nothing
  MoE, ~8x faster than dense 27B on CPU. Benchmark Q4 vs UD-Q3_K_XL with
  `ollama run --verbose`; `"think": false` in API calls.

- [ ] A2  Try ik_llama.cpp vs Ollama with `llama-bench`   [free]
  Depends on: A1 (baseline numbers)
  Claimed faster MoE on CPU; unverified on i7-8565U (no AVX-512).

- [ ] A3  Voice + embeddings node: whisper.cpp (small) + embedding model on the macbook   [free]
  Depends on: nothing

- [ ] A4  News workflow   [free]
  Depends on: A1, V7 (SearXNG), O3 (ntfy) or Telegram
  CronJob → SearXNG/RSS → Ollama summary → Telegram/ntfy digest. Qdrant for
  "already seen" dedup.

- [ ] A5  Reminder bot v2   [free]
  Depends on: A1, A3 (voice)
  Full todos + reminders; create/update/snooze/complete via text and voice
  (Telegram voice → whisper → LLM → JSON action). Keep plain `/snooze 1h`-style
  commands as fallback.
