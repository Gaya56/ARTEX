# Codespace Backup & Disaster Recovery — Design

Date: 2026-12-25 · Status: **awaiting approval** · Owner: Gaya

## Intent & why

If this Codespace is **deleted** (manually, or by the 30-day auto-delete timer) or
**rebuilt**, every piece of state that is not in git is lost: the PostgreSQL database,
`data/` (~2.5 GB of task files/evidence), `.env` secrets, and `keys/`. Today the only
copies of that state — including the `backups/` bundles themselves — live *inside the
Codespace that would be destroyed*. We want a safe, reusable, **off-box** copy and a
clean way to bring everything back on a fresh Codespace or a local machine, **without
touching `devcontainer.json`** (which has repeatedly broken the stack — see Risk model).

## Risk model (official-docs grounded)

| Event | What happens to our state | Source |
|---|---|---|
| **Stop / close** | Safe. `/workspaces`, home dir, Docker volumes all persist. Only `/tmp` clears. | [lifecycle](https://docs.github.com/en/codespaces/about-codespaces/understanding-the-codespace-lifecycle), [deep-dive](https://docs.github.com/en/codespaces/about-codespaces/deep-dive) |
| **Auto-delete** | After **30 days** stopped & inactive (range 0–30, fixed at creation), the codespace and all unpushed work are deleted. Email 1 day prior. | [auto-deletion](https://docs.github.com/en/codespaces/setting-your-user-preferences/configuring-automatic-deletion-of-your-codespaces) |
| **Container rebuild** | "Cleans all Docker containers, images, and **volumes** from the cache" → **wipes `artex_pgdata` (the DB)**. This is why editing `devcontainer.json` broke the stack. | [rebuilding](https://docs.github.com/en/codespaces/developing-in-a-codespace/rebuilding-the-container-in-a-codespace) |
| **Delete** | "Your work will be deleted too… commit and push." Nothing non-git survives. No undelete. | [lifecycle](https://docs.github.com/en/codespaces/about-codespaces/understanding-the-codespace-lifecycle) |

**Implication:** two separate safeguards are needed — one to stop the clock, one to
survive deletion/rebuild.

## Goals

- One command produces an **encrypted** bundle of {DB dump, `data/`, `.env`, `keys/`} and
  pushes it to **private** off-box storage.
- A documented **restore runbook** rebuilds a clean working ARTEX on a new Codespace or
  locally from that bundle.
- **Reuse** the existing [`scripts/backup.sh`](../../../scripts/backup.sh); add a thin
  wrapper, do not rewrite it.
- Nothing touches `devcontainer.json` or forces a rebuild.

## Non-goals

- Scheduled/automatic backups (can add a cron wrapper later; out of scope now).
- Carrying installed VS Code extensions or the browser-MCP server file (those reinstall;
  a future, separate devcontainer task).
- A read-only "live mirror" of the running stack.

## Anti-goals (failure even if it technically works)

- Secrets (`.env`, `keys/`, DB) landing **unencrypted** in any repo, or in a **public** one.
- A backup that cannot actually be restored → a **restore rehearsal is mandatory** before
  we trust it.
- Losing the encryption passphrase → the backup is permanently unrecoverable.
- Any step that triggers a container rebuild and wipes the live DB volume.

## Constraints

- Both GitHub repos (`Gaya56/ARTEX`, `BaaRai/ARTEX`) are **PUBLIC** → bundle cannot go in
  their Releases.
- The Codespace's default `GITHUB_TOKEN` only reaches the source repo → cannot push to a
  backup repo. ([auth](https://docs.github.com/en/codespaces/troubleshooting/troubleshooting-authentication-to-a-repository))
- Free git-LFS quota is 10 GiB storage + 10 GiB/mo bandwidth → ~11 bundles before it fills.
  ([LFS quota](https://docs.github.com/en/billing/concepts/product-billing/git-lfs))

## Approaches considered

| | Approach | Verdict |
|---|---|---|
| **A** ✅ chosen | **New private repo + Release assets** (`gh release`). 850 MB ≪ 2 GiB/asset limit; **no** total-size/bandwidth cap on releases. Scriptable, free, in-account. | **Picked** — most reusable & flexible |
| B | Private repo + git-LFS | Works but free quota fills after ~11 bundles; worse for large binaries per GitHub's own guidance |
| C ✅ kept | **Download to local machine** | **Secondary/fallback.** Near-free: the encrypted bundle is built locally before upload, so it already exists on disk to grab. Manual, but a genuine off-GitHub copy |
| D | Google Drive via `rclone` | Dropped for now — headless OAuth friction; the shared rclone client retires in 2026 (needs own OAuth app). Revisit if a 3rd copy is wanted |

Chosen (user decision, 2026-12-25): **A**. Release-asset limits:
[about-releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases),
[gh release upload](https://cli.github.com/manual/gh_release_upload).
Note: GitHub states "Git is not designed to serve as a backup tool" — Releases is a
*pragmatic* private store, not an official backup feature. We mitigate with encryption +
restore rehearsal.

## The design

### Layer 1 — stop the clock (free, instant, no rebuild)
Turn on **"Keep codespace"** (github.com/codespaces → ⋯ → Keep codespace) so this
Codespace is never auto-deleted at 30 days. Removes the most likely loss trigger
immediately. *Not a backup* — storage charges continue; deletion/rebuild still lose data.

### Layer 2 — the off-box encrypted backup

**Two data stores (discovered during implementation).** The live stack runs
`docker-compose.yml` + `docker-compose.orbstack.yml`; the orbstack override routes the
**runner's** `/app/data/tasks` + `/app/data/egress-audit` to the named volume
`artex_data` (~3900 task files), while the **panel** uses the `./data` bind. A complete
backup must capture **both**; `backup-push.sh` auto-detects the runner's volume and
includes it. (`artex_keys`/`artex_skills` volumes are unused; keys/skills are binds + git.)

**Bundle contents** (one outer tar):
```
artex-db-<ts>.sql.gz      # pg_dump, from backup.sh (logical dump → restores into empty DB)
artex-data-<ts>.tar.gz    # ./data bind archive, from backup.sh --with-data (panel store)
artex-voldata-<ts>.tar.gz # the runner's artex_data volume (if present)
env.backup                # .env: POSTGRES_PASSWORD, ARTEX_RUNNER_TOKEN, COMPOSE_PROJECT_NAME
keys.tar.gz               # jwt.key, secret.key (secrets-at-rest + session continuity)
MANIFEST.txt              # timestamp, git commit, data-volume name, sha256 of each member
```
→ `tar cz …` → **`gpg -c` (AES-256 symmetric)** → single `artex-backup-<ts>.tgz.gpg`.

**Destination:** new **private** repo `Gaya56/artex-backups` (seeded with a README so a
tag can exist). One **dated Release per backup**: tag `bk-<ts>`, the `.gpg` as its asset.
**No `--clobber`** (a failed re-upload would destroy the prior asset); prune to keep N
newest releases (default 14, matching `backup.sh`).

**Auth:** a **fine-grained PAT**, *Contents: Read and write*, scoped to `artex-backups`
**only**, stored as the **Codespaces secret** `ARTEX_BACKUP_TOKEN`. Codespaces secrets
live in GitHub, are injected as env vars, and **re-appear automatically in a new
Codespace** — so recovery needs no manual token copy.
([account secrets](https://docs.github.com/en/codespaces/managing-your-codespaces/managing-your-account-specific-secrets-for-github-codespaces))

**Passphrase:** source of truth in a **password manager** (outside the Codespace and
outside the backup repo). Optionally also mirrored as Codespaces secret
`ARTEX_BACKUP_PASSPHRASE` so backups run non-interactively and the key rides along to a
new Codespace. Trade-off, stated plainly: mirroring means GitHub holds both ciphertext
(repo) and key (secret); a full account compromise defeats encryption. The password-manager
copy is the authoritative one either way. User may decline the mirror and run interactively.

**Verify:** after upload, re-download the asset and compare `sha256` against the MANIFEST.

### New scripts (built only after approval)
- `scripts/backup-push.sh` — wrapper: runs `backup.sh --with-data`, assembles + encrypts
  the bundle from the newest artifacts + `.env` + `keys/`, **keeps the encrypted
  `artex-backup-<ts>.tgz.gpg` in `backups/`** (that is the local/Approach-C copy), then
  creates the dated Release via `GH_TOKEN="$ARTEX_BACKUP_TOKEN" gh release create …`,
  verifies sha256, prunes old releases. A `--no-push` flag stops after the local bundle,
  for a disk-only backup.
- `scripts/restore.sh` — on a fresh machine, from **either** source: `--tag latest|<tag>`
  (`gh release download` from `artex-backups`) **or `--file <path>`** (a bundle you
  downloaded to disk). Then `gpg -d`, lay down `.env`, `keys/`, unpack `data/`, and pipe
  the DB dump into an **empty** postgres (reusing the OPS.md restore line).
- Runbook `TASK/How-To/Codespace-backup-restore.md`; pointer added to `docs/OPS.md §3`.

### Fresh-machine restore flow (the end goal)
```bash
git clone https://github.com/Gaya56/ARTEX && cd ARTEX
bash .devcontainer/post-start.sh        # or /stack-up: builds images, throwaway .env, starts stack
export GH_TOKEN=<pat>                    # or the ARTEX_BACKUP_TOKEN Codespaces secret
scripts/restore.sh --tag latest         # pulls+decrypts bundle; restores .env, keys/, data/, DB
docker compose up -d                     # restart so restored .env/keys take effect
```
Works identically in a new Codespace and on any Docker host (local included).

## What's left to the builder (my calls, settle during implementation)
- Exact flag parsing & prune logic in the two scripts (mirror `backup.sh` conventions).
- `gpg -c` cipher/options; non-interactive passphrase via `--batch --passphrase-fd`.
- MANIFEST format and the sha256 roundtrip check.
- Keeping the stack **stopped** during a DB restore rehearsal (OPS.md §3 note: no read-only
  console mode in v0.7.0).

## Decisions that are yours (needed before/at implementation)
1. **Create the PAT** — I cannot create PATs. Fine-grained, Contents RW, `artex-backups` only.
2. **Passphrase** — pick one, store in your password manager. Mirror as a Codespaces secret too? (convenience vs. the trade-off above)
3. **Create the private repo** `Gaya56/artex-backups` — I can do this with `gh` on your go.
4. **Turn on "Keep codespace" now?** — free, instant Layer-1 safety.
5. **Retention** — how many dated releases to keep (default 14).
6. **Seed history?** — also push the existing `backups/` bundles (1.6 GB) as the first releases, or start fresh?

## References
- Codespaces: lifecycle, deep-dive, [auto-deletion](https://docs.github.com/en/codespaces/setting-your-user-preferences/configuring-automatic-deletion-of-your-codespaces), [rebuild](https://docs.github.com/en/codespaces/developing-in-a-codespace/rebuilding-the-container-in-a-codespace), [DR](https://docs.github.com/en/codespaces/reference/disaster-recovery-for-github-codespaces), [secrets](https://docs.github.com/en/codespaces/managing-your-codespaces/managing-your-account-specific-secrets-for-github-codespaces)
- GitHub storage: [releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases), [gh release upload](https://cli.github.com/manual/gh_release_upload), [large files](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github), [LFS quota](https://docs.github.com/en/billing/concepts/product-billing/git-lfs)
- Encryption at rest for Drive alternative: [rclone crypt](https://rclone.org/crypt/)
- Existing tooling: [`scripts/backup.sh`](../../../scripts/backup.sh), [`docs/OPS.md` §3](../../OPS.md)
