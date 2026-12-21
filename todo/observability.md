# Observability

- [ ] O1  Logging: Loki + Alloy on l590, wired into the existing Grafana   [free]
  Depends on: nothing
  Why: logs survive pod restarts and can be searched next to the metrics.

- [ ] O2  Raise Prometheus retention from 3d to 30d (l590)   [free]
  Depends on: nothing (check disk space on l590 first)
  Why: 3 days is too short to see trends or debug last week.

- [ ] O3  ntfy for push notifications   [free]
  Depends on: nothing
  Why: one place for backup failures (B1), news (A4) and reminders (A5).
