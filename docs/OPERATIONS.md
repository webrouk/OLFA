# OLFA — Operations (v0.50)

How the platform looks after itself, and what still needs a person.

## 1. Database maintenance (worker, nightly 03:17 UTC — dashboard › System › System health)

| Step | What | Rule |
|---|---|---|
| Clean-up | `olfa_cleanup_temp()` in batches of 5,000 | sign-in codes after 7 days · ended sessions after 90 · read notifications after 180 (any after 365) · alert de-duplication rows after 30 · Discover "shown" history after 120 · compatibility scores after 180 · daily picks after 400 · grouped errors after 90 · closed ops entries after 365. Every window has a floor that a setting cannot go below. |
| Archive | `olfa_archive_audit(days, batch)` | audit entries older than `maintenance.auditArchiveDays` (365, never < 90) are **moved** to `audit_logs_archive` in one statement per batch — nothing is lost. |
| Tune | VACUUM (ANALYZE) / ANALYZE | tables with > 20 % dead rows, or that changed > 10 % since the last ANALYZE. Indexes left *invalid* by an interrupted build are rebuilt with `REINDEX CONCURRENTLY`. |
| Advise | report only | unused indexes (> 1 MB, never scanned) and tables read by large sequential scans. **No index is created or dropped automatically** — that is a design decision. |

Each run is written to `ops_events` (kind MAINTENANCE) with the counts; "Run maintenance now" queues one on demand.

## 2. Complaints (API on creation + worker sweep every 10 min — dashboard › Support › Complaints center)

Support requests, member reports and consultation disputes go through one rule set (`domain/triage.ts`, Arabic / English / French keywords, spelling-variant tolerant):

* **Kind** — safety, harassment, fraud, payment, session dispute, account access, verification, privacy, technical, how-to, feedback. The words win over the category the member picked (a "technical" ticket about a threat is a safety case).
* **Severity** — critical (safety, underage: reply within 1 h, team alerted at once) · high (harassment, fraud, payment, money held, repeated complaints, several reporters: 4 h) · medium (24 h) · low (72 h).
* **Route** — a simple, low-risk question with a ready answer (code not received, verification status, cancel subscription, change number, delete account) gets the answer in the same thread at once; writing again sends it to a person. Everything else — and anything about safety or money — goes to a person: the least busy active team member holding the right permission (support / reports / consultations).
* **SLA** — a case with no reply past its deadline rises one level and the team is told. Cases close with their source.
* Reports still put an account on hold by themselves (v0.37); refunds, bans and suspensions are **always** a person's decision.

## 3. System health (worker, every minute — dashboard › System › System health)

Checks: database (latency, connections), Redis (latency, memory vs maxmemory), storage bucket, worker heartbeat, every queue (backlog, oldest wait, failures in 15 min), and the API's own 5xx rate and p95 latency over 5 minutes (Redis counters from every API instance). Thresholds: `domain/health.ts`.

* A check that goes bad opens **one** incident (unique per check) and sends one alert; degraded → down is announced once more; recovery closes it with its duration.
* Alerts go to `ALERT_WEBHOOK_URL` (Slack / Teams / Discord incoming webhook) and are always in the dashboard.
* Server errors (5xx) are grouped per hour by route + message fingerprint (`error_events`, no personal data); a **daily report** (06:07 UTC) lists the top ones.
* **Self-repair:**
  - repeating jobs that disappeared (e.g. Redis flushed) are registered again by the monitor;
  - API and worker run a **watchdog**: after 3 minutes without database/Redis they exit with code 1 so the platform restarts them;
  - `docker-compose.yml`: every service `restart: unless-stopped`; API healthcheck = `/health/ready`, worker healthcheck = its heartbeat file; optional `autoheal` profile restarts a container that stays *unhealthy* (Docker alone only restarts containers that exit). On Kubernetes use `/health/live` as liveness and `/health/ready` as readiness probe for the API, and the worker's file check as its liveness probe.

What it cannot do on its own: fix a database that is down, add capacity, or restart the host — it detects, alerts, restarts the processes, and records.
