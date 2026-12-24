# Adopt `origin/main` (145 commits) without regressing HTB — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **DO NOT START** — this plan is written for review only; wait for explicit go.

**Goal:** Bring the 145 upstream commits into `HTB-V1.1` so we gain the new capability/accuracy, while keeping our configs intact and switching off the on-by-default guardrails that would choke HTB work.

**Architecture:** Isolate the merge on a side branch (worktree off `head`) so the live stack's host-bind tree is untouched; merge → resolve the 4 auto-merge files → neutralize HTB-hostile defaults → build images off-line → verify as uid 10001 → only then recreate the live stack and fast-forward `HTB-V1.1`. Fully reversible at every gate (rollback image tag + DB/keys backup).

**Tech Stack:** git, Docker + docker-compose (orbstack overlay), Go (panel/runner), the worker image (`Dockerfile.worker`), postgres.

**Spec:** `TASK/Plans/Active/2026-12-24-main-delta-review.md` (the delta review: 20 ahead / 145 behind, no merge conflicts, breakage ranking + watch-outs).

## Global Constraints

- `ARTEX_SANDBOX=required` and `ARTEX_LANDLOCK=enforce` stay on; do not weaken caps / read-only rootfs / network isolation.
- Stack launches with the **orbstack** overlay only: `docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d --no-build`. **Never** `docker-compose.desktop.yml`.
- Our 20 HTB commits stay in HTB branches — **never merged up to `main`**. `main` only flows down.
- Preserve worker tools: `crack`, seclists `dns-subdomains` (20k), john-jumbo (`/opt/john-jumbo/run/john`), AD venv (`/opt/ad/bin`), rockyou readable.
- Back up **postgres + `keys/`** before any recreate/migration. Never commit `.ovpn` or key material.
- **No `git pull`/`merge`/rebuild/recreate/push without explicit approval.** Keep a rollback image tag.

## Review Focus

