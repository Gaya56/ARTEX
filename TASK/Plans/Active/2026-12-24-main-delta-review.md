# Plan: Define the `origin/main` delta (review only, no pull)

Status: Active · Created 2026-12-24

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
