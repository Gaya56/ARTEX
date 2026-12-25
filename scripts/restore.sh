#!/usr/bin/env bash
# Restore an ARTEX environment from an encrypted backup bundle (scripts/backup-push.sh).
#
# Restores: ./data, .env, keys/ under --into; the runner data volume (artex_data);
# and the DB dump into a target postgres container. LOCAL source here: --file.
#
# Usage:
#   scripts/restore.sh --file BUNDLE --into DIR [--db-container NAME]
#       [--data-volume NAME] [--passphrase-file F]
#       [--skip-db] [--skip-data] [--skip-voldata] [--force]
#
# SAFETY: every target is checked BEFORE anything is written. Refuses to overwrite
# a non-empty --into/data, an existing --into/.env, a non-empty --into/keys, a
# non-empty data volume, or a non-empty target DB unless --force. --into is
# required (no implicit "."), so the live repo is never a silent target. The
# rehearsal points --into at a temp dir, --db-container at a disposable postgres,
# and --data-volume at a throwaway volume, so it never touches the live stack.
# Run with sudo for a real restore (files are root/uid-10001-owned).
set -euo pipefail
umask 077

ORIG_PWD="$PWD"
abspath() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$ORIG_PWD" "$1" ;; esac; }

FILE=""; INTO=""; DBC=""; DATA_VOLUME=""; PASSPHRASE_FILE=""
SKIP_DB=0; SKIP_DATA=0; SKIP_VOL=0; FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --file) FILE="$(abspath "${2:?}")"; shift 2 ;;
    --into) INTO="$(abspath "${2:?}")"; shift 2 ;;
    --db-container) DBC="${2:?}"; shift 2 ;;
    --data-volume) DATA_VOLUME="${2:?}"; shift 2 ;;
    --passphrase-file) PASSPHRASE_FILE="$(abspath "${2:?}")"; shift 2 ;;
    --skip-db) SKIP_DB=1; shift ;;
    --skip-data) SKIP_DATA=1; shift ;;
    --skip-voldata) SKIP_VOL=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,19p' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -n "$FILE" ] && [ -f "$FILE" ] || { echo "--file BUNDLE required (readable)" >&2; exit 2; }
# --into is required only when files are actually written (not with --skip-data),
# so a DB-only or volume-only restore does not need a file target.
[ "$SKIP_DATA" -eq 1 ] || [ -n "$INTO" ] || { echo "--into DIR required when restoring files (omit only with --skip-data)" >&2; exit 2; }

cd "$(dirname "$0")/.."
command -v gpg >/dev/null || { echo "gpg not found" >&2; exit 1; }
command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }

STAGE="$(mktemp -d)"; PASSTMP=""
cleanup() { rm -rf "$STAGE"; [ -n "$PASSTMP" ] && rm -f "$PASSTMP"; return 0; }
trap cleanup EXIT

if [ -n "$PASSPHRASE_FILE" ]; then
  [ -r "$PASSPHRASE_FILE" ] || { echo "passphrase file not readable" >&2; exit 2; }
  PASSFILE="$PASSPHRASE_FILE"
elif [ -n "${ARTEX_BACKUP_PASSPHRASE:-}" ]; then
  PASSTMP="$(mktemp)"; printf '%s' "$ARTEX_BACKUP_PASSPHRASE" > "$PASSTMP"; PASSFILE="$PASSTMP"
else
  echo "no passphrase: pass --passphrase-file or set ARTEX_BACKUP_PASSPHRASE" >&2; exit 2
fi
GPG_COMMON=(--batch --yes --no-symkey-cache --pinentry-mode loopback --passphrase-file "$PASSFILE")

# --- Decrypt + unpack + verify (reads only; writes to STAGE) --------------------
echo "[1/4] decrypt + verify ..." >&2
if ! gpg "${GPG_COMMON[@]}" -d "$FILE" 2>"$STAGE/.gpgerr" | tar xz -C "$STAGE"; then
  echo "decrypt/unpack failed:" >&2; tail -2 "$STAGE/.gpgerr" >&2; exit 1
fi
[ -f "$STAGE/MANIFEST.txt" ] || { echo "no MANIFEST in bundle" >&2; exit 1; }
( cd "$STAGE" && grep -E '^[0-9a-f]{64}  ' MANIFEST.txt | sha256sum -c - >/dev/null ) \
  || { echo "sha256 verify failed" >&2; exit 1; }

DB_IN="$(ls -1 "$STAGE"/artex-db-*.sql.gz 2>/dev/null | head -1 || true)"
DATA_IN="$(ls -1 "$STAGE"/artex-data-*.tar.gz 2>/dev/null | head -1 || true)"
VOL_IN="$(ls -1 "$STAGE"/artex-voldata-*.tar.gz 2>/dev/null | head -1 || true)"

