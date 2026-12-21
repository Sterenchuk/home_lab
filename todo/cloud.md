# Cloud (paid, later)

Do these once there's income for them. Nothing at home depends on this file.

- [ ] BC1  Offsite backup: copy the local restic repo to cloud storage   [paid ~€4/month]
  Depends on: B1 (local restic repo), S1 (storage login in the USB vault)
  Why: the only copy that survives a fire, flood or theft that takes the house.
  - Storage: Hetzner Storage Box BX11 (1 TB, ~€4/month, EU, no download fees, so
    a full restore costs nothing extra). Fallback: Backblaze B2 (~$6/TB/month).
  - `restic copy` from the zotac repo to the Storage Box over SFTP, nightly.
    restic encrypts before upload; the provider can't read the data.
  - Free tiers (R2/B2 10 GB) are too small for Immich and ownCloud files.
  - Once it runs, B4 (cold disk) becomes optional.

- [ ] BC2  Test a restore from the cloud copy   [free once BC1 runs]
  Depends on: BC1
  Restore from the Storage Box onto a laptop, not from the zotac disks, to prove
  the fire scenario works.

- [ ] LC1  Small cloud VPS with WireGuard VPN   [paid ~€4/month]
  Depends on: nothing
  Hetzner is cheaper than AWS for always-on. Same box later relays mail (LC2).

- [ ] LC2  Mail server with own domain: Stalwart   [paid: domain]
  Depends on: LC1 (relay; home IPs have port 25 blocked + blacklisted)
  Keep real email elsewhere while learning.
