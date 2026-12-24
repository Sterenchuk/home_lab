# Learning labs

The VPS and mail server moved to [cloud.md](cloud.md) as LC1 and LC2.

- [ ] L1  k3s HA: 3 server nodes with embedded etcd across l590 / macbook / new Xeon server (H1)   [free]
  Depends on: B2 (rebuilding the control plane risks the cluster; have a tested restore)
  No Proxmox needed for this.

- [ ] L2  Proxmox lab   [free]
  Depends on: H1 (new Xeon server), or a spare disk / nested VM before that
  It wipes the host, so not on a live node until the plan is proven.
  Network: takes over zotac's slot (10.10.10.231 cable, 192.168.0.241 Wi-Fi,
  10.99.0.231 home IP, AS 65231). l590's FRR peers are kept for it.

- [ ] L3  Terraform for Proxmox (IaC lab)   [free]
  Depends on: L2
  Why: create and destroy VMs from code instead of by hand, so labs are repeatable.
  - Provider `bpg/proxmox`, with an API token for a dedicated `terraform@pve` user
    (token goes in the secrets vault, S1, never in git).
  - Cloud-init Ubuntu template VM, then VMs from `terraform apply`.
  - State: local first; later a remote backend (e.g. MinIO/S3 on the cluster).
  - Goal: one `terraform apply` brings up a throwaway k3s cluster of VMs; `destroy` removes it.
  - Code lives in `terraform/proxmox/` in this repo.
