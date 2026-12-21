# Platform

- [ ] P1  Own image registry: Harbor on the macbook   [free]
  Depends on: nothing
  Retention policy to auto-delete old tags, replication to Docker Hub,
  pull-through cache for Docker Hub rate limits. CI pushes to both.

- [ ] P2  Postgres via CloudNativePG   [free]
  Depends on: B2 (the main DB migrates here; have a tested restore first)
  Primary on l590 (NVMe), streaming replica on zotac. Barman needs S3-style
  storage: MinIO on the zotac backup disk now, BC1 cloud storage later.
  Migrate the main DB (currently zotac, `db/postgres`).
  Note: Immich uses its own Postgres 14 + vectorchord on the macbook
  (`files/immich/deployment-db.yaml`) and can't read from replicas. If Immich is
  slow, move its DB to l590 instead.

- [ ] P3  Renovate for image-update PRs   [free]
  Depends on: nothing

- [ ] P4  Authentik (SSO)   [free]
  Depends on: 10+ apps running. Add its database to B1 when deployed.
