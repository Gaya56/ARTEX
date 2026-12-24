# Plan: Define the `origin/main` delta (review only, no pull)

Status: Active · Created 2026-12-24 · Result filled 2026-12-24 · Re-synced 2026-12-24 (145 behind / 20 ahead, no merge conflicts)

## Goal
A plain-English definition of what `origin/main` has that our `HTB` branch does not,
as a decision aid. **Define only — no pull/merge/rebuild without explicit go.**

## Why
Creating a task, noticed we're behind `main` again. Before considering a pull we want
to know exactly what the changes are, what they buy us, and what they'd cost.

## Steps (read-only)
1. `git fetch origin`.
2. Counts: `git rev-list --left-right --count origin/main...HTB` (behind/ahead) + fork point.
3. What's coming: `git log --oneline HTB..origin/main`, grouped by area (web/agent/server/db/sandbox/traffic…) and by type (fix/feat/perf).
4. Conflicts without mutating: `git merge-tree --write-tree --name-only HTB origin/main`.
5. Our HTB-only footprint it could touch: worker tooling (`Dockerfile.worker`), VPN runbooks, sandbox/skills perms, `config/mcp-profiles.json`, `docker-compose.yml`.
6. Rebuild/migration check: does the delta change Go code / Dockerfiles / `db/migrations/*`?

## Deliverable
One chart: cluster → what it does (benefit) · risk · conflicts · rebuild/migrations needed.
Then STOP for a decision. Same gate as the last merge:
backup → merge → resolve → verify.sh/compile → rebuild → approval → recreate → verify.

## Hard rules
- No `git pull`/`merge`/rebuild/recreate without explicit approval.
- Stay on `HTB`, nothing pushed by this review.

## Reference
Last time: 11 ahead / 154 behind, 1 conflict (`docker-compose.yml`), 5 migrations.
Expect numbers to have grown. See prior runbook `docs/superpowers/plans/2026-12-21-artex-rebuild-rollout.md`.

---

## Result (filled 2026-12-24 — read-only, nothing pulled)

`HTB-V1.1` is **20 ahead / 145 behind** `origin/main` (re-synced 2026-12-24: +3 agent commits). Analysis by teammate `upstream-analyst`
(Sonnet 5.6). **Not build-verified** — commit messages + config diffs sampled, no build/test run.

**Merge safety:** a dry-run `git merge-tree` shows **no text conflicts**. Four files changed on
both sides and auto-merge: `docker-compose.yml`, `Dockerfile.worker`, `traffic/wire.go`,
`.gitignore`. Upstream adds **no new host bind mounts** and changes **no overlay or VPN files**.
The real risk is **new default-on behavior that can throttle/stop HTB work**, not the merge.

### Commits per subsystem (145 total)

```
Agent + planner + tools   25  █████████████████████████
Server / panel backend    22  ██████████████████████
Traffic + detection    ⚠  15  ███████████████
Database                  15  ███████████████
Web UI                    14  ██████████████
Compose / build / CI   ⚠   9  █████████
Intercept / approvals      9  █████████
Notifications + redaction  9  █████████
Sandbox + egress       ⚠   8  ████████
Skills / CVE / MCP         8  ████████
Release / tests            7  ███████
Budget / telemetry         4  ████
```
`⚠` = touches sandbox / egress / compose host-binds — the clusters that could change how we run.

### By area (operator view)

