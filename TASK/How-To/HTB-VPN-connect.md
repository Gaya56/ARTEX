# HTB: connect the Codespace to the lab VPN

How the Codespace joins the HTB lab network so ARTEX can reach the box.
Updated Dec 19, 2026 for US Machines VIP+ 4.

## Why

- **OpenVPN, not Pwnbox.** Pwnbox is a separate browser machine that the Codespace can't reach. OpenVPN puts the Codespace itself on the lab network.
- **It works in a Codespace.** `/dev/net/tun` exists and `sudo` works, so OpenVPN can create the tunnel.
- **The `.ovpn` holds your private key.** Keep it in `~/htb/` (outside the repo), readable only by you, and never commit it.

## What to download (HTB site)

Click **Connect to Machines > OpenVPN**, choose server **US Machines VIP+ 4** and protocol **UDP**, then **Download VPN**. Drag the file into the Codespace.

## How (Codespace terminal)

| Step | What | Command |
|---|---|---|
| 1 | Install OpenVPN (once per Codespace) | `sudo apt-get install -y openvpn` |
| 2 | Move the file out of the repo and lock it | `mkdir -p ~/htb && mv "/workspaces/ARTEX/TASK/VPN/machines_us-dedivip-4 (6).ovpn" ~/htb/htb.ovpn && chmod 700 ~/htb && chmod 600 ~/htb/htb.ovpn` |
| 3 | Check it runs no scripts | `grep -E '^(remote\|proto\|up\|down\|script-security)' ~/htb/htb.ovpn` (only `remote` and `proto` lines) |
| 4 | Make git ignore it | `echo '*.ovpn' >> /workspaces/ARTEX/.git/info/exclude` |
| 5 | Connect in the background | `sudo openvpn --config ~/htb/htb.ovpn --daemon htbvpn --log ~/htb/openvpn.log --writepid ~/htb/openvpn.pid` |
| 6 | Check it's up | `sudo tail ~/htb/openvpn.log` shows **Initialization Sequence Completed**, and `ip -4 addr show tun0` shows a 10.10.x.x address. Verified: `10.10.14.104` |
| 7 | Disconnect when done | `sudo kill $(cat ~/htb/openvpn.pid)` |

## Lessons

- **Only lab traffic uses the VPN.** Routes go to `10.10.x`, `10.13.x` and `10.129.x`. Everything else in the Codespace uses its normal internet connection.
- **Codespace crashed or restarted?** OpenVPN stays installed, so just redo step 5. If HTB gave you a new `.ovpn`, redo steps 2 and 5.
- **Codespace rebuilt?** `~/htb` is wiped. Download the `.ovpn` again and start from step 1.
- **"Compression ... WARNING" in the log is harmless.** OpenVPN only decompresses what it receives, and never compresses what you send.
- **Other players share the VPN.** Don't leave services listening on `0.0.0.0` in the Codespace unless you mean to.
