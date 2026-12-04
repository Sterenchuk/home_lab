# N2: Wired LAN with multi-path failover (cable → Wi-Fi → Tailscale)

**Status:** done | **Date:** 2026-11-22 | **Previous phase:** [N1 Tailscale](N1-tailscale.md) | **Next phase:** [N3 k3s networking](N3-k3s-network.md)

---

## Goal

- The nodes talk to each other over a fast local cable, without depending on Tailscale or the internet.
- If a cable fails, traffic moves to Wi-Fi in about a second. If Wi-Fi also fails, it moves to Tailscale.
- When a path comes back, traffic returns to it by itself.
- Every node has **one address that never changes**, whichever path is in use. k3s will use it in [N3](N3-k3s-network.md).
- Success test: `ping` keeps running while I unplug a cable, with minimal packet loss.

## Starting point

- All 3 nodes talk over Tailscale, mostly through Wi-Fi ([N1](N1-tailscale.md)).
- My provider's router (Magenta) doesn't give me full network control.
- One overnight outage already happened over Wi-Fi/Tailscale ([postmortem](../postmortems/2026-11-10-node-offline.md)).

| Node    | Role                   | Cable NIC   | Wi-Fi NIC  | OS           |
| ------- | ---------------------- | ----------- | ---------- | ------------ |
| L590    | master (control plane) | `enp0s31f6` | `wlp5s0`   | Ubuntu 24.04 |
| Zotac   | agent                  | `enp1s0`    | `wlp2s0`   | Ubuntu 24.04 |
| MacBook | agent                  | `enp2s0f0`  | `wlp3s0b1` | Ubuntu 24.04 |

Full specs: [NODES1-base.md](../nodes/NODES1-base.md)

## Diagrams

### Physical

```mermaid
flowchart LR
    subgraph HOME["Home network"]
        HR["HR<br/>Home router<br/>Wi-Fi + internet"]
        SW["SW<br/>Switch"]
        M["L590<br/>Master"]
        Z["Zotac<br/>Agent"]
        B["MacBook<br/>Agent"]

        SW ---|uplink| HR
        M ===|cable| SW
        Z ===|cable| SW
        B ===|cable| SW
        M -.-|Wi-Fi| HR
        Z -.-|Wi-Fi| HR
        B -.-|Wi-Fi| HR
    end

    INTERNET(("Internet"))
    TS["Tailscale<br/>control plane + DERP"]
    HR <--> INTERNET <--> TS
```

### Path selection (example: L590 → Zotac)

```mermaid
flowchart TB
    APP["App / ping / k3s<br/>talks to 10.99.0.231<br/>from 10.99.0.230"]
    R1{"ip rule 5200<br/>main table has a<br/>route from FRR?"}
    C["1. Cable<br/>via 10.10.10.231 dev enp0s31f6<br/>local-pref 200, BFD 300 ms x 3"]
    W["2. Wi-Fi<br/>via 192.168.0.241 dev wlp5s0<br/>local-pref 100, BFD 1 s x 5"]
    T["3. Tailscale<br/>dev tailscale0 (table 52)<br/>subnet route 10.99.0.231/32"]

    APP --> R1
    R1 -->|yes, best path| C
    R1 -->|yes, cable gone| W
    R1 -->|no FRR route left| T
```

## Address plan

### Per node

| Node    | Cable: router subnet | Cable: cluster subnet | Wi-Fi (reserved) | Home IP (`home0`) | Tailscale | BGP AS |
| ------- | -------------------- | --------------------- | ---------------- | ----------------- | --------- | ------ |
| L590    | `192.168.0.230/24`   | `10.10.10.230/24`     | `192.168.0.240`  | `10.99.0.230/32`  | `100.x`   | 65230  |
| Zotac   | `192.168.0.231/24`   | `10.10.10.231/24`     | `192.168.0.241`  | `10.99.0.231/32`  | `100.x`   | 65231  |
| MacBook | `192.168.0.232/24`   | `10.10.10.232/24`     | `192.168.0.242`  | `10.99.0.232/32`  | `100.x`   | 65232  |

### All subnets on the nodes

