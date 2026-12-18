# ARTEX pre-task checklist

Run this before writing any ARTEX task. Goal: don't start a run and discover mid-task
that a tool is missing or the worker can't reach the target. (Dec 18, from HTB Analysis
task 2 — where rebuilding the worker image with the AD toolset first is what made the run clean.)

## 1. Tools — does the worker have every command the task needs?
- List the commands the task's steps actually call (e.g. nmap, ffuf, nxc, impacket,
  bloodhound-python, smbclient, ldapsearch, kerbrute, proxychains4).
- Check what the worker image already ships. Baseline worker had only:
  nmap, ffuf, nc, python3, curl. Anything beyond that was added to Dockerfile.worker.
- Host tools and main-container tools are INVISIBLE to the worker — only what's baked
  into the worker image counts.
- Missing tools → add to Dockerfile.worker and rebuild the worker image (don't rely on
  host installs).

## 2. Reach — can the worker get to the target, and in which direction?
- Egress: is the box IP + domain in the task's egress allowlist, on every port the task
  needs? A host-level allow covers all ports to that host.
- Scope: box IP added in Overview > Test scope (RFC1918 denied by default).
- Direction matters: the worker is OUTBOUND-ONLY through the SOCKS proxy.
  - No reverse shell can come back in → use a BIND shell (box listens, worker connects
    in) and add the bind port to egress.
  - This single fact reshaped the whole foothold plan on task 2.
- Browser needed? ARTEX has built-in shared headless browser (through the same proxy) —
  turn it on per task for login/upload pages.

## 3. Proof — one smoke test before the run.
- Run one command that proves both tools and reach work together, through the real proxy.
- Example from task 2: `pch nxc smb 10.129.96.228` reached DC-ANALYSIS through the
  SOCKS proxy. That one line confirmed the AD tools worked AND the network path was open.
- Only write/start the task once the smoke test passes.

## Watch-outs seen so far
- `pip install netexec` silently pulls latest deps and breaks at runtime — install its
  pinned lockfile set instead.
- Only Dockerfile.worker + scripts/pch were changed for the AD build; nothing committed.
- Sandbox hardening (read-only rootfs, cap-drop ALL, no-new-privileges, per-task net)
  stays untouched — only packages get added to the image.
