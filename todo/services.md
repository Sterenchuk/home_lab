# Services

Small self-hosted apps. Anything that stores data gets added to B1 (local
backups) when it's deployed.

## Quick wins

- [ ] V1 Wallos (subscription tracker), SQLite, zotac [free]
      Depends on: nothing. Add to B1 when deployed.

- [ ] V2 AdGuard Home for the phone only [free]
      Depends on: nothing
      Why: per-client rules + DoH, instead of Pi-hole. Phone uses it via Tailscale
      DNS; set `--accept-dns=false` on other tailnet devices.

- Vaultwarden moved to [secrets.md](secrets.md) as S4.

## Other pods

- [ ] Gitea — self-hosted local git copy (mirror of this repo, independent of GitHub)
- [ ] V3 Nginx Proxy Manager [free]
      Depends on: nothing
- [ ] V4 Mailrise [free]
      Depends on: nothing
- Pi-hole → replaced by V2 (AdGuard Home)
- Duplicati → replaced by B1 (restic)
- Password manager → replaced by S4 (Vaultwarden)

## Google alternatives

- [ ] V5 Calendar/contacts: Radicale or Baïkal [free]
      Depends on: nothing. Add to B1 when deployed.
- [ ] V6 Docs: Collabora or OnlyOffice (RAM-heavy, macbook) [free]
      Depends on: nothing. Add to B1 when deployed.
- [ ] V7 LibreTranslate, SearXNG (search) [free]
      Depends on: nothing (no user data)
- [ ] V8 Jellyfin + free-to-air channels from iptv-org as Live TV [free]
      Depends on: nothing
      Why: watch history stays local.