| Subnet           | What it is                                               | Who controls it              | Gateway       |
| ---------------- | -------------------------------------------------------- | ---------------------------- | ------------- |
| `192.168.0.0/24` | Router LAN: internet on cable and Wi-Fi                  | Router (DHCP + reservations) | `192.168.0.1` |
| `10.10.10.0/24`  | Cluster subnet, cable only                               | me (static)                  | none          |
| `10.99.0.0/24`   | Home IPs, one `/32` per node on `home0`                  | me, announced by FRR         | none          |
| `100.64.0.0/10`  | Tailscale IPs                                            | Tailscale                    | -             |
| `10.42.0.0/16`   | k3s pods (`10.42.0.0/24` L590, `.1` Zotac, `.2` MacBook) | k3s / flannel                | -             |
| `10.43.0.0/16`   | k3s services                                             | k3s                          | -             |
| `172.17.0.0/16`+ | Docker bridges (`docker0`, `br-*`)                       | Docker                       | -             |

`10.10.10.x` and `10.99.0.x` were picked so they collide with none of the k3s, Docker or Tailscale ranges.

## Decision

1. **Switch** uplinked to a LAN port on the router. Every node gets two addresses on the cable: a reserved `192.168.0.23x` (internet) and a static `10.10.10.23x/24` with no gateway (cluster). Cable has the lower route metric.
2. **Wi-Fi** keeps a reserved `192.168.0.24x` with the hardware MAC. Each node pins the other nodes' Wi-Fi IPs to its Wi-Fi card with `/32` routes.
3. **Home IP** per node on a dummy interface `home0`: the address that never changes.
4. **FRR with eBGP + BFD** on every node. Each node peers with every other node twice (cable + Wi-Fi): 12 sessions in total. It announces only its own `/32`. local-preference picks the cable (200) over Wi-Fi (100). BFD detects a dead path in about 1 s.
5. **Tailscale as the floor.** Each node advertises its home `/32` as a Tailscale subnet route. One policy rule (priority 5200) makes FRR's routes win, so Tailscale is used only when FRR has no route left.

## Why

- **Same-subnet trap.** Cable and Wi-Fi both sit in `192.168.0.0/24`, so without extra work all traffic for that subnet goes out the cable and the "Wi-Fi path" is fake. The `10.10.10.x` subnet and the `/32` pins keep the two paths really separate.
- **Route metrics alone can't do failover between nodes.** They react only to **my own** link going down. If Zotac's cable dies, L590 never notices. BGP + BFD checks the path to each peer, end to end.
- **One stable address** means anything that uses it (k3s in N3) never sees a failover.
- **Tailscale rule.** Tailscale's own rule (5270) is checked before the main table (32766). Without my rule at 5200, Tailscale would take all home-IP traffic, even with the cable working.
- No encryption on the cable: full speed.
- Same pattern as datacenters ("BGP to the host", RFC 7938). Good to learn and to show.

## Alternatives

| Option                                            | Why not                                                                                                  |
| ------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| Keep Tailscale only (N1)                          | Latency, depends on internet and a third party                                                           |
| Cable only, drop Wi-Fi                            | Switch or one cable = single point of failure                                                            |
| Route metrics only                                | Only reacts to own link down, not to a peer's cable                                                      |
| Bonding (active-backup) cable+Wi-Fi               | Wi-Fi cards can't really be bonded/bridged with Ethernet on Linux                                        |
| keepalived / VRRP                                 | Moves one IP between machines, doesn't choose between paths                                              |
| OSPF                                              | Would also work; BGP gives simpler per-neighbor policy and is common in k8s networking (Cilium, MetalLB) |
| BGP session over Tailscale (GRE/WireGuard tunnel) | More moving parts; subnet routes + one `ip rule` do the same job                                         |
| Managed switch + VLANs                            | Costs more; not needed for 3 nodes                                                                       |

## Pros and cons

### Pros

- Failover cable → Wi-Fi → Tailscale with **0 lost pings** in tests, return automatic
- Full cable speed between nodes, no encryption overhead _(to measure: iperf3)_
- Cluster subnet and home IPs fully mine, independent of the provider's router
- Works for any software, not only k3s
- Config is a few files per node, easy to keep in git

