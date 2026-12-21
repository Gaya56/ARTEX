# ARTEX Rebuild and Redeployment Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Safely rebuild and redeploy the merged ARTEX `HTB` branch while preserving the live box run, HTB-specific changes, VPN access, data, secrets, and a clear rollback path.

**Architecture:** Rehearse from the current `HTB` branch, preserve the existing worktree state, run repository and Docker validation before changing the active stack, then rebuild the panel/runner and build-only worker/egress images, restart only after a backup and a final approval gate, and validate Landlock, VPN routing, MCP, AD tools, and target scope.

**Tech Stack:** Docker Compose, PostgreSQL 16, Go, Linux Landlock, OpenVPN, HTB task egress, NetExec/Impacket/BloodHound, browser MCP.

**Spec:** This plan is based on the user's explicit instruction not to begin until they say "go", the current repository state, [TASK/Checklists/pre-task-checklist.md](/workspaces/ARTEX/TASK/Checklists/pre-task-checklist.md), [TASK/Checklists/Post-task-list.md](/workspaces/ARTEX/TASK/Checklists/Post-task-list.md), [docs/LANDLOCK.md](/workspaces/ARTEX/docs/LANDLOCK.md), [docs/SANDBOX.md](/workspaces/ARTEX/docs/SANDBOX.md), and [docs/OPS.md](/workspaces/ARTEX/docs/OPS.md).

## Global Constraints

- Do not rebuild, restart, merge, push, stash, delete, or change application data until the user explicitly gives the go-ahead after their current HTB box is finished.
- Keep `ARTEX_LANDLOCK=enforce` unless the user approves a separate change.
- Keep `ARTEX_SANDBOX=required`.
- Keep the HTB VPN profile outside the repository at `~/htb/htb.ovpn`; never print or commit key material.
- Do not use or expose real credentials, tokens, passwords, private keys, or unredacted setup logs.
- Preserve existing task data, PostgreSQL data, `keys/`, and `data/`.
- The live deployment is currently serving HTTP 200 on `127.0.0.1:8787`.
- The live deployment is currently backed by process `1192` and Docker services `artex-artex-1`, `artex-artex-runner-1`, and `artex-postgres-1`.
- No target IP is assumed. The target IP and scope are collected from the active HTB task when testing starts.
- The current worktree must be inspected immediately before implementation because it has staged and unstaged HTB changes.

## Review Focus

- Staged or unstaged HTB changes may be lost: preserve every existing change before switching or rebuilding.
- A merge may make the database require migration support: back up PostgreSQL and keys before restart.
- Missing build-only images fail worker and egress startup: build `artex-worker:local` and `artex-egress-proxy:local`.
- A rebuild can replace the live container without replacing data: verify data and key mounts before and after.
- Landlock may be unavailable or enforced differently in Docker: use `enforce` and verify real worker behavior, not runner health alone.
- A target scope entry can block every HTB connection: verify the exact box IP/domain in task scope and egress logs.
- MCP/browser configuration may depend on database state: verify registrations and enabled agents after deployment.

---

### Task 1: Stop and preserve the current worktree

**Files:**
- No source-file edits
- Preserve: `/workspaces/ARTEX`
- Backup: database dump, `keys/`, and `data/` using repository scripts

**Interfaces:**
- Consumes: current branch `HTB`, merge commit `4501ee0c`, existing staged and unstaged worktree changes
- Produces: a recorded baseline and a recoverable stash or commit containing every pre-existing HTB change

- [ ] **Step 1: Confirm the user has explicitly authorized the rollout and that the current box run is finished.**

- [ ] **Step 2: Capture baseline evidence.**

Run: `git --no-pager status --short --branch`
Expected: branch and current modifications are printed before any mutation.

Run: `curl -sS -o /dev/null -w 'HTTP %{http_code}\n' --max-time 5 http://127.0.0.1:8787/`
Expected: `HTTP 200`.

Run: `docker compose ps`
Expected: panel, runner, and PostgreSQL show current status.

- [ ] **Step 3: Verify that no existing untracked or staged file can be confused with the rollout.**

Run: `git --no-pager diff --cached --stat && git --no-pager diff --stat && git --no-pager ls-files --others --exclude-standard`
Expected: staged, unstaged, and untracked HTB changes are all listed with no redacted or unknown item.

