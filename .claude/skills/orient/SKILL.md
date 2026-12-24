---
name: orient
description: Use at the start of any ARTEX task, before exploring the codebase, to find the right doc, runbook, or command. Maps the repo's own knowledge (docs/, TASK/, .claude/commands/) so work starts from the documented source of truth instead of guesswork.
---

# Orient — find the right ARTEX knowledge first

ARTEX keeps its knowledge in three places. Read the matching one **before** exploring code or
acting. Do not duplicate these files — link to them. This is a map, not a copy.

## 1. Pick by topic

| If the task touches… | Read first |
| --- | --- |
| architecture, how the pieces fit | `docs/ARCHITECTURE.md` |
| sandbox, isolation, Landlock | `docs/SANDBOX.md`, `docs/LANDLOCK.md`, `server/` isolation (`IsolationSelfTest`) |
| egress, network, target scope | `docs/network-access.md`, `docs/traffic-*.md` |
| MCP servers / containers | `docs/MCP_SERVER.md`, `docs/MCP-CONTAINERS.md` |
| ops, deploy, rebuild | `docs/OPS.md`, `docs/local-systemd-deployment.md` |
| prior rebuild/worker plans | `docs/superpowers/plans/` |

## 2. Repeatable ops → use the command, not memory

| Task | Command | Backing runbook |
| --- | --- | --- |
| swap HTB VPN | `/vpn-swap` | `TASK/How-To/HTB-VPN-connect.md` |
| launch + verify the stack | `/stack-up` | `TASK/Checklists/` |
| verify worker toolset (uid 10001) | `/worker-verify` | `TASK/Tools-and-Agents.md` |
| add a worker tool | `/worker-tool-add <tool>` | `TASK/How-To/Worker-AD-tools.md` |

## 3. Where the rest lives

- **Checklists** (pre/post task): `TASK/Checklists/`
- **Active plans**: `TASK/Plans/Active/` (done → `TASK/Plans/Done/`)
- **Worker / MCP / agent inventory**: `TASK/Tools-and-Agents.md`
- **Role + hard rules**: `CLAUDE.md` (auto-loaded; its *Source of Truth* and *Capabilities* sections govern)

## Rules
- If docs and code disagree, trust the code, read enough to confirm, and report the gap.
- Follow a runbook, but verify its command still matches this branch and the live environment.
- Never invent a target IP/domain/port, a missing file, or repo state — find it or ask.
- When a repeatable lesson is verified, add it to the matching `TASK/` file so this map grows.
