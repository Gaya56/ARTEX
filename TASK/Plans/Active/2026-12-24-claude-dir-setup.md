# Plan: Stand up a `.claude/` directory (reusable role + workflows)

Status: Active · Created 2026-12-24

## Goal
Codify my role and the repetitive work so it's reusable instead of re-derived
each session. Turn the things we keep doing by hand into `.claude/` commands/skills.

## Why
Much of what we do repeats: VPN swap, adding worker tools + rebuild + verify,
stack launch, debugging, backup→merge→rebuild gate. Worth setting up once.

## Candidate workflows to codify (from real sessions)
- **vpn-swap** — install a new `~/htb/htb.ovpn` from `TASK/VPN/*.ovpn`, safety-grep, connect, verify `tun0` (per `TASK/How-To/HTB-VPN-connect.md`).
- **stack-up** — launch/verify ARTEX: `docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d` (NO `desktop.yml`), check 8787/runner/VPN.
- **worker-tool-add** — edit `Dockerfile.worker`, rebuild worker, re-verify tools **as uid 10001**, commit.
- **skills-perms-fix** — `chmod -R go-w skills` when the panel fail-closes on world-writable skills, then restart panel.
- **main-merge-gate** — backup (DB+data+keys) → merge → resolve → compile/verify → rebuild → approval → recreate → verify (the rebuild runbook).
- **health-check** — the post-restart task-ready checklist.

## Likely form (decide smallest fit when we start)
- `.claude/commands/*.md` slash commands for each workflow, and/or skills.
- Role/responsibilities sourced from current `CLAUDE.md` (don't duplicate — reference it).
- Possibly `.claude/settings.json` allowlist for the safe read-only commands we run constantly.

## Hard rules (scope guard)
- Automation only. Must NOT weaken sandbox/egress gates or auto-run destructive steps
  (no auto merge/push/recreate/rebuild without a human go).
- Keep secrets out (`.ovpn`, keys). Commit to `HTB`.

## Depends on
Do after the main-delta review (Task 1) is decided, so the `.claude/` setup reflects
whatever branch state we land on.