- [ ] **Step 4: Preserve local changes without changing branch history.**

If and only if the worktree contains changes, run: `git stash push --include-untracked -m 'ARTEX pre-rebuild preservation'`
Expected: working tree is clean and the stash is visible.

Do not use `git reset --hard`, `git clean`, or `git checkout --`.

- [ ] **Step 5: Back up database, task data, and key material.**

Run: `scripts/backup.sh --with-data --keep 30`
Expected: a database dump and data archive are created; report only the backup paths, never their contents.

Record an inventory of `keys/` and the timestamped backup location.

### Task 2: Verify repository and build prerequisites

**Files:**
- Inspect only; no edits unless a verification failure identifies a required source fix
- Read: `docker-compose.yml`, `Dockerfile`, `Dockerfile.runner`, `Dockerfile.worker`, `Dockerfile.mcp-cve`, `Dockerfile.egress-proxy`, `.env`, `scripts/verify.sh`

- [ ] **Step 1: Confirm required local images and Docker access.**

Run: `docker compose version && docker info --format '{{.ServerVersion}}'`
Expected: Compose and Docker both respond.

Run: `docker compose config --quiet`
Expected: no compose configuration errors.

- [ ] **Step 2: Reapply or verify the preserved HTB worktree changes before build.**

Pop the preservation stash or restore the exact preserved commit/content only after confirming it is the stash created in Task 1.

Expected: [TASK/How-To/HTB-VPN-connect.md](/workspaces/ARTEX/TASK/How-To/HTB-VPN-connect.md), [TASK/How-To/Worker-AD-tools.md](/workspaces/ARTEX/TASK/How-To/Worker-AD-tools.md), [TASK/Tools-and-Agents.md](/workspaces/ARTEX/TASK/Tools-and-Agents.md), and the HTB MCP/worker additions remain present.

- [ ] **Step 3: Run the repository verification suite.**

Run: `scripts/verify.sh`
Expected: formatting, build, vet, tests, web checks, and shell checks pass or any failure is explicitly documented before deployment.

Run: `go test ./landlock ./cmd/artex-exec-wrap ./sandbox`
Expected: Landlock, wrapper, and sandbox package tests pass.

- [ ] **Step 4: Verify the Landlock mode remains `enforce`.**

Run: `grep -E '^ARTEX_LANDLOCK=' .env 2>/dev/null || true`
Expected: no entry means Compose default `enforce`; if an entry exists, it must be `ARTEX_LANDLOCK=enforce`.

Do not switch to `required` or `off` during this rollout.

### Task 3: Build replacement images separately from the live stack

**Files:**
- No source edits
- Builds: `artex:local`, `artex-runner:local`, `artex-worker:local`, `artex-egress-proxy:local`

- [ ] **Step 1: Build panel and runner images without restarting the stack.**

Run: `docker compose build artex artex-runner`
Expected: both images build successfully.

- [ ] **Step 2: Build worker and egress images explicitly.**

Run: `docker compose --profile build-only build artex-worker artex-egress-proxy`
Expected: `artex-worker:local` and `artex-egress-proxy:local` exist and both build successfully.

- [ ] **Step 3: Record image IDs and old container IDs.**

Run: `docker compose images`
Run: `docker compose ps -q`
Expected: replacements and old live container IDs are recorded for rollback.

### Task 4: Recreate the stack and verify persistence

**Files:**
- Runtime: `docker-compose.yml`, `.env`, `data/`, `keys/`, `backups/`

- [ ] **Step 1: Recreate only the application stack.**

Run: `docker compose up -d --remove-orphans`
Expected: PostgreSQL, runner, and panel become healthy; worker and egress images are not started globally.

- [ ] **Step 2: Verify HTTP and service health.**

Run: `curl -fSs http://127.0.0.1:8787/api/health`
Expected: HTTP 200 and a valid health response.

Run: `docker compose ps`
Expected: panel, runner, and PostgreSQL are running and runner/PostgreSQL report healthy.

- [ ] **Step 3: Verify persisted application state.**

Check: existing tasks remain visible only if the database schema and keys loaded successfully.

Check: login sessions and sealed settings are usable without any key rotation.

If login or key-dependent settings fail, stop further rollout actions and restore the backed-up database and keys before continuing.

- [ ] **Step 4: Verify compose runner health without printing secrets.**

