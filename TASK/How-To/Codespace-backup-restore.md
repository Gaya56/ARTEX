# How-To: Back Up & Restore the ARTEX Environment

Protects against losing the Codespace (delete, or the 30-day auto-delete, or a
container rebuild that wipes the DB volume). Carries `data/`, `.env`, `keys/`, and
the PostgreSQL database to a fresh Codespace **or** a local machine.

Design & rationale: [docs/superpowers/specs/2026-12-25-codespace-backup-dr-design.md](../../docs/superpowers/specs/2026-12-25-codespace-backup-dr-design.md).

## Two safety layers

| Layer | What | When |
|---|---|---|
| **1. Keep codespace** | github.com/codespaces → ⋯ → *Keep codespace*. Stops the 30-day auto-delete. **Not a backup.** | Turn on now; free, instant, no rebuild |
| **2. Encrypted off-box backup** | `backup-push.sh` → one encrypted bundle, kept locally and (later) pushed to a private repo | Before risky work; periodically |

## Make a backup (local half — Approach C)

Produces `backups/artex-backup-<ts>.tgz.gpg` = encrypted {DB dump, `data/`, `.env`,
`keys/`, MANIFEST}. Reads are **read-only** against the running stack — nothing is
restarted or rebuilt. Needs `sudo` so root-owned `data/` and `keys/` are readable
(same as `backup.sh --with-data`).

```bash
# passphrase in a 0600 file you keep in a password manager (NOT in the repo)
sudo scripts/backup-push.sh --passphrase-file ~/.artex-backup-pass --keep 14
# or:  ARTEX_BACKUP_PASSPHRASE='…' sudo -E scripts/backup-push.sh
```

The bundle captures **both** data stores this stack uses: the panel's `./data` bind
**and** the runner's `artex_data` named volume (auto-detected from the live runner;
the orbstack override routes the runner's `tasks/`+`egress-audit/` there). If the
runner used a bind instead, `./data` would cover it and the volume step is skipped.

**Get it off the box (so it survives deletion):**
- *Approach C (now):* download `backups/artex-backup-<ts>.tgz.gpg` to your machine
  (VS Code Explorer → right-click → Download), or keep a copy anywhere off the Codespace.
- *Approach A (later):* `backup-push.sh` will also upload it as a Release asset on the
  private `Gaya56/artex-backups` repo — pending the PAT + repo setup.

> ⚠️ The bundle is only as safe as its passphrase. Lose the passphrase → the backup is
> unrecoverable. Keep it in a password manager, off the Codespace and out of the repo.

## Restore onto a fresh machine (Codespace or local)

The DB dump must load into an **empty** database, so bring up postgres *before* the
server (the server would run migrations and populate the schema). Order matters:

```bash
# 1. clone + build
git clone https://github.com/Gaya56/ARTEX && cd ARTEX
docker compose build artex artex-runner
docker compose --profile build-only build artex-worker artex-egress-proxy

# 2. restore FILES + the runner volume (lays down real .env, keys/, data/, and the
#    artex_data volume). Fresh clone has no data/ and no volume, so the guards pass.
sudo scripts/restore.sh --file /path/to/artex-backup-<ts>.tgz.gpg --into . --skip-db \
  --data-volume artex_data --passphrase-file ~/.artex-backup-pass

# 3. start ONLY postgres (uses the restored .env; fresh = empty DB)
docker compose up -d postgres
#    wait until ready:
until docker exec "$(docker compose ps -q postgres)" pg_isready -U artex >/dev/null 2>&1; do sleep 1; done

# 4. load the DB dump into the now-empty database (files + volume already done)
sudo scripts/restore.sh --file /path/to/artex-backup-<ts>.tgz.gpg --skip-data --skip-voldata \
  --db-container "$(docker compose ps -q postgres)" --passphrase-file ~/.artex-backup-pass

# 4b. harden skills/ + keys/ perms BEFORE the panel boots. A fresh clone inherits
#     umask 0002 → group-writable skills/, which the panel's fail-closed isolation
#     self-test rejects (it crash-loops at health 000, "enforce isolation failed …
#     writable by others"). Same guard the live upstream-merge redeploy uses.
chmod -R go-w skills keys

# 5. bring up the full stack THE SAME WAY it runs here — with the orbstack override,
#    so the runner reads the restored artex_data volume (else it uses ./data):
docker compose -f docker-compose.yml -f docker-compose.orbstack.yml up -d
curl -s -o /dev/null -w 'ARTEX HTTP: %{http_code}\n' http://127.0.0.1:8787/
```

