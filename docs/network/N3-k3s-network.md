# N3: k3s networking (move onto the home IPs)

**Status:** in progress (current state documented, move not started) | **Date:** 2026-11-22 | **Previous phase:** [N2 Wired LAN + failover](N2-LAN.md)

---

## Goal

- Understand and document how k3s uses the network on each node today.
- Move k3s from the Tailscale IPs to the home IPs (`10.99.0.x`), so it uses the cable → Wi-Fi → Tailscale failover from N2 and never notices a path change.

## Starting point (current state)

| Item                | Value                                                                                                                                           |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| k3s version         | `v1.37.1+k3s1`, containerd `2.3.4-k3s1`                                                                                                         |
| Topology            | 1 server (L590) + 2 agents (Zotac, MacBook)                                                                                                     |
| Datastore           | **SQLite** (`/var/lib/rancher/k3s/server/db/state.db`)                                                                                          |
| Where settings live | **flags in the systemd units** (`k3s.service`, `k3s-agent.service`); `/etc/rancher/k3s/config.yaml` on L590 only has `kubelet-arg: resolv-conf` |
| Node IPs            | Tailscale IPs, set with `--node-ip`                                                                                                             |
| Agents' server URL  | _(fill in: probably `https://<L590 Tailscale IP>:6443`)_                                                                                        |
| CNI                 | flannel, VXLAN backend (k3s default)                                                                                                            |
| Pod CIDR            | `10.42.0.0/16`: L590 `10.42.0.0/24`, Zotac `10.42.1.0/24`, MacBook `10.42.2.0/24`                                                               |
| Service CIDR        | `10.43.0.0/16`                                                                                                                                  |
| Pod MTU             | **1230**                                                                                                                                        |

Full flag list: _(fill in from `systemctl cat k3s` / `systemctl cat k3s-agent`, without the token)_

```
$ kubectl get nodes -o wide
NAME      STATUS   ROLES           INTERNAL-IP
l590      Ready    control-plane   100.x (Tailscale)
macbook   Ready    <none>          100.x (Tailscale)
zotac     Ready    <none>          100.x (Tailscale)
```

## How k3s uses the interfaces

### Interface map (same on every node, names from L590)

| Interface         | What it is                                                          | Used by k3s for                                                 |
| ----------------- | ------------------------------------------------------------------- | --------------------------------------------------------------- |
| `veth*`           | one virtual cable per pod, other end inside the pod (`eth0`)        | connects each pod to `cni0`                                     |
| `cni0`            | Linux bridge, holds the node's pod gateway (`10.42.0.1/24` on L590) | all pods on this node                                           |
| `flannel.1`       | VXLAN device (`vxlan id 1`, UDP `8472`), MTU 1230                   | pod traffic to **other** nodes                                  |
| `tailscale0`      | Tailscale (WireGuard), MTU 1280                                     | **today:** carries `flannel.1` traffic and the node/API traffic |
| `home0`           | dummy, home IP `10.99.0.x/32`                                       | **after the move:** node IP + flannel endpoint                  |
| `enp*` / `wl*`    | cable / Wi-Fi                                                       | underneath everything (via N2 routing)                          |
| `docker0`, `br-*` | Docker bridges                                                      | not k3s (separate Docker containers)                            |

Snapshot at time of writing: L590 has ~33 `veth`s (most pods run on the master), Zotac 3, MacBook 5.

### Pod to pod across nodes (today)

```mermaid
flowchart LR
    subgraph L590
        P1["Pod<br/>10.42.0.x"] --> V1["veth"] --> B1["cni0<br/>10.42.0.1"]
        B1 --> F1["flannel.1<br/>VXLAN encap"]
        F1 --> T1["tailscale0<br/>WireGuard encap"]
    end
    subgraph Zotac
        T2["tailscale0"] --> F2["flannel.1<br/>decap"] --> B2["cni0<br/>10.42.1.1"] --> V2["veth"] --> P2["Pod<br/>10.42.1.x"]
    end
    T1 -->|"cable / Wi-Fi / internet<br/>(whatever Tailscale finds)"| T2
```

1. The pod sends to `10.42.1.x`. Its default route is `cni0` (`10.42.0.1`).
2. The node routes `10.42.1.0/24` to `flannel.1`.
3. `flannel.1` wraps the packet in VXLAN (UDP 8472) addressed to Zotac's **Tailscale IP**. The forwarding entries show this:
   ```
   $ bridge fdb show dev flannel.1
   <mac> dst 100.x (Zotac)   self permanent
   <mac> dst 100.x (MacBook) self permanent
   ```
4. The VXLAN packet goes through `tailscale0` and gets wrapped **again** in WireGuard:
   ```
   $ ip -d link show flannel.1
   vxlan id 1 local 100.x (L590) dev tailscale0 ... dstport 8472
   ```
5. Zotac unwraps both layers and delivers to the pod through `cni0` and its `veth`.

**Why MTU 1230:** Tailscale carries 1280 bytes, VXLAN adds ~50 → 1230 left for pods. Double encapsulation (VXLAN inside WireGuard) is also why pod traffic is slower than it could be.

### Node / API traffic (today)

Agents reach the API server on L590 at its Tailscale IP, port 6443. kubelet, metrics and logs also use the node IPs, so they all go over `tailscale0`.

## Decision (planned)

