#!/usr/bin/env bash
# Starts the in-cluster k6 load test for the online shop.
# Run on a machine with kubectl access to the homelab cluster, from this folder.
#
#   ./run.sh                          ~45 min, 80 shopper VUs, 50 browser VUs at peak
#   ./run.sh --time-scale 0.5         ~23 min
#   ./run.sh --time-scale 1.33        ~60 min
#   ./run.sh --peak 120 --web-peak 80 heavier
#   ./run.sh --no-seed                skip (re)seeding the load-test users
#   ./run.sh --stop                   delete the running test
#
# Watch it scale in a second terminal: ./watch-scaling.sh
set -euo pipefail
cd "$(dirname "$0")"

NS=online-shop
PEAK=80
WEB_PEAK=50
TIME_SCALE=1
REGISTER_PER_MIN=1
CANCEL_RATE=0.9
POOL_SIZE=200
SEED=1

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --peak) PEAK="$2"; shift 2 ;;
    --web-peak) WEB_PEAK="$2"; shift 2 ;;
    --time-scale) TIME_SCALE="$2"; shift 2 ;;
    --register-per-min) REGISTER_PER_MIN="$2"; shift 2 ;;
    --cancel-rate) CANCEL_RATE="$2"; shift 2 ;;
    --no-seed) SEED=0; shift ;;
    --stop)
      kubectl delete job online-shop-loadtest -n "$NS" --ignore-not-found
      exit 0 ;;
    -h|--help) usage ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done

echo "==> pre-flight"
kubectl get hpa -n "$NS" online-shop-backend online-shop-frontend
if ! kubectl top pods -n "$NS" >/dev/null 2>&1; then
  echo "!! 'kubectl top' fails: metrics-server is not answering, so the HPAs can't scale. Fix that first." >&2
  exit 1
fi

if [[ "$SEED" == 1 ]]; then
  echo "==> seeding $POOL_SIZE verified load-test users"
  kubectl delete job online-shop-loadtest-seed -n "$NS" --ignore-not-found
  sed "s/value: '200'/value: '$POOL_SIZE'/" seed-users-job.yaml | kubectl apply -f -
  kubectl wait --for=condition=complete job/online-shop-loadtest-seed -n "$NS" --timeout=300s
  kubectl logs -n "$NS" job/online-shop-loadtest-seed | tail -3
fi

echo "==> uploading script + settings"
kubectl create configmap online-shop-loadtest-script -n "$NS" \
  --from-file=shop-loadtest.js --dry-run=client -o yaml | kubectl apply -f -
kubectl create configmap online-shop-loadtest-env -n "$NS" \
  --from-literal=SHOP_PEAK_VUS="$PEAK" \
  --from-literal=WEB_PEAK_VUS="$WEB_PEAK" \
  --from-literal=TIME_SCALE="$TIME_SCALE" \
  --from-literal=REGISTER_PER_MIN="$REGISTER_PER_MIN" \
  --from-literal=CANCEL_RATE="$CANCEL_RATE" \
  --from-literal=POOL_SIZE="$POOL_SIZE" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "==> starting k6 (peak $PEAK shoppers / $WEB_PEAK browsers, time scale $TIME_SCALE)"
kubectl delete job online-shop-loadtest -n "$NS" --ignore-not-found
kubectl apply -f k6-job.yaml
kubectl wait --for=condition=ready pod -l job-name=online-shop-loadtest -n "$NS" --timeout=180s
echo "==> following k6 output (Ctrl-C stops following, not the test; ./run.sh --stop ends it)"
kubectl logs -n "$NS" job/online-shop-loadtest -f
