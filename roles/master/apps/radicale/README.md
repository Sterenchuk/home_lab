# Radicale (V5) — calendar + contacts

CalDAV/CardDAV at https://calendar.sansesdevelopment.uk. Data on a local-path PVC on the macbook.

## Before the first deploy: the users Secret

Run on a machine with kubectl + kubeseal (htpasswd is in `apache2-utils` / `httpd-tools`):

```bash
htpasswd -nbB alex 'CHANGE-ME' > users
kubectl create secret generic radicale-users -n radicale \
  --from-file=users=users --dry-run=client -o yaml \
  | kubeseal --format yaml > roles/master/apps/radicale/sealed-secret.yaml
rm users
```

Then uncomment `sealed-secret.yaml` in `kustomization.yaml`.

## Phone / laptop

- iOS: Settings → Calendar → Accounts → Add CalDAV, server `calendar.sansesdevelopment.uk`, same again for CardDAV under Contacts.
- Android: DAVx⁵ with base URL `https://calendar.sansesdevelopment.uk/`.

## Backup

Add `/data/collections` (PVC `radicale-pvc`) to B1.
