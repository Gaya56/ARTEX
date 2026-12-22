# ARTEX worker: adding Active Directory tools

How we gave the worker the tools to go from web foothold into Active Directory
(SMB/LDAP, BloodHound, Kerberos, DCSync). Done Dec 17, 2026 for HTB "Analysis".

## What the problem was

The worker could do web recon (curl, ffuf, python3, nc, the custom nmap) but had
**nothing** for Active Directory. No nxc, impacket, bloodhound-python, smbclient,
ldapsearch or kerbrute. So after a web foothold the run had no way forward into AD.

## Why reverse shells don't work here (important)

The worker sits on an **inbound-isolated** Docker network and reaches the target
**only** outbound, through the task egress proxy (SOCKS5). The box has no route
back to the worker, so a reverse shell (box connects back to us) can **never land**.
Everything must be a **forward** connection: the worker connects *to* the box.
Good news: the whole AD path on Analysis (WinRM login, BloodHound over LDAP/SMB,
DCSync over SMB) is already forward, so missing tools were the only blocker.

## What we added

| Tool | For | How installed |
| --- | --- | --- |
| netexec (`nxc`) | SMB/LDAP/WinRM enum + exec | git tag v1.4.0, into venv `/opt/ad` |
| impacket (`secretsdump.py`, `addcomputer.py`, `rbcd.py`, `getST.py`, `mssqlclient.py`, `getTGT.py`, `GetUserSPNs.py`, ...) | DCSync, RBCD, Kerberos, MSSQL | comes with netexec's locked deps |
| bloodhound-python | BloodHound AD graph collection | pip `bloodhound==1.9.0` |
| smbclient, ldapsearch | SMB shares, LDAP queries | apt `smbclient`, `ldap-utils` |
| kerbrute | Kerberos user/pass spray | GitHub binary v1.0.3, checksum-pinned |
| volatility3 / `vol` | memory and dump analysis | PyPI `volatility3==2.28.2` in `/opt/ad` |
| `7z`, `7za`, `7zr` | archive extraction | apt `p7zip-full` |
| `RunasCs.exe` | Windows remote process execution | RunasCs v1.5 ZIP, SHA256-pinned |
| proxychains4 + `pch` wrapper | force every tool through the proxy | apt `proxychains4` + `scripts/pch` |
| Evil-WinRM | interactive WinRM sessions | Ruby gem 4.1, executable `/opt/ad/bin/evil-winrm` |
| Hashcat + rockyou | password/hash cracking | apt `hashcat`; `/opt/wordlists/rockyou.txt` |
| Tshark | packet capture and protocol analysis | apt `tshark` |
| LibreOffice / `soffice` | document extraction and conversion | apt `libreoffice-core`, `libreoffice-calc` |
| Chisel | SOCKS/proxy tunnel binary | pinned v1.12.0 Linux amd64 release |
| bloodyAD | AD object and ACL operations | pip 2.5.7 in `/opt/ad` |
| targetedKerberoast | targeted Kerberoasting | pinned git checkout, symlink on `/opt/ad/bin` |
| pyGPOAbuse | GPO abuse workflows | pinned git checkout at `/opt/ad/pyGPOAbuse` |
| CVE-2023-2255 PoC | LibreOffice CVE-2023-2255 evidence | pinned git checkout at `/opt/ad/cve-2023-2255` |

RunasCs is stored for SMB upload; it is not run directly inside Linux. Use `7z`
for dump/archive extraction and `volatility3` or `vol` for memory analysis.
Reverse-shell payloads do not need msfvenom because worker egress is outbound-only.

## How the proxy routing works (`pch`)

Only the custom nmap natively knew about the proxy. nxc/impacket/ldapsearch/
bloodhound don't speak SOCKS on their own, so we added `proxychains4` and a small
wrapper **`pch`**: it reads `$ALL_PROXY` (set per task), writes a proxychains
config into `/tmp` (the one writable spot on the read-only worker), and runs the
tool through it. Scope and the never-list still gate every connection, because it
still goes out via the same SOCKS proxy. Usage: `pch nxc smb <ip>`,
`pch bloodhound-python ...`, `pch secretsdump.py ...`.

