#!/usr/bin/env bash
# Creates the dedicated `online_shop` role + database on the shared postgres
# instance (namespace: database) for the online-shop app, instead of reusing
# the postgres superuser. Run once, before deploying the backend.
#
# Usage: ./create-shop-db.sh <password-for-online_shop-role>
#
# Caveat: the password is interpolated into a SQL string below - avoid single
# quotes or backslashes in it.
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <password-for-online_shop-role>" >&2
  exit 1
fi

NEW_PASSWORD="$1"
ADMIN_PASSWORD=$(kubectl get secret postgres-secret -n database -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d)

kubectl exec -n database deploy/postgres -- env PGPASSWORD="$ADMIN_PASSWORD" psql -U postgres -v ON_ERROR_STOP=1 -c "
  CREATE ROLE online_shop WITH LOGIN PASSWORD '${NEW_PASSWORD}';
  CREATE DATABASE online_shop OWNER online_shop;
"

echo
echo "created role+database 'online_shop'."
echo "now set roles/master/backend/shop/db/secret.yaml's POSTGRES_PASSWORD and DATABASE_URL to:"
echo "  POSTGRES_PASSWORD: ${NEW_PASSWORD}"
echo "  DATABASE_URL: postgresql://online_shop:${NEW_PASSWORD}@postgres.database.svc.cluster.local:5432/online_shop"
