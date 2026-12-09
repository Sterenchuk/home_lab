# Mistakes

A running log of my own mistakes in this repo's manifests — caught during
review, not found by Kubernetes rejecting anything at apply time. Kept here so
I stop repeating them. Newest first.

## 2026-11-29 — `roles/master/backend/shop/backend/`

Found while building the frontend + Stripe + env vars on top of my own
backend base template.

| File | What I wrote | What was wrong | What it should be |
|---|---|---|---|
| `deployment.yaml` | `nodeSelector: { kubernetes.io/hostname: [zotac, l590, macbook] }` | `nodeSelector` matches exact key=value pairs — it can't take a list for one key. This would have failed to schedule on any node, since no node's hostname literally equals a YAML list. | `affinity.nodeAffinity` with a `matchExpressions` term, `operator: In`, `values: [zotac, l590, macbook]` — that's the actual "any of these nodes" rule. |
| `deployment.yaml` | `env:` placed as a key under the `ports:` list item (nested inside the `containerPort: 3001` entry) | Invalid structure — `env` belongs on the container, as a sibling of `ports`, not inside one port entry. | Move `env`/`envFrom` up one level, directly under the container (alongside `image`, `ports`, `resources`). |
| `service.yaml` | `selector: { app: online-shop }` | Deployment's pod label is `app: online-shop-backend`. A Service with a mismatched selector silently matches zero pods — it comes up with no endpoints and every request to it just hangs/fails, no error anywhere. | Selector must equal the pod template's label exactly: `app: online-shop-backend`. |
| `pdb.yaml` | `selector: { app: backend }`, no `namespace:` | Same mismatch as the Service, plus a missing namespace meant it would land in `default` unless `-n` was passed at apply time. | `selector: { app: online-shop-backend }` + explicit `namespace: online-shop`. |
| `namespace.yaml`, `ingress.yaml`, `kustomization.yaml` | empty files | These existed as 0-byte placeholders. Nothing referenced them, and there was no `clusters/homelab/apps/shop.yaml` Flux `Kustomization` at all — the whole app was never actually wired into GitOps, so none of this had ever been applied to the cluster. | Filled in, plus added the missing Flux `Kustomization` (`shop.yaml`) and image automation (`shop-images.yaml`). |

**Why this class of bug is dangerous:** a selector mismatch or a malformed
field doesn't error at `kubectl apply` time the way a YAML syntax error would
— `nodeSelector` with a bad value and a Service with a wrong selector are both
*valid* Kubernetes objects, they just don't do what you meant. The pod either
won't schedule or the Service comes up empty, and the only symptom is "it's
not working," with no line number to go chase. Worth a second look at every
`selector:` block against the actual pod `labels:` before applying.