## Result (smoke test, through the real proxy)

```text
[proxychains] Strict chain ... 1080 ... 10.129.96.228:445 ... OK
SMB  10.129.96.228  445  DC-ANALYSIS  [*] Windows 10 / Server 2019 Build 17763 x64
     (name:DC-ANALYSIS) (domain:analysis.htb) (signing:True) (SMBv1:False)
```

The box is the domain controller `DC-ANALYSIS` for `analysis.htb`. End-to-end path
works: worker -> proxychains -> egress proxy -> box.

## UI and MCP side

Installing a worker executable does **not** require an MCP or skill binding. Worker
commands run inside the worker container, while the UI bindings control whether
an agent can call MCP servers or invoke skills.

Verified MCP setup:

- `browser` is enabled and bound to all eight agents.
- `cve-mcp` is enabled and bound to all agents except Worker.
- CVE MCP is task-scoped stdio; add the runner profile in
  `config/mcp-profiles.json`, mount it in `docker-compose.yml`, and recreate the
  runner. Register it through **System → MCP** using name `cve-mcp`, transport
  `stdio`, and command `/usr/local/bin/cve-mcp-server`.
- Browser registration uses `playwright-mcp --headless --browser chromium
  --proxy-server http://127.0.0.1:8788`.

Skills are assigned additively through **System → Skill**. Worker and Pentest
have all 17 repository skills enabled; Planner, Report writer, Retest, Main,
Goal Decomposer, and Auto have the role-relevant subset. Do not revoke existing
skill rows when adding new tools.

Agent shell/model settings are independent of worker image contents:

- Interactive shell: Worker, Planner, and Pentest.
- Web search: Main, Planner, and Worker.
- GLM 5.3: Main, Planner, and Pentest.
- DeepSeek V4 Pro: Goal Decomposer, Worker, Auto, Report writer, and Retest.
- Max loop turns: `0` for unlimited.
- Run duration: `3600` seconds for Main, Planner, Worker, and Pentest.

Verify MCP visibility in the UI, and confirm persistence with:

```bash
docker compose exec -T postgres psql -U artex -d artex -c "
SELECT a.name AS agent, v.enabled
FROM agent_visibility v
JOIN agents a ON a.id=v.agent_id
JOIN mcp_servers m ON m.id=v.resource_id
WHERE m.name='cve-mcp' AND v.resource_kind='mcp'
ORDER BY a.name;
"

docker compose exec -T postgres psql -U artex -d artex -c "
SELECT a.key, count(*) FILTER (WHERE v.enabled) AS enabled_skills
FROM agents a
LEFT JOIN agent_skill_visibility v ON v.agent_id=a.id
GROUP BY a.id,a.key
ORDER BY a.id;
"
```

## Reusable playbook (adding any worker tool)

