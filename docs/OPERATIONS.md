# Meetedia — Operations (v0.50)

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

## 4. Network security (API, every request — dashboard › Safety › Network security)

What is detected, and from what:

| Kind | Signals |
| --- | --- |
| Tor | official exit list (`NET_TOR_LIST_URL`, refreshed every 6 h) · provider |
| VPN | VPN range lists (`NET_VPN_LIST_URLS`) · the app's own check (a tunnel interface with an address → `X-Olfa-Net: vpn`) · provider |
| Proxy | `Via`, extra `X-Forwarded-For` hops beyond `NET_TRUSTED_HOPS`, proxy headers · provider |
| Data center | data-center range lists (`NET_DC_LIST_URLS`) · provider "hosting" |
| Script / bot | automation user agents (curl, python-requests, headless browsers…), no user agent *and* no language; more than `burstPerMinute` requests a minute from one address → paused 15 min, doubling on repeats (up to 24 h) |

* **Provider (optional, recommended):** `NET_INTEL_PROVIDER=proxycheck` + `NET_INTEL_KEY` (proxycheck.io v2). Lists alone miss many commercial VPNs. Answers cached 24 h per address; 1 s timeout; failure = let through.
* **Policy** (`network.policy`, edited on the dashboard, applies within 30 s): `block` (default) / `flag` (record only) / `off`; which kinds are refused; the team exempt (recorded only); members allowed from anywhere (ids); burst limit and pause. **Allow list** ranges (an office, a partner, store review networks) win over every list. Nothing wider than /8 can be added.
* **Never checked:** `/health/*`, App Store / Google Play notifications, the Stripe webhook, `/v1/net/check` itself, page-speed beacons and app error reports.
* The same rules apply to the chat socket (a token obtained earlier does not get around a block).
* **Refusal:** HTTP 403 `NETWORK_BLOCKED` with `details.reason` (VPN · TOR · PROXY · DATACENTER), or 429 `RATE_LIMITED` with `retryAfter` for a pause. The app covers everything with a "Turn off your VPN" screen and asks again when the person comes back from Settings; the site shows the same message on its landing pages (the policies stay readable).
* **Stored:** refused / recorded / paused connections only (`net_events`, 90 days): a keyed hash of the address + a /24 (/48) prefix, country, kinds, route. One row per address, decision and reason every 10 minutes.

### Location checks (members, at most every 30 min each)

The connection's country (`CF-IPCountry` or the provider) and, when the edge adds them, coordinates (`cf-iplatitude` / `cf-iplongitude`) are kept in `login_geo` (180 days). Raised as **flags** for a person — nothing is blocked automatically:
* **Impossible travel** — two connections more than 500 km apart, faster than 900 km/h;
* **Connection ≠ device** — the connection's country differs from the device's own (fresh, < 3 days) location, seen twice in a week (a single roaming session is normal). The phone number's country is never used (many members live away from it);
* **High-risk connection (exempt)** — an exempt member connecting through a VPN / Tor.

### Before switching to `block` in production

1. Put **Cloudflare** (or another edge that adds the visitor's country) in front of the API and set `NET_TRUSTED_HOPS` to the number of proxies of your own (load balancer + CDN). Wrong hops = wrong addresses.
2. Run in **`flag`** mode for a week; review *Network security › Recent* for false positives (offices, universities, corporate networks, iCloud Private Relay — Apple's relay ranges are data-center ranges and look like a VPN).
3. Add the networks of partners and **app-store review** (Apple / Google reviewers often test from corporate networks) to the allow list, or the review build may be refused.
4. Then switch to `block`.

Honest limits: no method catches every VPN (residential proxies look like home connections); lists go stale; the website itself is static, so on the site the check runs in the browser (the API enforces it for every real action).

## 5. Monitoring (worker — dashboard › System › Monitoring)

* **Outside checks every 5 min** — `MONITOR_TARGETS="site=https://meetedia.com/|Meetedia,site-ar=https://meetedia.com/ar/|ميتيديا,api=https://api.meetedia.com/health/ready"`: status, time, the expected text (a 200 with a hosting placeholder is not "up"), and once an hour the TLS certificate. Two failures in a row open an incident and alert; one success closes it. Certificates under 14 days are announced once a day. Kept 35 days.
* **API figures per hour** (`api_hourly`, 400 days): requests, server errors, p95 — rolled up from the per-minute Redis counters (now kept 2 h).
* **Page speed in the field:** 1 in 5 website visits sends LCP, INP, CLS, FCP and TTFB (`/v1/rum`, no address or identifier; 35 days). p75 per metric with Google's good / needs-work / poor thresholds.
* **App errors:** Flutter errors and crashes go to `/v1/telemetry/app-error` (kind, first line of the message, screen, version — numbers and e-mails masked; at most 10 per session) and are grouped with the server's errors as `app:<platform>:<screen>@<version>`.
* **Developer's report:** daily 06:07 UTC and Mondays 05:37 UTC — uptime and p95 per target, certificates, incidents, API requests / error rate / p95, top server and app errors, page speed, network refusals by kind — sent to `REPORT_WEBHOOK_URL` (or `ALERT_WEBHOOK_URL`) and kept on the dashboard. "Send report now" on the dashboard.
