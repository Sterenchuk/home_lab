# Backups (at home, free)

Everything here stays in the house, on the zotac backup disks. The offsite copy
that survives a fire is in [cloud.md](cloud.md) as BC1, for later.

- [ ] B1  Local backups with restic on the zotac backup disks   [free]
  Depends on: S1 (the restic password goes in the USB vault)
  Why: one standard tool and one repo for every backup, instead of a mix.
  - restic repo on the zotac backup disk; nightly CronJob or systemd timer.
  - Retention: `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`.
  - Weekly `restic check`; alert to Telegram/ntfy on failure (see O3).
  - Replaces the old Duplicati idea.
  - Each new service that stores data gets added here when it's deployed.

- [ ] B2  Test a restore of each backup   [free]
  Depends on: B1
  Why: a backup that was never restored is not a backup.
  Restore each into a scratch namespace or folder and check it opens:
  - Postgres main (`db/postgres`)
  - Immich DB
  - Immich files
  - ownCloud files
  Write the restore commands into `docs/` as a runbook.

- [ ] B3  Restore drill every 6 months   [free, recurring]
  Depends on: B2
  Why: catch silent breakage (changed paths, full disks). Pair it with the USB
  refresh (S1a).

- [ ] B4  Optional: cold copy of the photos on a spare disk kept elsewhere   [free]
  Depends on: B1
  Why: free fire protection for the one thing you can't recreate, until BC1.
  `restic copy` to a spare external disk, then keep it with the second USB (S1)
  in another building. Refresh by hand every month or two.
