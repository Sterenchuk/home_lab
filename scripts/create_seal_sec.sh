#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") <secret-name> <namespace>

Creates a SealedSecret with one random key "secret" (64 hex chars) and writes it to
roles/master/apps/<namespace>/<secret-name>.yaml

Arguments:
  secret-name   name of the Secret, e.g. searxng-secret
  namespace     namespace of the app; also the folder under roles/master/apps/

Example:
  $(basename "$0") searxng-secret searxng

Needs kubectl, kubeseal and openssl, plus access to the cluster's sealed-secrets controller.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 1
fi

secret_name="$1"
namespace="$2"

# Paths relative to the repo root, so the script works from any directory.
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
out_dir="$repo_root/roles/master/apps/$namespace"

if [[ ! -d "$out_dir" ]]; then
  echo "No app folder: $out_dir" >&2
  exit 1
fi

echo "Creating sealed secret $secret_name in namespace $namespace"
kubectl create secret generic "$secret_name" -n "$namespace" \
  --from-literal=secret="$(openssl rand -hex 32)" \
  --dry-run=client -o yaml \
  | kubeseal --format yaml > "$out_dir/$secret_name.yaml"

echo "Written: $out_dir/$secret_name.yaml"