> ⚠️ Skip step 4b and the panel will **not** come up — the restore itself is still
> correct (DB, files, volume all load), but the server fail-closes on the isolation
> self-test until `skills/` and `keys/` are no longer group/other-writable.

Restoring **from a local file** uses `--file`; restoring **from the private repo**
(once the upload leg exists) will use `--tag latest`. If you start the stack *without*
the orbstack override (runner uses `./data`), add `--skip-voldata` in step 2.

## Safety guarantees

- `restore.sh` runs **all checks before any write** and **refuses** to overwrite a
  non-empty `--into/data`, an existing `--into/.env`, a non-empty `--into/keys`, a
  non-empty data volume, or a non-empty target DB unless `--force`. `--into` is
  required whenever files are written (omit it only with `--skip-data`), so the live
  repo is never a stray target. Verified: populated data dir,
  an existing `.env`, and a non-empty DB each refused (exit 1).
- The restore **rehearsal** uses a disposable postgres (`--db-container`), a throwaway
  volume (`--data-volume`), and a temp dir (`--into`), so it never touches the live
  stack. Verified: live stayed HTTP 200 and its volume file count was unchanged.

## Verify a backup without a full restore (rehearsal)

```bash
# throwaway postgres + throwaway volume + temp dir; check counts; tear down
PG=artex-restoretest-pg; VOLT=artex-voltest; T=$(mktemp -d)
docker run -d --name $PG -e POSTGRES_USER=artex -e POSTGRES_PASSWORD=t -e POSTGRES_DB=artex postgres:16-alpine
until docker exec $PG pg_isready -U artex >/dev/null 2>&1; do sleep 1; done
sudo scripts/restore.sh --file backups/artex-backup-<ts>.tgz.gpg --into "$T" \
  --db-container $PG --data-volume $VOLT --passphrase-file ~/.artex-backup-pass
docker exec $PG psql -tAU artex -d artex -c "select count(*) from information_schema.tables where table_schema='public'"
sudo find "$(docker volume inspect $VOLT --format '{{.Mountpoint}}')/tasks" -type f | wc -l   # runner task files
docker rm -f $PG; docker volume rm -f $VOLT; sudo rm -rf "$T"
```

## Status / tested vs assembled

- **Tested live (2026-12-25):** `backup-push.sh` → encrypted bundle (incl. the runner
  `artex_data` volume); `restore.sh` into a disposable postgres + throwaway volume
  reproduced **81/81** DB tables and **3922/3922** runner task files; `data/`+`.env`+
  `keys/` restored; all three guards (populated data, existing `.env`, non-empty DB)
  refused; live stack unaffected (HTTP 200, volume file count unchanged).
- **Dry-run end-to-end (2026-12-25):** the full fresh-machine sequence (steps 1–5) was
  rehearsed in an isolated project (`COMPOSE_PROJECT_NAME=artexdr`, own volumes, panel
  remapped to `127.0.0.1:18787`, reused images). Fresh clone → restore files + runner
  volume → isolated postgres → DB load → **`chmod -R go-w skills keys`** → full stack
  booted **all-healthy** → restored panel served **HTTP 200**; teardown clean; live stack
  stayed HTTP 200 throughout. The `chmod` step (4b) was the one addition the fresh path
  needed beyond the rehearsal pieces.
- **Not built yet:** the upload leg (Approach A) — needs the private repo + a fine-grained
  PAT (Codespaces secret `ARTEX_BACKUP_TOKEN`).
