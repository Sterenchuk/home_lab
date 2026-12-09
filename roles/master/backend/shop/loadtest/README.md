# Shop load test (k6) + autoscaling watch

Drives the online shop with realistic traffic so you can watch both HPAs
scale up, back down, and up again. Everything here is applied by hand, kept
out of Flux the same way `db/seed-job.yaml` is.

| File | What it does |
|---|---|
| `shop-loadtest.js` | k6 script: shoppers (backend API), browsers (frontend pages), registrations |
| `seed-users-job.yaml` | creates 200 verified users `loadtest-NNN@shop-loadtest.invalid` so k6 can log in |
| `k6-job.yaml` | runs k6 inside the cluster against the Services (no Cloudflare in the path) |
| `run.sh` | seeds users, uploads the script, starts the Job, follows its output |
| `watch-scaling.sh` | terminal view: HPA %, replicas, per-pod CPU/memory, 4Gi budget, scaling events |
| `../../../monitoring/monitoring-config/dashboards/online-shop-autoscaling.json` | Grafana dashboard "Online shop autoscaling" |

## Targets being tested

- Both HPAs: 1 to 6 replicas, scale out at **50%** CPU (of the 300m request, so ~150m per pod on average).
- Every pod: CPU request 300m / limit **1 core**, memory request 256Mi / limit **500Mi**.
- Backend + frontend at full scale: requests 12 × 256Mi = 3Gi (under 4Gi); limits 12 × 500Mi = ~6Gi worst case.
  The first run used ~0.7Gi in real memory for all 8 pods.

## Run it

From a machine with kubectl access to the cluster:

```bash
cd roles/master/backend/shop/loadtest
./run.sh                    # ~45 min (default)
./run.sh --time-scale 0.5   # ~23 min
./run.sh --time-scale 1.33  # ~60 min
./run.sh --peak 120 --web-peak 80   # heavier, if 80/50 doesn't max the HPAs
./run.sh --stop             # end it early
```

In a second terminal: `./watch-scaling.sh` (add `5 scale.csv` to log a CSV too).
In Grafana: dashboard **Online shop autoscaling** (needs this repo pushed so Flux picks up the ConfigMap).

Before the first run: the shop seed (`db/seed-job.yaml`) must have run so products exist,
and `kubectl top pods -n online-shop` must work (run.sh checks both).

## The load shape (TIME_SCALE=1)

```
VUs
120%|                          ______
100%|        ________         |      |
    |       /        |        |      |
    |      /         |        |      |
  5%|  ___/          |________|      |__________
    +--------------------------------------------- min
    0  2   7        15 16    25 27  33 34       44 45
       ramp  hold   drop idle   spike   cool-down
```

The 9 and 10 minute idle stretches are longer than the HPA's 5 minute
scale-down window, so you see pods removed after each wave.

## What each virtual user does

**Shoppers** (logged in, one seeded user per VU), every iteration:
- 50% `GET /auth/me`; 70% `GET /categories` (30% of those also `/categories/:id/children`)
- 1-3 pages of `GET /products` with random sort, offset, category, price range, name search
- 60% one of best-sellers / top-rated / featured
- 1-3 product pages: `GET /products/:id`, 50% its images, 50% its reviews
- 35% cart: `POST /cart/items` 1-3 times, `GET /cart`, 20% change or remove a line;
  half of those carts are abandoned, half check out with `POST /orders`
  (address created once per user); 90% of orders are cancelled again so stock comes back
- 25% order history `GET /orders` (+ one `GET /orders/:id`); 10% `GET /shipping-addresses`
- 1-4 s think time between steps

**Browsers** (anonymous): 2-5 page views of `/`, `/shop`, login/register/cart/orders/settings
pages or `/shop/products/:id`, then the `_next/static` chunks the page links to
(20% of visitors arrive with an empty cache), and 30% of views also fetch the RSC payload.

**Registrations**: `POST /auth/register` once a minute with an `@shop-loadtest.invalid` address.

Never called: `/orders/:id/pay` and payment-method writes (both talk to Stripe), admin routes.

## Things to know

- **Login uses argon2** with its default 64MiB per hash. Logins happen once per VU
  (and every 12 min), but a burst at ramp-up can push a 500Mi backend pod toward its limit.
  Watch the "Restarts / OOM kills" panel.
- **Postgres is shared** with your other apps and has a 1Gi limit. If other apps slow
  down during the peak, lower `--peak`.
- **Every register sends a real mail** that bounces (~45 per default run).
  `--register-per-min 0` turns registrations off.
- Seeded and registered test users stay in the database after the run.
  To see how many: `SELECT count(*) FROM "User" WHERE email LIKE '%@shop-loadtest.invalid';`
- Thresholds (5% errors, p95 < 1.5 s) are reported in the k6 summary. A red threshold
  marks the Job failed but never stops the run early.
- Clean up the k6 objects:
  `kubectl delete job,configmap -n online-shop -l app=online-shop-loadtest; kubectl delete configmap -n online-shop online-shop-loadtest-script online-shop-loadtest-env`
