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
|---|---|---|
| netexec (`nxc`) | SMB/LDAP/WinRM enum + exec | git tag v1.4.0, into venv `/opt/ad` |
| impacket (`secretsdump.py`, `addcomputer.py`, `rbcd.py`, `getST.py`, `mssqlclient.py`, `getTGT.py`, `GetUserSPNs.py`, ...) | DCSync, RBCD, Kerberos, MSSQL | comes with netexec's locked deps |
| bloodhound-python | BloodHound AD graph collection | pip `bloodhound==1.9.0` |
| smbclient, ldapsearch | SMB shares, LDAP queries | apt `smbclient`, `ldap-utils` |
| kerbrute | Kerberos user/pass spray | GitHub binary v1.0.3, checksum-pinned |
| volatility3 / `vol` | memory and dump analysis | PyPI `volatility3==2.28.2` in `/opt/ad` |
| `7z`, `7za`, `7zr` | archive extraction | apt `p7zip-full` |
| `RunasCs.exe` | Windows remote process execution | RunasCs v1.5 ZIP, SHA256-pinned |
| proxychains4 + `pch` wrapper | force every tool through the proxy | apt `proxychains4` + `scripts/pch` |

We **skipped** evil-winrm (nxc covers WinRM exec) and msfvenom (its reverse
payloads can't route here anyway). RunasCs is stored for SMB upload; it is not
run directly inside Linux. Use `7z` for dump/archive extraction and `volatility3`
or `vol` for memory analysis.

## How the proxy routing works (`pch`)

Only the custom nmap natively knew about the proxy. nxc/impacket/ldapsearch/
bloodhound don't speak SOCKS on their own, so we added `proxychains4` and a small
wrapper **`pch`**: it reads `$ALL_PROXY` (set per task), writes a proxychains
config into `/tmp` (the one writable spot on the read-only worker), and runs the
tool through it. Scope and the never-list still gate every connection, because it
still goes out via the same SOCKS proxy. Usage: `pch nxc smb <ip>`,
`pch bloodhound-python ...`, `pch secretsdump.py ...`.

## Result (smoke test, through the real proxy)

```
[proxychains] Strict chain ... 1080 ... 10.129.96.228:445 ... OK
SMB  10.129.96.228  445  DC-ANALYSIS  [*] Windows 10 / Server 2019 Build 17763 x64
     (name:DC-ANALYSIS) (domain:analysis.htb) (signing:True) (SMBv1:False)
```

The box is the domain controller `DC-ANALYSIS` for `analysis.htb`. End-to-end path
works: worker -> proxychains -> egress proxy -> box.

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
- **`/tmp` and `/home/exec` are the only writable paths** in a running worker
  (tmpfs); anything a tool writes at runtime must go there.
