#!/usr/bin/env bash
# Build an encrypted, portable backup bundle of the ARTEX environment.
#
# Bundle members:
#   - DB dump (pg_dump, via scripts/backup.sh)
#   - ./data archive (the panel's data bind, via scripts/backup.sh --with-data)
#   - the runner's data volume (artex_data), if the live runner uses one
#   - .env  and  keys/
#   - MANIFEST (sha256 of every member + provenance)
# The whole thing is tar+gpg-encrypted (AES-256 symmetric) to one file in backups/.
#
# LOCAL half (Approach C): writes only to backups/. Uploading to the private
# backup repo (Approach A) is a separate, later step.
#
# Usage:
#   scripts/backup-push.sh --passphrase-file FILE [--keep N] [--output-dir DIR] [--data-volume NAME]
#   (ARTEX_BACKUP_PASSPHRASE is also accepted; --passphrase-file is preferred —
#    passing the passphrase through `sudo VAR=...` leaks it to the process list.)
#
# Reads are read-only against the running stack; nothing is restarted or rebuilt.
# Run with sudo (or as root): ./data and keys/ and the volume mountpoint are
# root/uid-10001-owned. Fails closed: a partial bundle is never left under the
# final name.
set -euo pipefail
umask 077

ORIG_PWD="$PWD"
abspath() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$ORIG_PWD" "$1" ;; esac; }

KEEP=14
OUTPUT_DIR=""
PASSPHRASE_FILE=""
DATA_VOLUME=""   # empty => auto-detect from the running runner
while [ $# -gt 0 ]; do
  case "$1" in
    --keep) KEEP="${2:?}"; shift 2 ;;
    --output-dir) OUTPUT_DIR="$(abspath "${2:?}")"; shift 2 ;;
    --passphrase-file) PASSPHRASE_FILE="$(abspath "${2:?}")"; shift 2 ;;
    --data-volume) DATA_VOLUME="${2:?}"; shift 2 ;;
    -h|--help) sed -n '2,24p' "$0" | sed -E 's/^# ?//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
case "$KEEP" in (*[!0-9]*|''|0*) echo "--keep must be a positive integer" >&2; exit 2 ;; esac

cd "$(dirname "$0")/.."
[ -n "$OUTPUT_DIR" ] || OUTPUT_DIR="$PWD/backups"
command -v gpg >/dev/null || { echo "gpg not found" >&2; exit 1; }
command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }

STAGE="$(mktemp -d)"
PASSTMP=""
cleanup() { rm -rf "$STAGE"; [ -n "$PASSTMP" ] && rm -f "$PASSTMP"; return 0; }
trap cleanup EXIT

# Passphrase into a 0600 file; used for encrypt + verify so it never hits the
# process list. Loopback + no cache so verify truly re-checks the passphrase.
if [ -n "$PASSPHRASE_FILE" ]; then
  [ -r "$PASSPHRASE_FILE" ] || { echo "passphrase file not readable: $PASSPHRASE_FILE" >&2; exit 2; }
  PASSFILE="$PASSPHRASE_FILE"
elif [ -n "${ARTEX_BACKUP_PASSPHRASE:-}" ]; then
  PASSTMP="$(mktemp)"; printf '%s' "$ARTEX_BACKUP_PASSPHRASE" > "$PASSTMP"
  PASSFILE="$PASSTMP"
else
  echo "no passphrase: pass --passphrase-file (preferred) or set ARTEX_BACKUP_PASSPHRASE" >&2
  exit 2
fi
GPG_COMMON=(--batch --yes --no-symkey-cache --pinentry-mode loopback --passphrase-file "$PASSFILE")

mkdir -p "$OUTPUT_DIR"
TS=$(date -u +%Y%m%dT%H%M%SZ)

# 1. DB dump + ./data archive via the existing, battle-tested backup script.
echo "[1/5] scripts/backup.sh --with-data ..." >&2
scripts/backup.sh --with-data --keep "$KEEP" --output-dir "$OUTPUT_DIR" >&2
DB_SRC="$(ls -1t "$OUTPUT_DIR"/artex-db-*.sql.gz 2>/dev/null | head -1 || true)"
DATA_SRC="$(ls -1t "$OUTPUT_DIR"/artex-data-*.tar.gz 2>/dev/null | head -1 || true)"
[ -n "$DB_SRC" ] && [ -f "$DB_SRC" ] || { echo "no db dump produced" >&2; exit 1; }
[ -n "$DATA_SRC" ] && [ -f "$DATA_SRC" ] || { echo "no data archive produced" >&2; exit 1; }

