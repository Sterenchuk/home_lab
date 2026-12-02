#!/usr/bin/env bash
# Drops the `online_shop` database and role. Terminates active connections
# first so the DROP DATABASE doesn't fail while the backend is still running.
#
# Usage: ./remove-shop-db.sh
set -euo pipefail

ADMIN_PASSWORD=$(kubectl get secret postgres-secret -n database -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d)

kubectl exec -n database deploy/postgres -- env PGPASSWORD="$ADMIN_PASSWORD" psql -U postgres -v ON_ERROR_STOP=1 -c "
  SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'online_shop';
  DROP DATABASE IF EXISTS online_shop;
  DROP ROLE IF EXISTS online_shop;
"

echo "dropped database+role 'online_shop'."
