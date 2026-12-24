# Zotac: the little box that gave every core

|               |                                                                                                      |
| ------------- | ---------------------------------------------------------------------------------------------------- |
| **Hardware**  | ZOTAC ZBOX-CI527/CI547 mini PC, i5-7200U (2 cores / 4 threads), 8 GB RAM, 112 GB SSD + backup drives |
| **Served**    | From my first deploy, through plain Docker, to the k3s cluster → 2026-05                             |
| **Jobs held** | Jellyfin host · k3s agent (`role=db`) · main Postgres · Redis · reminder bot · nightly backup target |
| **Status**    | Retired. Adopted by PC für Alle                                                                      |

## Best days

Zotac was never built for this work. A passively cooled mini PC with a two-core laptop CPU
is meant for a small desk PC, not a server. It didn't seem to know that. When I
started my first Jellyfin container in plain Docker, it gave every core it had.

When the lab grew into a k3s cluster, Zotac joined as an agent and quietly
became the most reliable node in it. It carried the main database, Redis, the
reminder bot and the nightly backups, 24/7, and the only help it ever asked for
was the occasional push with physical access.

## Heroic deeds

- **First container.** Ran my very first Jellyfin, back before there was a cluster.
- **Database keeper.** Held the main Postgres that the shop and ownCloud depended on.
- **Night watch.** Took every 03:00 backup of the Postgres databases, Immich photos and ownCloud files onto its own disks.
- **Most reliable node.** Outlasted every config mistake I made and kept running.

## Departure

After a long time of faithful service, I have to admit that Zotac is no longer
what I need for my own development and the next stage of this lab. That needs
more cores and much more RAM.

So Zotac is going to the volunteer organization **PC für Alle**, where it will
get a new home doing what it was designed for: being a small personal computer.
Its many ports even earn it a new job here. It can hold old flash drives and
USB hard drives that would otherwise sit unused.

Its next adventure is smaller and simpler, and it runs on Windows. I won't call
it a promotion. It's a retirement spent helping people who need it.

## Last words

Thank you, Zotac. You served this lab tirelessly, from my first deploy with dokcer to the
cluster it is today, and you gave everything a small box could give.

Forever remembered.
