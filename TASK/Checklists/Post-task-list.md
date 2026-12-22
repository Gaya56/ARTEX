# ARTEX: post-task setup checklist (HTB)

What to check right after you click **Create** on a task, so the run actually works.
Learned Dec 16, 2026 on HTB "Analysis".

## Before Create (only if the Codespace restarted)

| Step | Where | What |
|---|---|---|
| 1 | Codespace terminal | `sudo openvpn --config ~/htb/htb.ovpn --daemon htbvpn --log ~/htb/openvpn.log --writepid ~/htb/openvpn.pid` |
| 2 | Codespace terminal | `ip addr show tun0`: you should see a 10.10.x.x address |
| 3 | Codespace terminal | `docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d` (Codespace: 2 files, **no** `desktop.yml`) |
| 4 | HTB site | Check the box IP. It changes when the box respawns, so put the new IP in the Goal |

## After Create

| Step | Where (in the task) | What to do | Good sign |
|---|---|---|---|
| 1 | **Overview > Goal management** | Check the goals were split right | Your goals listed as "In progress" |
| 2 | **Overview > Operation constraints** | Check the rules | Allow = box IP only; Deny = your limits |
| 3 | **Overview > Test scope** | If no "Scope approval needed" banner showed: set the kind to **IP**, type the box IP, then click **+ Add** | Box IP listed as **Manual** |
| 4 | **Overview > Task egress** | Click the refresh arrow | **Enforced allowlist** shows the box IP |
| 5 | **Task egress** log | Wait about 1 minute | Rows saying **allow** on box IP :53 / :80 |
| 6 | **Sessions** | Watch a worker | Real nmap / curl output, not errors |

## Lessons

- **Empty Test scope = no network.** Turbo approves requests, but it never opens the network. Only an approved Test scope entry does.
- **Turbo can add scope itself.** A Turbo row like `analysis.htb` is fine.
- **"allow" only means the proxy let it out.** The real answers show in Sessions.
- **Error `chdir to /workspace/i<N>` (exit 127)** means the runner and server are using different storage. Fix: add `COMPOSE_PROJECT_NAME=artex` to `.env`, run the stack with the 2 compose files above, and remove the old `artex-worker-1` container. Do the fix in the Codespace with Claude Code, not in the UI.
- **The IP changed or the run is messy?** Delete or archive the task and recreate it. Don't patch it.
- **Never add `docker-compose.desktop.yml` in a Codespace.** It's Docker-Desktop-only and swaps the host binds (`./data`, `./keys`, `./skills`) for empty named volumes, which recreates the app container onto empty keys/skills and crash-loops it (fail-closed self-test). The Codespace uses host binds: `docker-compose.yml` + `docker-compose.orbstack.yml` only. (Data isn't lost — it stays in `./data`, `./keys`, `artex_pgdata` — but the app won't start until you drop `desktop.yml` and recreate.)