Run: `docker compose exec artex-runner sh -lc 'curl -fsS -H "Authorization: Bearer ${ARTEX_RUNNER_TOKEN}" http://127.0.0.1:8789/v1/health'`
Expected: runner returns a valid health response or an explicit sandbox diagnostic.

Do not print or store the runner token.

### Task 5: Verify worker tooling and sandbox behavior

**Files:**
- Test only; no persistent source edits
- Worker: `artex-worker:local`

- [ ] **Step 1: Run repository Docker Landlock checks.**

Run: `ARTEX_SANDBOX_DOCKER_TEST=1 go test -count=1 -v ./sandbox -run '^(TestDockerSandboxLandlockPolicy|TestDockerLandlockModesOnUnsupportedKernel)$'`
Expected: both named tests pass.

- [ ] **Step 2: Spawn a disposable worker and prove it is isolated.**

Run: `docker run --rm artex-worker:local sh -lc 'id; test -w /tmp; test -w /home/exec; command -v nxc; command -v secretsdump.py; command -v bloodhound-python; command -v nmap; command -v pch'`
Expected: uid `10001`, writable `/tmp` and `/home/exec`, and required commands exist.

This is an executable-image check, not a full Landlock/egress check.

- [ ] **Step 3: Create a disposable scoped task only after the user supplies the box IP and domain.**

Verify in the task UI:
- Test scope contains the exact box IP.
- Task egress allowlist contains the same IP.
- Both `nxc` and `pch nxc smb <box-ip>` are available.
- Out-of-scope access is denied.

Expected: proxy logs show allowed traffic only to the approved target and real worker output is visible.

- [ ] **Step 4: Stop the disposable task or delete it after validation.**

Expected: no permanent HTB task, credential, archive, or target data is left behind beyond normal audit logs.

### Task 6: Verify VPN, MCP, browser, and UI behavior

**Files:**
- Runtime only
- Recheck: `TASK/Tools-and-Agents.md`

- [ ] **Step 1: Verify the Codespace tunnel remains active.**

Run: `ip -4 -o addr show tun0`
Expected: a `10.10.x.x/23` address is visible.

Run: `pgrep -a openvpn`
Expected: the existing `htb` OpenVPN process is running.

- [ ] **Step 2: Verify browser MCP and CVE MCP state.**

Check System settings:
- `browser` is enabled and visible to intended agents.
- `cve-mcp` profile is loaded if it is intended for the rollout.
- No unintended MCP server is enabled.

- [ ] **Step 3: Verify a browser request and a simple MCP read.**

Expected: browser tooling starts through the existing proxy and MCP read-only task tools respond without exposing credentials.

Do not use an actual exploit or target action until scope and sandbox checks pass.

- [ ] **Step 4: Verify core UI workflows.**

Check:
- Task creation works.
- Goal management and test scope render.
- Task egress page is readable.
- Sessions show worker output.
- Existing findings/tasks remain visible.

### Task 7: Rollback or finalize

**Files:**
- Rollback sources: timestamped database/data backup, `keys/`, previous container IDs, old branch merge commit

- [ ] **Step 1: If any critical check fails, stop the rollout.**

Critical failures:
- HTTP 200 or runner health is lost.
- PostgreSQL migration or key loading fails.
- Worker image cannot spawn.
- Egress scope is not enforced.
- Landlock `enforce` cannot be confirmed and the user has not approved `off`.
- Browser or MCP state is missing unexpectedly.
- Existing data is inaccessible.

Run: `docker compose ps`
Expected: the failing component is identified without restarting unrelated services.

- [ ] **Step 2: Restore service containers to the recorded image IDs.**

Run: `docker compose up -d --force-recreate artex artex-runner postgres`
Expected: only after the previous container/image IDs are confirmed and the user approves rollback.

- [ ] **Step 3: Restore data or keys only if needed.**

Use the database and data backup created in Task 1.

Do not rotate or replace `jwt.key` or `secret.key` unless the key restoration itself fails and the user approves a new key setup.

- [ ] **Step 4: Finalize only after all smoke checks pass.**

Report:
- deployed commit,
- image IDs,
- HTTP health,
- runner health,
- PostgreSQL status,
- VPN tunnel address,
- Landlock result,
- worker tooling,
- MCP/browser state,
- scope and egress result,
- rollback backup location.
