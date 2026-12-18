# ARTEX tools, skills, MCP, and agent access

This is the live capability reference for the current Codespace. Verify after rebuilding or changing MCP/skill settings.

## Agent access summary

- **Workers:** execute shell commands inside `artex-worker:local` with `/opt/ad/bin` on `PATH`.
- **Skills:** 17 skill folders are mounted at `/app/skills` and available through the `Skill` meta-tool when assigned/visible.
- **MCP:** MCP servers are available only when enabled and visible/bound to the agent. Two registrations exist, but both are currently disabled.
- **Browser:** private headless browser support exists, but the registered `browser` MCP server is disabled.
- **Worker network:** target access remains through task-scoped egress and proxychains when used.

## Worker executables

| Category | Executables | Access / use |
|---|---|---|
| Recon | `nmap`, `ffuf`, `curl`, `nc`, `openssl`, `jq` | Worker shell; `nmap` uses the task proxy |
| SMB / LDAP / AD | `nxc`, `smbclient`, `ldapsearch` | Worker shell; use `pch nxc ...` or `pch smbclient ...` for proxy routing |
| Impacket | `addcomputer.py`, `rbcd.py`, `getST.py`, `mssqlclient.py`, `secretsdump.py`, `getTGT.py`, `GetUserSPNs.py` | Worker shell, `/opt/ad/bin`; use `pch` where proxy routing is required |
| BloodHound | `bloodhound-python` | Worker shell via `pch` |
| Kerberos | `kerbrute`, Impacket Kerberos executables | Worker shell; use `pch` where required |
| Memory analysis | `volatility3`, `vol` | Worker shell |
| Archives | `7z`, `7za`, `7zr` | Worker shell |
| Windows execution | `RunasCs.exe` | Upload and execute on the Windows target; do not run inside Linux |
| Proxy | `proxychains4`, `pch` | Worker shell; `pch` expects `ALL_PROXY` |
| Python | `python3`, `pip3` | Worker `/opt/ad/bin` environment |

Core access:

```text
RunasCs.exe  /usr/local/bin/RunasCs.exe
volatility3  /usr/local/bin/volatility3
vol          /opt/ad/bin/vol
7z           /usr/bin/7z
nxc          /opt/ad/bin/nxc
pch          /usr/local/bin/pch
```

## Skills mounted live

All 17 folders below are present at `/app/skills` in the live server:

| Skill | Purpose |
|---|---|
| `ai-app-security` | AI application security testing |
| `android-device` | Android device access and testing |
| `android-surface` | Android attack-surface assessment |
| `api-recon` | API discovery and reconnaissance |
| `api-security` | API security testing |
| `bbot-recon` | BBOT reconnaissance workflows |
| `codeaudit` | Source-code audit workflows |
| `edr-bypass-re` | EDR bypass and reverse-engineering review |
| `finding-evidence` | Finding creation and evidence quality |
| `ghidra` | Ghidra static-analysis workflows |
| `gsc-sast` | SAST and code-security workflows |
| `nuclei-scan` | Nuclei scanning workflows |
| `patch-diff` | Patch and change impact review |
| `playwright-cli` | Browser automation workflows |
| `rea` | Reverse-engineering and APK analysis |
| `scopesentry` | Scope and target-eligibility workflows |
| `third-party-code-review` | Third-party code review |

Skill directories must remain under the mounted `/app/skills` tree and must be assigned/visible to the intended agent.

## MCP registrations

| Name | Transport | Command / URL | Current state | Agent access |
|---|---|---|---|---|
| `ScopeSentry` | HTTP | URL configured in database | **Disabled** | Enable and assign/bind in System settings |
| `browser` | stdio | `playwright-mcp --headless --browser chromium --proxy-server http://127.0.0.1:8788` | **Disabled** | Enable and assign/bind to use browser MCP tools |

ARTEX also provides a separate external MCP server: `artex-mcp-server`. It exposes read-only task/finding/report tools and operator actions such as `artex_create_task` and `artex_start_finding_retest`. It is a client-facing bridge, not an MCP server currently registered in the agent database.

## Built-in agent tools

Availability depends on agent role and assignment. Core built-ins include:

- Worker shell / `Bash`
- File read/write tools
- Web fetch / HTTP tools
- Browser tools and private browser support
- Skill meta-tool
- Custom tools
- Finding and task workflow tools
- MCP tools expanded as `mcp__<server>__<tool>`
- Shell/PTY tools when interactive shell is enabled
- Ghidra tools when the optional sidecar is configured

Built-in tools stay at the code layer and are not removed by MCP/skill visibility filtering.

## Optional configuration

No live MCP runtime profile is configured for task-local stdio containers. To add one:

1. Create an administrator profile file outside task workspaces.
2. Set `ARTEX_MCP_PROFILES_FILE` on `artex-runner`.
3. Recreate the runner.
4. Register the MCP server in ARTEX.
5. Enable and bind it to the intended agents.

Do not register secrets in MCP environment values. Task MCP containers inherit scoped egress and cannot directly access the task panel or Docker socket.

## Rebuild and verification

After worker changes:

```bash
cd /workspaces/ARTEX
docker compose --profile build-only build artex-worker

docker run --rm artex-worker:local sh -c '
for c in nxc addcomputer.py rbcd.py getST.py mssqlclient.py smbclient ldapsearch bloodhound-python secretsdump.py kerbrute pch volatility3 vol 7z 7za 7zr RunasCs.exe; do
  command -v "$c" >/dev/null 2>&1 && echo "OK $c" || echo "MISSING $c"
done
'
```

The runner uses `artex-worker:local` for newly spawned tasks. Existing tasks should be recreated when the tool surface changes.