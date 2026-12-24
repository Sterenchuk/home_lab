# Secrets

Goal: one passphrase you remember opens everything, and that still works after
the house and every server in it are gone.

- [X] S1  USB password vault (KeePassXC on 8 GB USB drives)   [free]
  Depends on: nothing. Do this first.
  Why: the disaster copy of every password, key and recovery code. Vaultwarden
  (S4) runs in the cluster and burns with it; the USB doesn't.
  Steps:
  - Pick a passphrase you can remember: 6+ random words (diceware). This is the
    only thing you must memorize.
  - Create a KeePassXC database (`vault.kdbx`) with Argon2id and a high unlock
    time (2–3 s). Password only, no key file, so the passphrase alone opens it.
  - Put on each USB: `vault.kdbx`, KeePassXC AppImage (Linux) and the portable zip
    (Windows), plus a `README.txt` saying what this is and how to open it.
  - Store in the vault:
    - every service and account password
    - sealed-secrets key file as an attachment (from S2)
    - restic repo password (from B1), and later the cloud storage login (BC1)
    - SSH private keys for the nodes
    - 2FA recovery codes (GitHub, email, Tailscale, Cloudflare, Hetzner/B2)
    - Tailscale and router admin logins
    - age keys, if SOPS is ever added
  - Make **two** USBs: one at home, one in another building (work drawer, a
    family member, a bank box). The one at home burns with the house. The second
    one is free offsite storage for the secrets, without any server.
  - Optional: the passphrase on paper in a sealed envelope, kept with the second
    USB, in case you forget it.

- [ ] S1a Refresh the USBs every 6 months   [free, recurring]
  Depends on: S1
  Why: flash drives lose data when unpowered for years, and the vault goes stale.
  Copy the current `vault.kdbx` onto both, open each to check it unlocks,
  update the KeePassXC binaries.

- [ ] S2  Export the sealed-secrets key once and stop key rotation   [free]
  Depends on: S1 (somewhere safe to put it)
  Why: losing this key means losing every SealedSecret in the repo.
  - In `roles/master/base/help.sh`, add `--set-string keyrenewperiod=0` to the
    `helm install sealed-secrets` line so the key never rotates and one export
    stays valid for good. On the running cluster, apply the same with
    `helm upgrade --reuse-values --set-string keyrenewperiod=0`.
  - Export:
    ```
    kubectl get secret -n kube-system \
      -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml \
      > sealed-secrets-key.yaml
    ```
  - Put the file in the vault (S1) and at `~/.secrets/sealed-secrets-key.yaml`
    on the laptop. Never in git.

- [ ] S3  Auto-restore the key on reinstall   [free]
  Depends on: S2
  Why: you reinstall the cluster sometimes; this stops it being a manual step.
  In `roles/master/base/help.sh`, before `helm install sealed-secrets`:
  ```bash
  KEY=~/.secrets/sealed-secrets-key.yaml   # never in git
  [ -f "$KEY" ] && kubectl apply -f "$KEY"
  ```
  The controller picks up the existing key at startup, so every SealedSecret in
  the repo decrypts again with no resealing.
  Test: reinstall on a spare node or kind cluster, check a SealedSecret unseals.

- [ ] S4  Vaultwarden, Tailscale-only access, zotac   [free]
  Depends on: S1. Add its data to B1 when deployed.
  Why: day-to-day password manager on phone and browser. Replaces the old
  "Password manager" pod idea.
  Keep the USB vault as the disaster copy: export Vaultwarden (Bitwarden JSON,
  encrypted) and import into KeePassXC as part of S1a.