1. **Confirm real package names first**, in the exact base image — don't trust the
   obvious name. (`proxychains-ng` is actually the `proxychains4` apt package;
   `netexec` isn't on apt or PyPI at all.)
   `docker run --rm debian:bookworm-slim@<pin> sh -c 'apt-get update -qq; apt-cache policy <pkg>'`
2. **Validate the install in a throwaway container before editing the Dockerfile.**
   Full image rebuilds are slow; a one-off `docker run ... debian:bookworm-slim`
   that does the pip/apt install catches breakage in a minute.
3. **Edit `ARTEX/Dockerfile.worker`** — add a layer before `USER 10001:10001`.
   Install build deps, build into a venv at `/opt/ad`, then **purge the -dev/
   compiler packages** so the image stays lean (mirror the existing frida block).
   Add `/opt/ad/bin` to PATH but keep `/usr/local/bin` before `/usr/bin` so the
   custom nmap override still wins.
4. **Build:** `cd ARTEX && docker compose --profile build-only build artex-worker`.
   The runner uses `artex-worker:local` on the next spawn — no stack restart needed.
   Record the full image ID and replace the runner/worker cache only if the runner
   is already holding an older image session.
5. **Smoke test through the real proxy without running a task:** start the egress
   proxy scoped to the box, then run the tool via `pch`:

   ```bash
   docker network create smoke-net
   docker run -d --name smoke-proxy --network smoke-net \
     -e ARTEX_SCOPE_CIDRS=<box-ip>/32 -e ARTEX_SOCKS_PORT=1080 artex-egress-proxy:local
   docker run --rm --network smoke-net -e ALL_PROXY=socks5h://smoke-proxy:1080 \
     --entrypoint pch artex-worker:local nxc smb <box-ip>
   docker rm -f smoke-proxy && docker network rm smoke-net   # clean up
   ```

## Lessons / gotchas

- **Keep the sandbox exactly as-is.** We only added packages. Read-only rootfs,
  cap-drop ALL, no-new-privileges and the internal network are untouched.
- **Python version pins bite.** netexec v1.5.x needs Python 3.12; bookworm has
  3.11, so we pinned v1.4.0. Check `requires-python` before picking a version.
- **`pip install <poetry project>` ignores its lock file** and pulls latest deps,
  which broke nxc (dploot 4.x). Fix: export the project's `poetry.lock` to a pinned
  requirements set, install that, then the package with `--no-deps`.
- **`nxc --version` exits non-zero by design** — don't use it as a build/health
  gate (it aborts `set -e`). Verify with an import and the exec bit instead.
- **Do not purge Ruby or `gzip` after Evil-WinRM installation.** Ruby runtime,
  `gzip`, and Ruby readline support must remain for Evil-WinRM and Chisel.
- **Do not let pyGPOAbuse replace bloodyAD dependencies.** Install pyGPOAbuse with
  `--no-deps` after bloodyAD and verify both executables/imports before export.
- **Use `DEBIAN_FRONTEND=noninteractive` and preseed Tshark.** This prevents the
  Wireshark setuid prompt from blocking a non-interactive Docker build.
- **Verify the image, then commit Docker/config files together.** A successful
  Docker build does not prove an executable or PoC exists inside the image.
- **`/tmp` and `/home/exec` are the only writable paths** in a running worker
  (tmpfs); anything a tool writes at runtime must go there.
- **Tools that write next to their own script break on the read-only rootfs.**
  `jwt_tool` saves its `.ini`/logs in its script directory. Installing it under
  `/opt` (read-only at runtime) would make it fail mid-run. Fix: a wrapper copies
  `jwt_tool.py` into `$HOME/.jwt_tool` (writable tmpfs) on first use and runs it
  from there. Same idea for any self-writing tool.

## HTB box CLI tools (non-AD)

Added alongside the AD suite for web/greybox boxes (Bolt, CyberMonday, etc.):

| Tool | Install | Use |
|---|---|---|
| `sqlite3`, `mysql` (MariaDB client), `john`, `wfuzz` | apt | read leaked DBs, crack hashes, web fuzzing |
| `git`, `nc` | apt (base layer) | `.git` work, manual protocol talk |
| `git-dumper`, `jwt_tool` | `/opt/pentest` venv + wrappers | reconstruct a leaked `.git` tree; tamper/re-sign JWTs |

`hashcat`, `nmap`, `ffuf`, `curl`, `python3`, `ssh` were already present.
`docker`/`dive` and `chisel` are intentionally **not** added: image-layer analysis
is done host-side, and the worker's inbound-isolated network can't pivot (use
command execution instead). All binaries are root-owned `0755` and outside
`/app/skills`, so the exec user (uid 10001) can run them and the skill-isolation
self-test is unaffected.

## Verified fresh-image smoke test

```bash
cd /workspaces/ARTEX
docker image inspect artex-worker:local --format '{{.Id}} {{.Created}}'

docker run --rm artex-worker:local sh -c '
for t in evil-winrm hashcat tshark soffice chisel bloodyAD targetedKerberoast.py; do
  printf "%s: " "$t"
  command -v "$t" || echo MISSING
done
ls -d /opt/ad/pyGPOAbuse /opt/ad/cve-2023-2255 2>/dev/null || echo "MISSING PoC"
'
```

The current fresh image is `sha256:2f77b7562d970bc82095bec83aedd9dd5b39e9cfc15931f80206df0bf76de2e0`;
it differs from stale image `0532721e11eccb02ba0f9eefaff302982c7feb3afc68dc86cc1607dcdf5651f1`.