| Setting               | Where  | Today                                        | After the move                                          |
| --------------------- | ------ | -------------------------------------------- | ------------------------------------------------------- |
| `--node-ip`           | all    | Tailscale IP                                 | home IP `10.99.0.23x`                                   |
| `--advertise-address` | L590   | _(not set?)_                                 | `10.99.0.230`                                           |
| `--tls-san`           | L590   | _(fill in)_                                  | all home IPs **plus** old Tailscale IPs during the move |
| `--flannel-iface`     | all    | not set (picked from node-ip → `tailscale0`) | `home0`                                                 |
| server URL            | agents | `https://100.x:6443`                         | `https://10.99.0.230:6443`                              |
| MTU                   | all    | 1230                                         | **decide:** see Risks                                   |

Order: L590 first, then Zotac, then MacBook.

## Why

- Tailscale between nodes: extra latency, double encapsulation, and a third-party dependency (N1 cons).
- The home IPs never change and use the best working path (N2). Tailscale is still there as the last fallback, but no longer the only path.

## Alternatives

| Option                         | Why not                                                 |
| ------------------------------ | ------------------------------------------------------- |
| Use the `10.10.10.x` cable IPs | No failover: if a cable dies, k3s loses that node       |
| Stay on Tailscale              | Keeps the latency and dependency N2 was built to remove |
| Switch CNI (Cilium) now        | One big change at a time; later (see Next steps)        |

## Risks

- **SQLite, single server:** good news. No etcd member addresses to fix; changing the server IP is mostly a config change + restart. The agents must then reach the new address.
- **MTU.** With `--flannel-iface home0`, flannel calculates MTU from `home0` (1500 → pods 1450). That's fine on cable and Wi-Fi, but N2 now has **Tailscale as a fallback** (1280). Big packets would then break **only during that failover**: ping and DNS work, big transfers hang. Options _(decide)_:
  - [ ] set `home0` MTU to 1280, so flannel keeps 1230 like today (simple, small speed cost on cable)
  - [ ] keep 1450 and clamp TCP MSS on `tailscale0`
- **VXLAN device bound to `home0`.** After the move, `ip -d link show flannel.1` will say `dev home0`, a dummy interface. The fdb entries carry no interface, so packets should still follow the normal routes (cable/Wi-Fi/Tailscale). Check this on the first node before moving the others.
- **TLS certificate.** The API certificate must include the home IP, or agents and `kubectl` reject it. That's why `--tls-san` lists both old and new IPs during the move.
- **kubeconfig.** `~/.kube/config` / `/etc/rancher/k3s/k3s.yaml` point at the old address. Update after the move.

## Steps (plan)

- [ ] 1. **Backups**, stored off the nodes: `state.db` (stop k3s first, or copy `state.db*` together), `/var/lib/rancher/k3s/server/token`, kubeconfig, both systemd units.
- [ ] 2. Write down the full current flags of every unit (template for rollback).
- [ ] 3. Decide the MTU option (see Risks).
- [ ] 4. **L590:** add `--node-ip 10.99.0.230 --advertise-address 10.99.0.230 --tls-san <all IPs> --flannel-iface home0`, then `systemctl daemon-reload && systemctl restart k3s`. Check.
- [ ] 5. **Zotac:** `--node-ip 10.99.0.231 --flannel-iface home0`, server URL `https://10.99.0.230:6443`, restart `k3s-agent`. Check.
- [ ] 6. **MacBook:** same with `10.99.0.232`. Check.
- [ ] 7. Update kubeconfig to `https://10.99.0.230:6443`.
- [ ] 8. Remove the old Tailscale IPs from `--tls-san` once everything works.

```bash
# where to change flags (k3s installed with flags in the unit)
sudo systemctl edit --full k3s          # L590
sudo systemctl edit --full k3s-agent    # agents
```

## How I will verify

```bash
kubectl get nodes -o wide              # INTERNAL-IP = 10.99.0.x
ip -d link show flannel.1              # local 10.99.0.x, MTU as decided
bridge fdb show dev flannel.1          # dst 10.99.0.x, not 100.x
ip route get 10.99.0.231               # still via cable (N2)
```

- [ ] A pod on one node reaches a pod on another node
- [ ] A ClusterIP service works across nodes
- [ ] Cluster DNS resolves
- [ ] N2 failover tests with a `curl` loop against a service in the cluster: cable → Wi-Fi, → Tailscale. Count errors.
- [ ] Big transfer (iperf3 between pods) during the Tailscale fallback: keeps going (MTU correct)

| Test                             | Result      |
| -------------------------------- | ----------- |
| Pod → pod, cross node            | _(fill in)_ |
| Service, cross node              | _(fill in)_ |
| curl errors, cable → Wi-Fi       | _(fill in)_ |
| curl errors, → Tailscale         | _(fill in)_ |
| iperf3 pod → pod (cable)         | _(fill in)_ |
| iperf3 during Tailscale fallback | _(fill in)_ |

## Rollback

- Put the old flags back (step 2), `daemon-reload`, restart k3s on that node.
- If the datastore breaks: stop k3s, restore `state.db*` from step 1, start k3s.
- The Tailscale IPs keep working during the whole move, so old flags always have a path.

## Problems hit

_(fill in during the move)_

## Result

_(fill in after the move)_

## Lessons

_(fill in after the move)_

## Next steps (after N3)

- [ ] Alerting with Prometheus / Alertmanager (BGP/BFD state, which path each node uses)
- [ ] Cilium with its BGP control plane instead of flannel
- [ ] kube-vip for a highly available API address