- **Brute-force throttle (#2045):** a long `ffuf`/`gobuster` run must still return full results, not be auto-stopped — pinned in Task 3 (toggle) + Task 5 (live test).
- **Idle tunnel cutoff (#2176):** a shell idle >15 min must not silently drop, or we must know the keepalive — pinned in Task 5.
- **Decoy-only proof refused (#2174):** a real hidden/unlinked path on a known box must still be accepted as a finding — pinned in Task 5.
- **Worker image regression:** all our tools present and runnable as uid 10001 after the `proxyguard` auto-merge — pinned in Task 4.
- **DB migrations on redeploy:** task data + key tables survive; row counts match pre-merge — pinned in Task 0 (backup/count) + Task 5 (verify).

---

### Task 0: Pre-flight — record state, back up, count migrations

**Files:** none changed (read + backup artifacts only).

- [ ] **Step 1:** Record baseline: `git -C /workspaces/ARTEX rev-parse HEAD`, `docker ps`, live image IDs, `git rev-list --left-right --count origin/main...HTB-V1.1` (expect `145  20`).
- [ ] **Step 2:** Count migrations in the delta: `git log --stat HTB-V1.1..origin/main -- db/migrations/`. Record how many and their names.
- [ ] **Step 3:** Back up postgres: `docker exec artex-postgres-1 pg_dumpall -U <user> > ~/artex-backups/pg-$(date +%F).sql` (verify file size > 0).
- [ ] **Step 4:** Back up `keys/` and `data/` (tar to `~/artex-backups/`, outside the repo).
- [ ] **Step 5:** Tag current live images as rollback, e.g. `docker tag artex-worker:local artex-worker:rollback-pre-merge` (repeat for panel/runner/egress-proxy/mcp).
- [ ] **Gate:** backups exist and are non-empty; migration count is known. If migrations exist and a backup failed → STOP.

---

### Task 1: Isolate the merge (worktree off current HEAD)

**Files:** new worktree dir (outside the live checkout), branch `HTB-V1.1-merge-main`.

- [ ] **Step 1:** `git -C /workspaces/ARTEX worktree add ../ARTEX-merge -b HTB-V1.1-merge-main HTB-V1.1`.
- [ ] **Step 2:** Confirm the live stack still binds the original `/workspaces/ARTEX` tree (worktree is a separate dir; running containers unaffected).
- [ ] **Gate:** worktree ready, live stack untouched.

---

### Task 2: Merge `origin/main`, resolve the 4 overlaps, compile

**Files (expected auto-merge):** `docker-compose.yml`, `Dockerfile.worker`, `traffic/wire.go`, `.gitignore`.

- [ ] **Step 1:** In the worktree: `git merge origin/main` (expected: clean, per `merge-tree` dry-run — no conflict markers).
- [ ] **Step 2:** Review each of the 4 files' diff and confirm our customizations survived:
  - `Dockerfile.worker`: crack + seclists + john-jumbo layers intact **and** the new `internal/proxyguard/` COPY present.
  - `docker-compose.yml`: our orbstack/MCP profile bind intact **and** new env lines present.
  - `.gitignore`: our `.claude/*` allow-rules intact.
  - `traffic/wire.go`: merged cleanly, no lost HTB edits.
- [ ] **Step 3:** Compile: run the repo's `verify.sh` (or `go build ./...`). Expected: builds clean.
- [ ] **Step 4: Commit** the merge in the worktree branch.
- [ ] **Gate:** compiles; all four files reviewed; our footprint intact. If a customization was dropped → fix in the merge commit before proceeding.

---

### Task 3: Neutralize the HTB-hostile defaults

**Files:** `docker-compose.yml` env (or `.env`), whichever the stack reads.

- [ ] **Step 1:** Set `ARTEX_NOT_FOUND_STORM=off` so long `ffuf`/`gobuster` runs aren't auto-stopped (#2045).
- [ ] **Step 2:** Review `ARTEX_TARGET_BACKOFF` — decide keep vs disable for HTB; record the choice.
- [ ] **Step 3:** Investigate off-switches for the 15-min idle tunnel cutoff (#2176) and 30-min login hold (#2110): grep the merged code for the env names; document what exists. If none, note the operational workaround (keepalive on held shells; feed only verified creds).
- [ ] **Step 4: Commit** the config changes with a message naming each toggle and why.
- [ ] **Gate:** toggles set + documented; unknowns (idle cutoff / login hold switches) explicitly recorded as found-or-not.

---

### Task 4: Build images off-line and verify the worker as uid 10001

**Files:** none (build + verify only).

- [ ] **Step 1:** Build replacement images from the worktree **without** touching live containers: worker, panel, runner, egress-proxy, mcp (tag `:merge` to keep them separate from `:local`).
- [ ] **Step 2:** Run `/worker-verify` (or the inventory loop) against the new worker image **as uid 10001 with `bash -c`** (not `-lc`): confirm `crack` (selftest), seclists `dns-subdomains` (20000 lines), john-jumbo PBKDF2, AD venv imports (`/opt/ad/bin/python3`), rockyou readable.
- [ ] **Step 3:** Confirm no tool regressed vs the rollback image.
- [ ] **Gate:** all images build; worker inventory 0 missing. If any tool missing → STOP, fix `Dockerfile.worker`.

---

### Task 5: Recreate the live stack and verify (REQUIRES EXPLICIT APPROVAL)

**Files:** none (deployment + verification).

- [ ] **Step 1: APPROVAL GATE** — confirm with the operator before recreating live services.
- [ ] **Step 2:** Bring up with the orbstack overlay `--no-build` using the `:merge` images; migrations run here — watch logs.
- [ ] **Step 3:** Verify health: HTTP panel (8787), runner (8789), postgres, persistence (task data + row counts match Task 0), VPN, MCP, target scope, isolation self-test passes (`ARTEX_SANDBOX=required`, `ARTEX_LANDLOCK=enforce`).
- [ ] **Step 4: Review-Focus live tests:** (a) long `ffuf` run returns full results, not auto-stopped; (b) a shell idle >15 min — does it drop? record; (c) on a known box, a real unlinked path is accepted as a finding, not refused as a decoy.
- [ ] **Gate:** all green. If persistence/key/migration/network/sandbox check fails → roll back to `:rollback-pre-merge` images + restore DB, and report.

---

### Task 6: Finalize (REQUIRES EXPLICIT APPROVAL)

**Files:** branch `HTB-V1.1`, this plan.

- [ ] **Step 1: APPROVAL GATE** — confirm before touching `HTB-V1.1`.
- [ ] **Step 2:** Merge `HTB-V1.1-merge-main` into `HTB-V1.1` (fast-forward if possible); push `origin/HTB-V1.1`.
- [ ] **Step 3:** Re-tag verified images as `:local`; remove the `:merge` tags.
- [ ] **Step 4:** Remove the worktree (`git worktree remove ../ARTEX-merge`); move this plan + the delta-review to `TASK/Plans/Done/`.
- [ ] **Step 5:** Log the outcome to the `upstream-main-review` Honcho session (what we pulled, toggles set, any behavior to watch).

---

## Rollback (any gate)

Recreate from `:rollback-pre-merge` images with the orbstack overlay; restore postgres from `~/artex-backups/pg-*.sql` and `keys/`/`data/` from the tar. `HTB-V1.1` is never touched until Task 6, so abandoning the worktree branch is a clean undo.