# Completeness checks (a silently-incomplete restore is worse than a loud failure).
[ "$SKIP_DATA" -eq 1 ] || [ -n "$DATA_IN" ] || { echo "bundle has no ./data archive" >&2; exit 1; }
[ "$SKIP_DATA" -eq 1 ] || [ -f "$STAGE/env.backup" ] || { echo "bundle has no .env" >&2; exit 1; }
[ "$SKIP_DB" -eq 1 ] || [ -n "$DB_IN" ] || { echo "bundle has no DB dump" >&2; exit 1; }
[ -f "$STAGE/keys.tar.gz" ] || echo "note: bundle has no keys/ (sessions/sealed secrets may not restore)" >&2
[ "$SKIP_VOL" -eq 1 ] || [ -n "$VOL_IN" ] || echo "note: bundle has no runner data volume archive" >&2

# --- Guards: check ALL targets before writing anything --------------------------
echo "[2/4] safety checks ..." >&2
if [ "$SKIP_DATA" -eq 0 ]; then
  [ -d "$INTO/data" ] && [ -n "$(ls -A "$INTO/data" 2>/dev/null)" ] && [ "$FORCE" -eq 0 ] \
    && { echo "refusing: $INTO/data exists and is not empty (use --force)" >&2; exit 1; }
  [ -f "$INTO/.env" ] && [ "$FORCE" -eq 0 ] \
    && { echo "refusing: $INTO/.env exists (use --force)" >&2; exit 1; }
  [ -d "$INTO/keys" ] && [ -n "$(ls -A "$INTO/keys" 2>/dev/null)" ] && [ "$FORCE" -eq 0 ] \
    && { echo "refusing: $INTO/keys exists and is not empty (use --force)" >&2; exit 1; }
fi
if [ "$SKIP_VOL" -eq 0 ] && [ -n "$VOL_IN" ]; then
  [ -n "$DATA_VOLUME" ] || DATA_VOLUME="artex_data"
  if existing_mp="$(docker volume inspect "$DATA_VOLUME" --format '{{.Mountpoint}}' 2>/dev/null)"; then
    [ -n "$(ls -A "$existing_mp" 2>/dev/null)" ] && [ "$FORCE" -eq 0 ] \
      && { echo "refusing: data volume $DATA_VOLUME is not empty (use --force)" >&2; exit 1; }
  fi
fi
if [ "$SKIP_DB" -eq 0 ]; then
  [ -n "$DBC" ] || { echo "--db-container NAME required for DB restore (or --skip-db)" >&2; exit 2; }
  docker exec "$DBC" true 2>/dev/null || { echo "db container not running: $DBC" >&2; exit 1; }
  PGUSER="$(docker exec "$DBC" printenv POSTGRES_USER 2>/dev/null || echo artex)"
  PGDB="$(docker exec "$DBC" printenv POSTGRES_DB 2>/dev/null || echo artex)"
  cnt="$(docker exec "$DBC" psql -tAU "$PGUSER" -d "$PGDB" \
    -c "select count(*) from information_schema.tables where table_schema='public'" 2>/dev/null)" \
    || { echo "could not query target DB $PGDB (fail closed)" >&2; exit 1; }
  cnt="$(printf '%s' "$cnt" | tr -d '[:space:]')"
  case "$cnt" in (''|*[!0-9]*) echo "non-numeric table count from target DB: '$cnt' (fail closed)" >&2; exit 1 ;; esac
  [ "$cnt" != 0 ] && [ "$FORCE" -eq 0 ] \
    && { echo "refusing: target DB $PGDB already has $cnt public tables (use --force)" >&2; exit 1; }
fi

# --- Writes --------------------------------------------------------------------
if [ "$SKIP_DATA" -eq 0 ]; then
  echo "[3/4] restore data/ + .env + keys/ -> $INTO ..." >&2
  mkdir -p "$INTO"
  tar --numeric-owner -p -xzf "$DATA_IN" -C "$INTO"
  cp -p "$STAGE/env.backup" "$INTO/.env"
  [ -f "$STAGE/keys.tar.gz" ] && tar --numeric-owner -p -xzf "$STAGE/keys.tar.gz" -C "$INTO"
else
  echo "[3/4] --skip-data" >&2
fi
if [ "$SKIP_VOL" -eq 0 ] && [ -n "$VOL_IN" ]; then
  docker volume create "$DATA_VOLUME" >/dev/null
  VMP="$(docker volume inspect "$DATA_VOLUME" --format '{{.Mountpoint}}')"
  echo "  restore runner volume -> $DATA_VOLUME" >&2
  tar --numeric-owner -p -xzf "$VOL_IN" -C "$VMP"
fi
if [ "$SKIP_DB" -eq 0 ]; then
  echo "[4/4] load DB dump -> $DBC ($PGUSER/$PGDB) ..." >&2
  gunzip -c "$DB_IN" | docker exec -i "$DBC" psql --single-transaction -v ON_ERROR_STOP=1 -U "$PGUSER" -d "$PGDB" >/dev/null
else
  echo "[4/4] --skip-db" >&2
fi
echo "restore complete (into=$INTO db-container=${DBC:-<skip>} data-volume=${DATA_VOLUME:-<none>})"
