---
description: Verify the worker image's HTB toolset as its real runtime user (uid 10001)
---

Confirm the live `artex-worker:local` image carries its HTB toolset and that files agents need
are actually usable **as the image's own user** (uid/gid 10001 `exec`, read-only rootfs). Don't
assume a uid — print it first. Inventory source of truth: `TASK/Tools-and-Agents.md`.

1. **Real user:** `docker run --rm artex-worker:local id` → expect `uid=10001(exec) gid=10001`.
2. **Tool inventory** (as that user): one command, report found/missing —
   ```
   docker run --rm -u 10001:10001 artex-worker:local bash -lc '
     for c in nmap ffuf wfuzz curl python3 sqlite3 john hashcat crack ssh mysql git git-dumper \
              jwt_tool nc chisel gpg2john zstd; do
       printf "%-12s %s\n" "$c" "$(command -v "$c" 2>/dev/null || echo MISSING)"; done'
   ```
3. **rockyou READABLE** (the acceptance that bit us before — it was 0600/uid-1000):
   `docker run --rm -u 10001:10001 artex-worker:local bash -lc 'head -c1 /opt/wordlists/rockyou.txt >/dev/null && echo READABLE || echo UNREADABLE'`
4. **gpg2john RUNS end-to-end** (not just `--help`): generate a throwaway key in `$HOME` and
   extract a real `$gpg$` hash —
   ```
   docker run --rm -u 10001:10001 artex-worker:local bash -lc '
     export GNUPGHOME=$(mktemp -d); gpg --batch --passphrase test --quick-gen-key t@t default default never 2>/dev/null;
     gpg --batch --pinentry-mode loopback --passphrase test -o $HOME/k.gpg --export-secret-keys t@t 2>/dev/null;
     gpg2john $HOME/k.gpg 2>/dev/null | grep -q "\$gpg\$" && echo "gpg2john RUNS" || echo "gpg2john FAIL"'
   ```

Acceptance: id = uid 10001, no MISSING tool vs `TASK/Tools-and-Agents.md`, rockyou READABLE,
gpg2john RUNS. Report the results; if the live stack serves an older image, note it and suggest
`/worker-tool-add` or a rebuild (don't rebuild unprompted).
