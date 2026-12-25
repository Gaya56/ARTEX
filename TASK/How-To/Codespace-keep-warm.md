# How-To: Codespace health monitor + keep-warm

Keep the ARTEX stack reachable while you're away from the desk, and know the hard limits.

## What's running (local-only, not in git)

A tiny background loop checks the panel and logs one line every 5 min.

| Thing | Path |
| --- | --- |
| Launcher (idempotent, SessionStart hook) | `.claude/hooks/health-monitor.sh` |
| Hook wiring | `.claude/settings.local.json` → `SessionStart` |
| Log / pidfile | `~/.artex-health-monitor.log` · `~/.artex-health-monitor.pid` |

These three are **gitignored on purpose** — personal to your Codespace, not team config.

```bash
tail -f ~/.artex-health-monitor.log          # watch heartbeats (health=200 every 5 min)
kill $(cat ~/.artex-health-monitor.pid)      # stop it
bash .claude/hooks/health-monitor.sh         # (re)start it; safe to run repeatedly
ARTEX_HEALTH_INTERVAL=120 bash .claude/hooks/health-monitor.sh   # custom interval (seconds)
```

## Keep-warm: what actually holds the Codespace open

Per GitHub's docs, the idle timer is reset by **user presence** (typing/mouse) and **terminal
input/output** — *not* guaranteed by a detached loop that only writes to a file. So the monitor's
keep-warm effect is **best-effort**. Two hard limits no hook can beat:

- **12-hour max lifetime** per Codespace, regardless of activity or settings.
- Default **idle timeout = 30 min** (range 5–240 min).

## Fallback — the guaranteed lever (do this if best-effort isn't enough)

Raising the idle timeout is the only reliable knob. It applies to **new** Codespaces only — a
running Codespace's timeout is fixed at creation.

1. **Web:** github.com → Settings → Codespaces → **Default idle timeout** → `240` min → Save.
2. **Or per-Codespace at creation:**
   ```bash
   gh codespace create --repo Gaya56/ARTEX --branch HTB-V1.1 --idle-timeout 240m
   ```
3. Then the health monitor (above) rides along for monitoring; the 240-min timeout does the real
   keep-warm, still capped at the 12-hour lifetime.

## Cost note

A running Codespace bills compute hours continuously, used or not. Keeping it warm = paying for the
whole window. Stop it from the GitHub UI (or `gh codespace stop`) when you're truly done; the ARTEX
Postgres/data volumes persist across stop/start.