### Cons

- Many moving parts: switch, two subnets, FRR, BFD, sysctls, pin routes, policy rule, Tailscale routes. Harder to debug (see Problems hit).
- Two cards in the same subnet: needs extra care (ARP, next-hop resolution).
- **No alerting yet:** a failover is silent. A node could run on Wi-Fi or Tailscale for days without me knowing.
- Tailscale can't help if a node has no network at all (cable out **and** Wi-Fi down).

## Steps taken

### 1. Cable and Wi-Fi

1. Uplink the switch to a LAN port on the router, connect all 3 nodes by cable.
2. Wired profile: DHCP with a reservation in the Magenta app, **plus** static `10.10.10.23x/24`, no gateway, low route metric.
3. Wi-Fi profile: turn off MAC randomization (hardware MAC), reservation in the router, higher route metric.
4. `/32` routes for the other nodes' Wi-Fi IPs through the Wi-Fi card.

```bash
# example: L590 (connection names differ per node)
nmcli con mod <wired> +ipv4.addresses 10.10.10.230/24 ipv4.route-metric 100
nmcli con mod <wifi> 802-11-wireless.cloned-mac-address permanent ipv4.route-metric 600
nmcli con mod <wifi> +ipv4.routes "192.168.0.241/32" +ipv4.routes "192.168.0.242/32"
```

### 2. Kernel settings (all nodes)

`/etc/sysctl.d/90-multipath.conf`:

```
net.ipv4.conf.all.arp_ignore = 1
net.ipv4.conf.all.arp_announce = 2
net.ipv4.conf.all.arp_filter = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.all.ignore_routes_with_linkdown = 1
```

### 3. Home IP

Dummy interface `home0` holding the node's `10.99.0.23x/32`, created at boot.

### 4. FRR (BGP + BFD)

Enable `bgpd` and `bfdd` in `/etc/frr/daemons`. Config of L590 (the other nodes are the same with their own IPs and AS):

```
ip prefix-list HOME-OWN seq 10 permit 10.99.0.230/32
ip prefix-list HOME-ALL seq 10 permit 10.99.0.0/24 ge 32
!
route-map CABLE-IN permit 10
 match ip address prefix-list HOME-ALL
 set local-preference 200
route-map WIFI-IN permit 10
 match ip address prefix-list HOME-ALL
 set local-preference 100
route-map HOME-OUT permit 10
 match ip address prefix-list HOME-OWN
route-map SET-SRC permit 10
 match ip address prefix-list HOME-ALL
 set src 10.99.0.230
!
ip protocol bgp route-map SET-SRC
!
bfd
 profile cable
  detect-multiplier 3
  receive-interval 300
  transmit-interval 300
 profile wifi
  detect-multiplier 5
  receive-interval 1000
  transmit-interval 1000
!
router bgp 65230
 bgp router-id 10.99.0.230
 no bgp fast-external-failover
 neighbor 10.10.10.231 remote-as 65231
 neighbor 10.10.10.231 bfd profile cable
 neighbor 10.10.10.231 timers connect 5
 neighbor 192.168.0.241 remote-as 65231
 neighbor 192.168.0.241 bfd profile wifi
 neighbor 192.168.0.241 timers connect 5
 neighbor 192.168.0.241 disable-connected-check
 ! (same for MacBook: 10.10.10.232 / 192.168.0.242, AS 65232)
 address-family ipv4 unicast
  network 10.99.0.230/32
  neighbor 10.10.10.231 route-map CABLE-IN in
  neighbor 10.10.10.231 route-map HOME-OUT out
  neighbor 192.168.0.241 route-map WIFI-IN in
  neighbor 192.168.0.241 route-map HOME-OUT out
```

### 5. Tailscale floor

