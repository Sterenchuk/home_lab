# CI/CD — self-hosted GitHub Actions runners

- [ ] C1  Check which repos are public   [free]
  Depends on: nothing
  Why: attach self-hosted runners to private repos only (fork PRs could run code
  on the cluster).

- [ ] C2  Decide: ARC on the cluster vs a plain `actions/runner` on one node   [free]
  Depends on: C1
  ARC is isolated and ephemeral; a plain runner is simpler and always on, not isolated.

- [ ] C3  Actions Runner Controller (ARC)   [free]
  Depends on: C2 (if ARC is chosen)
  Install `gha-runner-scale-set-controller` + one `gha-runner-scale-set` per repo
  via a Flux HelmRelease (outbound only, ephemeral runner pods).

- [ ] C4  `act` (nektos/act): run workflow YAML locally in Docker before pushing   [free]
  Depends on: nothing
