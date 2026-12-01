# BE1 Shop: online-shop setup and resource budget

**Status:** deployed, not yet applied | **Date:** 2026-11-29 | **Manifests:** [`roles/master/backend/shop/`](../../roles/master/backend/shop/) | **Images:** [online-shop](https://github.com/) backend+frontend, built by its own `deploy.yaml` workflow

---

## What it is

The online shop (NestJS backend + Next.js frontend, Postgres, Stripe) running
as its own namespace, `online-shop`. Two deployments, each with its own
Service, HorizontalPodAutoscaler and PodDisruptionBudget, behind one Traefik
Ingress. A separate `online_shop` Postgres role+database (not the shared
`postgres` superuser) on the existing [Postgres](../../roles/master/db/postgres/)
instance in the `database` namespace.

## How it's set up

```text
roles/master/backend/shop/
├── namespace.yaml          online-shop namespace
├── ingress.yaml            shop.sansesdevelopment.uk → / frontend, /shop backend
├── kustomization.yaml      everything below, minus seed-job.yaml
├── backend/
│   ├── deployment.yaml     NestJS, port 3001, /shop/health probes
│   ├── service.yaml, hpa.yaml (1-4 replicas), pdb.yaml
│   ├── configmap.yaml      NODE_ENV, BE_PORT, CLIENT_URL, ...
│   └── secret.yaml         JWT / SMTP / Stripe keys - fill in by hand
├── frontend/
│   ├── deployment.yaml     Next.js standalone server, port 3000
│   ├── service.yaml, hpa.yaml (1-4 replicas), pdb.yaml
│   └── configmap.yaml      no runtime secrets needed (NEXT_PUBLIC_* is baked at build time)
└── db/
    ├── secret.yaml         online_shop role creds + DATABASE_URL - fill in by hand
    ├── seed-job.yaml        one-off `prisma db seed` - NOT in kustomization.yaml (Jobs are immutable, GitOps would error on resync)
    └── scripts/
        ├── create-shop-db.sh   creates the online_shop role + database
        └── remove-shop-db.sh   drops them
```

`clusters/homelab/apps/shop.yaml` is the Flux `Kustomization` that points
Flux at this folder, and `shop-images.yaml` auto-bumps both deployments to
the newest semver tag `online-shop`'s own CI pushes to Docker Hub — same
mechanism as [reminder](../reminder-gitops-alerting.md), but filtered on
semver instead of `build-N-sha`.

Request flow: Cloudflare Tunnel → Traefik → Ingress `online-shop` → Service
(`online-shop-backend` or `online-shop-frontend`, picked by path) → one of
that Deployment's pods. Backend pods talk to Postgres at
`postgres.database.svc.cluster.local:5432/online_shop` with their own
credentials.

## Resource budget

Every pod has both a **request** (guaranteed, counted against the node's
allocatable capacity when scheduling) and a **limit** (the hard ceiling —
above it the container gets OOM-killed or CPU-throttled). Both HPAs cap at 4
replicas, chosen so `4 × 500Mi limit = 2Gi` per service, matching the spec
this was built against.

| Component | Replicas | Request (CPU / Mem) | Limit (CPU / Mem) | At max replicas (limit) |
|---|---:|---|---|---|
| shop-backend | 1–4 (HPA, 70% CPU) | 200m / 256Mi | 500m / 500Mi | 2 / 2Gi |
| shop-frontend | 1–4 (HPA, 70% CPU) | 200m / 256Mi | 500m / 500Mi | 2 / 2Gi |
| redis (cache, same session) | 1–3 (HPA, 70% CPU) | 100m / 128Mi | — / 512Mi | 0.3-ish / 1.5Gi |
| postgres (already running) | 1 (fixed) | — / 256Mi | — / 1Gi | — / 1Gi |

**Steady state** (1 replica each, the common case): ~0.5 CPU, ~900Mi RAM
requested; ~1Gi+512Mi+1Gi+500Mi = **~3Gi RAM** if every limit were hit at once.

**Full scale-out** (all HPAs maxed, worst case): ~2.3 CPU requested,
~1.4Gi RAM requested; **~6.5Gi RAM** if every limit were hit at once.

### Against actual cluster capacity

| Node | RAM | ~80% usable (20% reserved for OS/k3s/kubelet) |
|---|---:|---:|
| L590 | 16 GB | ~12.8 GB |
| Zotac | 8 GB | ~6.4 GB |
| MacBook | 16 GB | ~12.8 GB |
| **Total** | **40 GB** | **~32 GB** |

Even worst-case (~6.5Gi) is roughly a fifth of usable cluster RAM, and that's
shared with everything else already running (Immich, Nextcloud, ownCloud,
monitoring, Ollama, homepage, reminder...). The real constraint in practice is
likely to be Zotac's 8GB node specifically, since backend/frontend/redis/postgres
are all pinned (via nodeSelector/affinity) to run on it or the small set of
nodes that include it — check `kube_node_status_allocatable` for Zotac
specifically before scaling other apps onto it too.

### Memory limit share (worst case, all HPAs maxed)

```mermaid
pie showData
    title Memory limit ceiling by component (worst case)
    "shop-backend (2Gi)" : 2048
    "shop-frontend (2Gi)" : 2048
    "redis (1.5Gi)" : 1536
    "postgres (1Gi)" : 1024
```

## Known gaps / follow-ups

- `dockerhub` imagePullSecret must exist in the `online-shop` namespace (it only exists in the namespaces that already used it).
- `backend/secret.yaml` and `db/secret.yaml` are placeholders — nothing runs until they're filled in and `create-shop-db.sh` has been run.
- Flux needs a pushed semver tag (`backend/VERSION` / `frontend/VERSION`) before `shop-images.yaml` has anything to pick up.
- See [`mistakes.md`](../mistakes.md) for the bugs found in the original base template.