# 2. The runner's data volume. Auto-detect the named volume the live runner mounts
# at /app/data/tasks; archive it from its mountpoint. If the runner uses a bind
# instead, there is no volume to capture (./data already covers it).
echo "[2/5] runner data volume ..." >&2
if [ -z "$DATA_VOLUME" ]; then
  RUNNER="$(docker ps --filter 'name=artex-artex-runner' --format '{{.Names}}' | head -1 || true)"
  if [ -n "$RUNNER" ]; then
    DATA_VOLUME="$(docker inspect "$RUNNER" --format \
      '{{range .Mounts}}{{if and (eq .Type "volume") (eq .Destination "/app/data/tasks")}}{{.Name}}{{end}}{{end}}' 2>/dev/null || true)"
  fi
fi
VOL_SRC=""
if [ -n "$DATA_VOLUME" ]; then
  VOL_MP="$(docker volume inspect "$DATA_VOLUME" --format '{{.Mountpoint}}' 2>/dev/null || true)"
  [ -n "$VOL_MP" ] && [ -d "$VOL_MP" ] || { echo "data volume $DATA_VOLUME has no readable mountpoint" >&2; exit 1; }
  VOL_SRC="$OUTPUT_DIR/artex-voldata-$TS.tar.gz"
  # --warning=no-file-changed: the runner may write during the read; tolerate
  # tar's exit-1 "file changed" but fail on any real error (exit >=2).
  set +e
  tar --numeric-owner --warning=no-file-changed -czf "$VOL_SRC" -C "$VOL_MP" . 2>"$OUTPUT_DIR/.vtar.err"
  rc=$?
  set -e
  if [ "$rc" -ge 2 ]; then
    rm -f "$VOL_SRC"; echo "volume archive failed:" >&2; head -5 "$OUTPUT_DIR/.vtar.err" >&2
    rm -f "$OUTPUT_DIR/.vtar.err"; exit 1
  fi
  rm -f "$OUTPUT_DIR/.vtar.err"
  echo "  archived volume $DATA_VOLUME ($(du -h "$VOL_SRC" | cut -f1))" >&2
else
  echo "  no runner data volume (runner uses a bind; ./data covers it)" >&2
fi

# 3. Small members: .env + keys/ into STAGE.
echo "[3/5] staging .env + keys/ ..." >&2
[ -f .env ] || { echo ".env missing" >&2; exit 1; }
cp -p .env "$STAGE/env.backup"
[ -d keys ] && tar --numeric-owner -czf "$STAGE/keys.tar.gz" keys || echo "  (no keys/ dir)" >&2

# 4. MANIFEST (sha256 of every member, by basename). Built outside the tar inputs.
echo "[4/5] manifest ..." >&2
BIG_MEMBERS=("$(basename "$DB_SRC")" "$(basename "$DATA_SRC")")
[ -n "$VOL_SRC" ] && BIG_MEMBERS+=("$(basename "$VOL_SRC")")
SMALL_MEMBERS=(env.backup)
[ -f "$STAGE/keys.tar.gz" ] && SMALL_MEMBERS+=(keys.tar.gz)
{
  echo "artex-backup $TS"
  echo "git-commit $(git -C "$PWD" rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "host $(hostname)"
  echo "data-volume ${DATA_VOLUME:-none}"
  echo "members:"
  ( cd "$OUTPUT_DIR" && sha256sum "${BIG_MEMBERS[@]}" )
  ( cd "$STAGE" && sha256sum "${SMALL_MEMBERS[@]}" )
} > "$STAGE/MANIFEST.txt"

# 5. tar members (no large copies: read big ones in place) and encrypt.
echo "[5/5] encrypt ..." >&2
BUNDLE="$OUTPUT_DIR/artex-backup-$TS.tgz.gpg"
[ -e "$BUNDLE" ] && { echo "refusing to overwrite $BUNDLE" >&2; exit 1; }
if ! tar -czf - -C "$OUTPUT_DIR" "${BIG_MEMBERS[@]}" -C "$STAGE" "${SMALL_MEMBERS[@]}" MANIFEST.txt \
     | gpg "${GPG_COMMON[@]}" --cipher-algo AES256 -c -o "$BUNDLE.partial"; then
  rm -f "$BUNDLE.partial"; echo "encryption failed" >&2; exit 1
fi
# Verify it decrypts to a valid tar before promoting it to the final name.
if ! gpg "${GPG_COMMON[@]}" -d "$BUNDLE.partial" 2>/dev/null | tar tz >/dev/null; then
  rm -f "$BUNDLE.partial"; echo "verify failed: bundle does not decrypt to a valid tar" >&2; exit 1
fi
mv "$BUNDLE.partial" "$BUNDLE"
echo "wrote $BUNDLE ($(du -h "$BUNDLE" | cut -f1))"

# Rotate old encrypted bundles (never counts a .partial).
ls -1t "$OUTPUT_DIR"/artex-backup-*.tgz.gpg 2>/dev/null | tail -n +$((KEEP + 1)) | while IFS= read -r old; do
  echo "pruning $old"; rm -f "$old"
done
echo "local backup bundle complete ($KEEP newest kept)"
