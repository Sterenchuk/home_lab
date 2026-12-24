# TODO

Planned work, one file per area. Pick any item whose dependencies are done.

> **URGENT:** [hardware.md](hardware.md) H1, replace the Zotac with a Xeon server.
> Everything on the Zotac must move to l590 / macbook first.

| File | Area |
|------|------|
| [hardware.md](hardware.md) | **Urgent:** Zotac out, Xeon virtualization server in |
| [secrets.md](secrets.md) | USB vault, sealed-secrets key, Vaultwarden |
| [backups.md](backups.md) | Local backups at home, restore tests |
| [cloud.md](cloud.md) | Paid, for later: offsite backup, VPS, mail |
| [observability.md](observability.md) | Logs, metrics retention, notifications |
| [services.md](services.md) | Small self-hosted apps and Google alternatives |
| [platform.md](platform.md) | Registry, Postgres, SSO, image updates |
| [ai.md](ai.md) | Ollama and AI workflows on l590 |
| [labs.md](labs.md) | VPS, k3s HA, Proxmox, mail server |
| [cicd.md](cicd.md) | Self-hosted GitHub Actions runners |
| [projects.md](projects.md) | Own apps to deploy |

## How each item is written

```
- [ ] ID  Title                       [free | paid ~cost]
  Depends on: IDs that must be done first (or "nothing")
  Why: one line
```

## Ground rules

- Everything runs at home for now. Paid cloud items live only in
  [cloud.md](cloud.md), and nothing at home depends on them.
- A new service that stores data gets added to **B1** (local backups) when it's
  deployed; it doesn't have to wait for anything.
- RAM budget: Ollama takes ~23 of l590's 32 GB, so heavy new services go on the
  macbook (16 GB). Zotac (8 GB, 2 cores) gets only small services.
- Known gap until BC1: a house fire takes every server and the zotac backup
  disks together. B4 (photos on a disk kept elsewhere) and the second USB (S1)
  cover the worst of it for free.

## Dependency map (main chain)

```
S1 USB vault ──┬──> S2 sealed-secrets key ──> S3 auto-restore in help.sh
               │
               └──> B1 local restic ──> B2 restore tests ──┬──> P2 CloudNativePG
                         │                                 └──> L1 k3s HA
                         ├──> B4 cold disk elsewhere (optional)
                         └ ─ ─> BC1 cloud copy (paid, later)
```
