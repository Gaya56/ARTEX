---
description: Swap the HTB VPN to a new profile and verify the tunnel
argument-hint: "[path to new .ovpn, default: newest in TASK/VPN/]"
---

Swap the HTB OpenVPN profile. Runbook: `TASK/How-To/HTB-VPN-connect.md`. Never commit `.ovpn` or key material.

New profile: `$ARGUMENTS` if given, else the newest `TASK/VPN/*.ovpn`.

Do, in order, and stop/report on any failure:

1. **Look first:** `ip -4 addr show tun0` and `pgrep -a openvpn`. If a tunnel is up, note it; a restarted Codespace usually has none.
2. **Safety-grep the new file** — it must contain only `proto`/`remote`/`remote-cert-tls`, no `up`/`down`/`script-security`:
   `grep -nE '^(remote|proto|up|down|script-security|route-up|tls-verify)' "<newfile>"`
   If any script directive appears, STOP and report — do not connect.
3. **Install** (overwrites old, locks perms, clears stale pid; moves it OUT of the repo):
   `mv "<newfile>" ~/htb/htb.ovpn && chmod 600 ~/htb/htb.ovpn && sudo rm -f ~/htb/openvpn.pid`
4. **Kill any running tunnel** only if one was up: `sudo kill $(cat ~/htb/openvpn.pid)` (skip if none).
5. **Connect:** `sudo openvpn --config ~/htb/htb.ovpn --daemon htbvpn --log ~/htb/openvpn.log --writepid ~/htb/openvpn.pid`
6. **Verify:** `sudo grep -c "Initialization Sequence Completed" ~/htb/openvpn.log` ≥1 AND `ip -4 addr show tun0 | grep 'inet 10\.'` shows a 10.10.x.x address.
7. Confirm no `.ovpn` is left in `TASK/VPN/`.

Report: tun0 IP + that the old profile was removed. Only lab traffic (10.x) uses the tunnel.
