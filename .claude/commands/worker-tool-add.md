---
description: Add a tool to the worker image, rebuild, verify as uid 10001, then commit to HTB
argument-hint: "<tool or package to add, e.g. 'seclists' or 'evil-winrm'>"
---

Add `$ARGUMENTS` to the worker image so task agents don't get stuck for lack of a tool. Patterns
and lessons: `Dockerfile.worker`, `TASK/How-To/Worker-AD-tools.md`, `TASK/Tools-and-Agents.md`.
This is a **gated** change — propose the edit, then wait for a human go before rebuilding.

1. **Pick the install path**, matching what `Dockerfile.worker` already does:
   - Debian package → add to the existing `apt-get install` block.
   - Python tool → the `/opt/pentest` venv (wrapper-to-`$HOME` trick for read-only-rootfs state,
     see the `jwt_tool` precedent).
   - Pinned/from-source (like `gpg2john` via the `john-build` stage) → pin the commit/release.
   - Place new layers **after** the heavy AD section so the cache isn't busted; note that that
     section purges `git` (git-dumper needs the later reinstall block).
2. **Perms so agents can use it** (uid 10001, read-only rootfs): tool root-owned, world-readable/
   executable (`a+rX,go-w`); data files `0644`; nothing writable-by-others (fails the isolation
   self-test) and nothing under `/app/skills`.
3. **Rebuild ONLY the worker** (needs a human go): `docker build -f Dockerfile.worker -t artex-worker:local .`
4. **Verify** → run `/worker-verify`; the new tool must show up and run as uid 10001.
5. **Document:** add the tool + its self-check to `TASK/Tools-and-Agents.md` (and
   `TASK/How-To/Worker-AD-tools.md` if there's a runtime lesson).
6. **Commit to `HTB`** (no push unless asked): `feat(worker): add $ARGUMENTS`.

Scope guard: don't weaken caps / read-only rootfs / network isolation; verify inside the worker
image, never by assuming a host tool exists.