Policy rule, as a systemd unit on every node (`home0` is not a NetworkManager connection on all nodes, so the rule can't live in an NM profile):

```ini
# /etc/systemd/system/home-ip-rule.service
[Unit]
Description=Home IPs: prefer FRR routes (main table) over Tailscale
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '/usr/sbin/ip rule del priority 5200 2>/dev/null; /usr/sbin/ip rule add priority 5200 to 10.99.0.0/24 lookup main suppress_prefixlength 0'
ExecStop=/usr/sbin/ip rule del priority 5200

[Install]
WantedBy=multi-user.target
```

`suppress_prefixlength 0` = "use the main table, but ignore its default route". So a FRR route wins, and without one the lookup falls through to Tailscale's table 52.

**Keep networkd from deleting the rule.** systemd-networkd removes routing rules it didn't create (`ManageForeignRoutingPolicyRules=yes` is the default) every time it reconfigures, e.g. on `netplan apply`. The unit still shows `active (exited)`, but the rule is gone and all home-IP traffic silently goes over Tailscale (found 2026-12-04 on L590 and Zotac). On every node:

```bash
sudo mkdir -p /etc/systemd/networkd.conf.d
printf '[Network]\nManageForeignRoutingPolicyRules=no\n' | sudo tee /etc/systemd/networkd.conf.d/10-keep.conf
sudo systemctl restart systemd-networkd && sudo systemctl restart home-ip-rule
ip rule | grep 5200
```

Restarting networkd did not drop the BGP sessions on L590 (Up/Down timers kept counting).

Then on each node, with its own IP:

```bash
sudo systemctl enable --now home-ip-rule.service
sudo tailscale set --advertise-routes=10.99.0.230/32 --accept-routes
```

And approve each node's route in the Tailscale admin console (Machines → Edit route settings).

## How I verified

```bash
ip route get 10.99.0.231                # via 10.10.10.231 dev enp0s31f6 src 10.99.0.230
sudo vtysh -c 'show bgp summary'        # 4 neighbors up, 1 prefix each
sudo vtysh -c 'show bfd peers brief'    # 4 peers up
sudo vtysh -c 'show ip nht'             # Wi-Fi next hops on wl..., not on the cable
ip rule                                 # 5200 before Tailscale's 52xx rules
ip route show table 52 | grep 10.99     # the other two home IPs via tailscale0
ping -D -O 10.99.0.231                  # while breaking a path
```

### Results

| #   | Test                                          | How                                                        | Lost pings  | RTT on fallback  | Return            |
| --- | --------------------------------------------- | ---------------------------------------------------------- | ----------- | ---------------- | ----------------- |
| 1   | Cable → Wi-Fi (L590 → Zotac)                  | unplug L590's cable                                        | **0 / 58**  | ~4–100 ms        | automatic, 0 lost |
| 2   | Cable → Wi-Fi, every node                     | unplug each node's cable, one by one, from different nodes | passed      | _(fill in)_      | automatic         |
| 3   | FRR paths gone → Tailscale (L590 → Zotac)     | `neighbor ... shutdown` for cable + Wi-Fi peer             | **0 / 52**  | ~2 ms (see note) | automatic, 0 lost |
| 4   | Cable unplugged + Wi-Fi path gone → Tailscale | unplug cable + shut down Wi-Fi neighbor                    | _(to test)_ | _(to test)_      | _(to test)_       |

Cable RTT: ~0.5 ms.

**Note on test 3:** Tailscale was _faster_ than Wi-Fi (~2 ms vs ~4–100 ms). That's because the cable was still plugged in, and Tailscale had picked Zotac's **cable** address (`192.168.0.231`) for its tunnel. So this measures "cable + WireGuard". In a real cable failure Tailscale runs over Wi-Fi or a relay and will be slower. Test 4 gives the real number.

Not measured yet: link speed (`ethtool`), iperf3 cable vs Wi-Fi vs home IP to home IP.

## Rollback

k3s still uses the Tailscale IPs ([N3](N3-k3s-network.md)), so nothing here touches the cluster.

| Undo              | How                                                                                               |
| ----------------- | ------------------------------------------------------------------------------------------------- |
| Tailscale floor   | `tailscale set --advertise-routes= --accept-routes=false`, `systemctl disable --now home-ip-rule` |
| FRR failover      | `systemctl stop frr`: routes to home IPs disappear                                                |
| Home IPs, sysctls | remove `home0` and `90-multipath.conf`                                                            |
| Cable subnet      | remove the `10.10.10.x` address and `/32` routes, unplug the switch: back to N1                   |

## Problems hit

**Setup:**

- **Wi-Fi MAC randomization:** the Wi-Fi card showed the router a random MAC, so the reservation didn't apply and the Wi-Fi IP was not stable. Fix: use the permanent hardware MAC in the Wi-Fi profile. _(add details)_
- **Router / reservations:** setting up the reservations in the Magenta app took some work. Also had to make sure Wi-Fi client isolation is off. _(add details)_

**Failover (BGP and BFD up, but ping dropped when the cable was unplugged).** Three separate causes:

1. **Wrong source address.** FRR's routes had no source IP, so the kernel used the cable address (`10.10.10.230`). `ping` keeps the source it picked at the start. After the switch to Wi-Fi, the peer sent its replies to `10.10.10.230` over **its** cable, into my unplugged port.
   **Fix:** `route-map SET-SRC` + `ip protocol bgp route-map SET-SRC`. Every route now has `src <home IP>`.
2. **ARP flux.** Two cards in the same subnet: Linux answers ARP for any of its IPs on any card. A peer could learn my **cable** MAC for my **Wi-Fi** IP.
   **Fix:** `arp_ignore=1`, `arp_announce=2`, `arp_filter=1`. Check: `ip neigh show 192.168.0.240` must show the Wi-Fi MAC.
3. **FRR resolved the Wi-Fi peers through the cable (the real blocker).** For a directly connected eBGP peer, FRR only looks at connected subnets and ignores the `/32` pins. It picked the cable's `192.168.0.0/24`, so both paths depended on the cable. Ping fell through to the default route and the ISP answered `Destination Net Unreachable`.
   Seen in `show ip nht`: `192.168.0.241(Connected) ... directly connected, enp0s31f6`.
   **Fix:** `neighbor <wifi-peer> disable-connected-check`. Now: `resolved via kernel, directly connected, wlp5s0`.

Smaller one: only the Wi-Fi neighbors had `timers connect 5`, so the cable session could take up to 2 minutes to come back after a replug. Added it to the cable neighbors too.

**Tailscale floor:**

- `nmcli` couldn't add the policy rule to `home0` on L590: `home0` is not a NetworkManager connection there. Fix: systemd unit instead, same on all nodes.
- First test fell through to the ISP again: the subnet routes were advertised but **not approved** in the admin console, so table 52 was empty. Check `ip route show table 52` before testing.
- Tailscale uses the home IPs and cable IPs as tunnel endpoints (`tailscale status`: `direct 10.99.0.232:41641`). When those paths die, Tailscale must find another endpoint first. Not a problem in test 3; to watch in test 4.

## Result

Every node has a stable home IP, reachable over three paths: cable first, then Wi-Fi, then Tailscale. Switching and returning both happen automatically, with 0 lost pings in the tests so far. This is the base for moving k3s off Tailscale in N3.

## Lessons

- **A route switch is not failover.** The replies must find their way back too. Always source traffic from the address that survives the failure.
- **Test the thing you care about, not the control plane.** BGP and BFD were "up" the whole time while ping was broken.
- `show ip nht` tells you which interface FRR really uses for a next hop. It found the bug in one line.
- An ICMP error from an unexpected router (the ISP) means "there was no route at all", not "the route is slow".
- Two cards in the same subnet look simple but cause trouble with routes, ARP and next-hop resolution.
- Check what a fallback actually runs over before trusting its numbers (Tailscale "faster than Wi-Fi" was really the cable).
- The N1 assumption "I can't give my nodes stable addresses" was only half true: reservations work, and my own subnets on top are fully under my control.

## Next steps

- [ ] Test 4: real cable failure + Wi-Fi path gone → Tailscale, measure gap and RTT
- [ ] Alerting: push notification on cable down/up and on BGP/BFD session changes
- [ ] Reboot test on every node: home IP, sessions, Wi-Fi next hops, ip rule and Tailscale routes all come back
- [ ] Measure iperf3 cable / Wi-Fi / home IP to home IP
