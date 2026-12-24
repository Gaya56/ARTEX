---
description: Launch the ARTEX stack in this Codespace and verify it's healthy
argument-hint: "[optional: 'verify' to only check, no launch]"
---

Bring up / confirm the live ARTEX stack. Runbooks: `TASK/Checklists/pre-task-checklist.md`,
`TASK/Checklists/Post-task-list.md`. Do a read-only check before any restart — don't rebuild
when a check suffices (CLAUDE.md).

1. **Look first:** `docker compose -p artex ps` and `git status -s`. If `$ARGUMENTS` is `verify`,
   skip step 2.
2. **Launch** (host binds preserved, no new volumes) — **exactly two compose files, NEVER
   `docker-compose.desktop.yml`** (Desktop-only → swaps host binds for empty named volumes →
   crash loop):
   `docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d --no-build`
3. **Verify, in order — stop and report on any failure:**
   - Panel: `curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:8787/` and `/dashboard/` → 200.
   - Postgres: `docker inspect -f '{{.State.Health.Status}}' artex-postgres-1` → healthy.
   - Sandbox posture intact: panel env has `ARTEX_SANDBOX=required`, `ARTEX_LANDLOCK=enforce`.
   - Host binds live (not empty volumes): `./data`, `./keys`, `./skills` mounted; `keys/` populated.
   - VPN: `ip -4 addr show tun0` shows 10.10.x.x (else run `/vpn-swap`).
4. **If the panel crash-loops on the isolation self-test** (skills world/group-writable after a
   checkout/merge): `chmod -R go-w skills && docker restart artex-artex-1`, then re-check step 3.

Report a short pass/fail table. Do NOT rebuild, recreate with `-V`, or touch `artex_pgdata`.