| Area | What changes (plain English) | Impact on our setup / risk | Adoption effort |
|---|---|---|---|
| **Sandbox + egress** (8) | Proxies block more (host's own IPs, more cloud-metadata addrs); idle tunnels close after 15 min, max 1024 open; banned-client hosts paused; Docker network pools self-clean | **HIGH** — sandbox+egress rules, task-folder perms, all sandbox images | rebuild + redeploy + verify |
| **Traffic + detection** (15) | Backs off on rate limits; stops long "not-found" guessing runs; holds logins after 2 refusals; flags decoys/honeypots and refuses proof resting only on them | **HIGH** — egress + target traffic; `traffic/wire.go` auto-merges | rebuild + redeploy + verify |
| **Agent + planner + tools** (25) | New tools: `verify_sqli`, `verify_timing`, `batch_probe`, `AuthMatrix` (replay as several users), worker file search; retries variants of confirmed findings; resumes paused work. **+3 synced 2026-12-24:** cleaner finding re-verification & dup/report checks (#2184), `headless_renderer` rule for server-rendered pages (#2191), JSON-contract probing + steadier timing (#2182) | MED — more automated target requests, no config change | rebuild panel/runner |
| **Server / panel** (22) | Stricter input validation (settings, uploads, scope, goal URLs); planner wakes after scope approval; command tools can exceed 120 s | LOW — internal fixes | rebuild panel/runner |
| **Database** (15) | Search / archive-restore / dedupe / startup-hang fixes; stops cross-task asset bleed on a shared IP | LOW — no new tables/columns seen; back up anyway | rebuild panel/runner |
| **Web UI** (14) | New Proxy-pool settings screen; layout, keyboard, a11y fixes | LOW — none | rebuild panel/runner |
| **Compose / build / CI** (9) | Compose passes new settings (backoff, not-found limit, budget, lease TTL); `.env.*` kept out of Git/images; safer backup/password scripts | **MED-HIGH** — `docker-compose.yml` auto-merges; no bind changes | rebuild + redeploy + verify |
| **Intercept / approvals** (9) | More requests count as "data-changing" (may need approval/lock); fewer false prompts; clearer titles/denials | MED — changes what gets held for approval | rebuild panel/runner |
| **Notifications + redaction** (9) | Secrets masked better in outgoing messages; SMTP/DingTalk/Feishu fixes | LOW — none | rebuild panel/runner |
| **Skills / CVE / MCP** (8) | New audit guides (cloud/K8s, AD, binary, Electron); `cve_lookup` (one CVE, via task proxy); a disabled AI/ML API preset | LOW-MED — skills via existing `./skills` mount; CVE = new outbound | rebuild panel/runner |
| **Release / tests** (7) | No operator-visible change | LOW — none | merge only |
| **Budget / telemetry** (4) | Optional cached-token discount; optional OpenTelemetry tracing (off); CWE labels on findings | LOW — optional env | rebuild panel/runner |

> A merge brings **all** of it, so in practice adoption = one **rebuild + redeploy + verify** of
> panel, runner, egress-proxy, worker (and `mcp-rea` if used).

### Watch-outs — the default-ON behaviors that can change HTB runs

- `ffca91cc` (#2045): rate-limit → host paused then one-request-at-a-time (`ARTEX_TARGET_BACKOFF`, **on**); 400 "not founds" warns Bash, 1600 stops it (`ARTEX_NOT_FOUND_STORM`, set `off` to disable). **Affects ffuf/gobuster.**
- `8be0e9b6` (#2176): 15-min idle cutoff on proxy tunnels — could drop a quiet long-lived shell (inferred; no env switch found). Also blocks host-owned/metadata addrs + TRACE/TRACK; agent now asks before using a destination/secret you didn't name.
- `3c7e4722` (#2175): host that bans the client → its work is held, task can pause.
- `b750e3f2` (#2110): login hold up to 30 min after 2 refusals; findings contradicted by their own traffic refused (no off-switch found).
- `5f504c42` (#2174): goal proof resting only on suspected-decoy traffic is refused — **test on CTF boxes with hidden unlinked paths.**

**Sandbox/egress plumbing:** `abf2bb9a` (#1400) per-intent cmd creates its folder under Landlock (big `sandbox/docker.go` change); `98f1c0b5` (#2068) `data/tasks/<id>` becomes `root:executor` mode 3775; `f039ebab` (#2030) runner may delete unused task networks on address exhaustion; `94552d4b` (#2062) CVE lookup goes through task egress proxy.

**Compose/build:** `86ec5e00` (#2169) + `ffca91cc` add env lines to `docker-compose.yml` (our MCP bind survives auto-merge); `8be0e9b6` adds `internal/proxyguard/` COPY to `Dockerfile.worker/.runner/.egress-proxy/.mcp-rea` — **verify our worker still builds with crack/seclists/john-jumbo intact.**

**Decision gate (unchanged):** backup → merge → resolve → `verify.sh`/compile → rebuild → approval → recreate → verify. **No pull without explicit go.**

---

## What this could break (for OUR HTB setup)

Ranked by how much it would hurt a normal HTB run. 🔴 = likely to break/block real work ·
🟠 = can break in common cases · 🟡 = build/deploy risk, verify first · 🟢 = friction, not breakage.

| | What could break | Why it hits us | Before we pull |
|---|---|---|---|
| 🔴 | **Directory / subdomain brute force** | #2045 stops Bash after 1600 "not-founds" + backs off on rate limits. HTB = constant `ffuf`/`gobuster` over our 20k seclists list — exactly the pattern it throttles. | Set `ARTEX_NOT_FOUND_STORM=off`; review `ARTEX_TARGET_BACKOFF`. |
| 🔴 | **Postgres data (UNVERIFIED)** | Teammate did a keyword-only scan — no migrations confirmed, but the *last* pull had 5. If migrations exist they run on redeploy. | Grep `db/migrations/` in the delta **and back up postgres + keys** regardless. Don't assume zero. |
| 🟠 | **Long-lived / quiet shells** | #2176 closes idle proxy tunnels after 15 min. A waiting reverse shell or slow exploit can drop. No off-switch found. | Confirm a setting exists, or keep a keepalive on held shells. |
| 🟠 | **Valid findings rejected** | #2174 refuses goal-proof resting only on "decoy" traffic. HTB hidden/unlinked paths can look like decoys. | Test on a known box first; watch for a refused *real* flag path. |
| 🟠 | **Credential testing stalls** | #2110 holds logins 30 min after 2 refusals. Feeding a task two bad guesses freezes it. No off-switch found. | Only pass verified creds to a task. |
| 🟡 | **Worker image build** | #2176 adds an `internal/proxyguard/` COPY to `Dockerfile.worker`, auto-merging next to our crack / seclists / john-jumbo layers. | Rebuild worker, verify **all** our tools present as uid 10001 (`/worker-verify`) before trusting. |
| 🟡 | **Stack won't start** | `docker-compose.yml` gains new env lines; a missing required var could fail a service. Our orbstack overlay + MCP bind must survive the auto-merge. | Diff compose after merge; bring up with the **orbstack** overlay only — never desktop. |
| 🟡 | **Sandbox isolation self-test** | #2068 makes `data/tasks/<id>` `root:executor` mode 3775; #1400 creates per-intent folders under Landlock. Others-bit is `r-x` so it *shouldn't* trip our world-writable check — but it's a perms change. | After rebuild, confirm panel passes `IsolationSelfTest` / starts clean. |
| 🟢 | **Unattended autonomy** | Agent now asks before using a destination/secret you didn't name; more requests get held for approval. | Expect more prompts on long runs — not a break, just slower. |

### Must-verify-before-pull checklist
- [ ] Back up **postgres + `keys/`** (data-loss gate).
- [ ] `git log --stat HTB-V1.1..origin/main -- db/migrations/` — are there migrations? how many?
- [ ] Rebuild worker → `/worker-verify` as uid 10001 → crack, seclists `dns-subdomains`, john-jumbo, AD venv all present.
- [ ] Diff merged `docker-compose.yml`; bring stack up with **orbstack** overlay `--no-build`; all 6 services healthy.
- [ ] Set HTB env toggles (`ARTEX_NOT_FOUND_STORM=off`, review backoff) so brute force still works.
- [ ] Panel passes isolation self-test; `ARTEX_SANDBOX=required`, `ARTEX_LANDLOCK=enforce` intact.
