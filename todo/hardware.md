# Hardware

## Urgent
- Looking for suitable PC, 

- [ ] H1  Replace the Zotac with a Xeon server for a virtualization lab   [paid ~server cost]
  Depends on: nothing (do it soon)
  Why: Zotac (i5-7200U, 2c/4t, 8 GB) is too small. The new box should have a Xeon
  with many cores and a lot of RAM, to run a real virtualization lab (unblocks L2 Proxmox).
  The Zotac is given away, so **everything on it moves to l590 / macbook first**.
  Backups are the exception: they may pause for a couple of days until the new server is up.

  What runs on the Zotac today (`nodeSelector`/affinity `zotac` in the repo):
  - [X] `db/postgres`: main DB with local-path data. Move with pg_dump → restore
        on l590 (NVMe, also the P2 primary plan). Shop and reminder use it.
  - [X] `db/redis`: move to l590 or macbook.
  - [X] `apps/reminder`: move to l590 or macbook.
  - [X] `files/nextcloud`: not in use. Decide: copy its PVC data off first, then drop it.
        Don't delete the PV until the data is safe.
  - [X] `backend/shop` frontend/backend: affinity lists zotac; remove zotac from the list
        (only touch shop when I say so).
  - [X] Backup CronJobs (`cron-jobs/backups`: psql, immich-photos, owncloud-files) write to
        the Zotac backup disks. They pause; move the disks to the new server and repin.
  - [X] Pods without a pin that land on zotac: check
        `kubectl get pods -A -o wide --field-selector spec.nodeName=zotac`.

  Cut-over:
  1. Move each item above, check it's healthy on its new node.
  2. `kubectl cordon zotac` → `kubectl drain zotac --ignore-daemonsets --delete-emptydir-data`.
  3. `kubectl delete node zotac`, uninstall the k3s agent, remove it from Tailscale.
  4. Wipe the Zotac's disks before giving it away (keep the backup disks).
  5. New server: install, join (k3s agent or Proxmox host + VMs), plug in backup disks,
     repin the backup CronJobs, then resume B1.

  Docs/todos to update after: NODES1-base.md, README ground rules (RAM budget),
  backups.md B1, platform.md P2, labs.md L1/L2.
