# Side task: cycle the stale worker onto the merged image + deploy housekeeping

**Branch:** `HTB-V1.1`  ·  **Created:** 2026-12-25  ·  **Status:** CLOSED 2026-12-25 — resolved on its own.

> **Closed:** after Resume, ARTEX **auto-cycled the per-task worker** — `artex-worker-5` now runs the
> new `artex-worker:local` image (`ac715600…`), replacing the old `91fe01a…`. So Task A was achieved
> without manual `docker rm` (no stale old-image worker left). Task B housekeeping (commit deploy log,
> retire plans to `Done/`) is done. The `chmod -R go-w skills` standing rule is captured in file-memory
> and the keep-warm/How-To. Nothing left to do; filed for the record.

**Why:** after the main-adopt deploy (2026-12-25), task 5 (HTB Caption) was resumed and ARTEX
**reused the persistent per-task worker container** `artex-worker-5` on the **old pre-merge image**
(`91fe01a85fcb`) instead of the new `artex-worker:local` (`ac715600db48`). The per-task **egress**
proxy already cycled to new. So the running task works (old image has all core HTB tools) but is
**missing h2csmuggler + the merged worker code**. The egress approval, task record, and task
workspace all persist in the DB + named volumes, so cycling the worker is safe.

---

## Task A — cycle the worker onto the new image

Do this **between intents** (less disruptive); the main agent already plans for worker death
("continue 381's plan, do not redo recon"), so a mid-run intent just gets re-dispatched.

- [ ] **A1 — confirm it's still stale:** `docker ps --filter name=artex-worker-5 --format '{{.Image}} {{.Status}}'` → still `91fe01a…`? (if already `artex-worker:local` / `ac715600…`, ARTEX cycled it on its own → skip Task A).
- [ ] **A2 — check it isn't mid-intent:** `docker logs --tail 20 artex-worker-5` (idle = safe; actively streaming a command = wait for a quiet moment or accept one re-dispatch).
- [ ] **A3 — remove it:** `docker rm -f artex-worker-5`. ARTEX respawns a fresh worker on `:local` for the next dispatched intent.
- [ ] **A4 — verify new image:** after the next intent, `docker ps --filter name=artex-worker-5 --format '{{.Image}}'` → `artex-worker:local`; spot-check a new tool, e.g. `docker exec artex-worker-5 bash -c 'command -v h2csmuggler'`.
- [ ] **A5 — confirm egress still fine:** target requests not 403ing (agent re-requests egress if so, per its handoff).

**Safety net:** margo cookie lives in the task workspace volume (and the password is stored in the
DB), so if the fresh worker's authed requests fail, the agent re-logs in. Nothing unrecoverable.

---

## Task B — deploy housekeeping (commit when ready)

- [ ] **B1 — commit the deploy record:** the execution-log append in
  `TASK/Plans/Active/2026-12-24-main-adopt-rollout.md` is uncommitted.
  `git add TASK/Plans/Active/2026-12-24-main-adopt-rollout.md && git commit -m "docs(htb): log main-adopt deploy — live on HTB-V1.1, verified"` (push only if asked).
- [ ] **B2 — decide on `TASK/HTB-Boxes/`** (untracked) — commit or leave local.
- [ ] **B3 — retire the plans:** once the deploy is settled, move the rollout plan + delta-review
  from `TASK/Plans/Active/` to `TASK/Plans/Done/` (per the rollout plan's own Task 4), and this file too.

---

## Notes / standing rules reinforced by this deploy

- **After any upstream merge: `chmod -R go-w skills` before recreating the panel** — new skill files
  check out group/other-writable and the fail-closed `IsolationSelfTest` will crash-loop the panel
  (health 000). See file-memory `merge-redeploy-skills-perms`.
- Recreate command that preserves volume topology + spares paused per-task infra:
  `docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d --no-build` (no `--remove-orphans`).
- Rollback (if ever needed): `up -d` the `:rollback-pre-merge` images + restore the latest
  `backups/artex-db-*.sql.gz`.
