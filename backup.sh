#!/usr/bin/env bash
# Backup of the ILFMS database on the server. Lives in the install folder, next to docker-compose.yml.
#
# Writes backups/<database>_<yyyy-mm-dd>.dump (pg_dump custom format), checks that the dump can be
# read back, keeps the newest $KEEP and adds a line to backups/backup.log. A second run on the same
# day replaces that day's file.
#
#   ./backup.sh                  by hand
#   ./backup.sh before-update    adds the word to the file name; such files are never removed automatically
#
# Optional: KEEP (default 30), BACKUP_DIR (default ./backups; point it at another disk if there is one).

set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
cd "$root"
dir="${BACKUP_DIR:-$root/backups}"
log="$dir/backup.log"
keep="${KEEP:-30}"
label="${1:-}"
case "$label" in *[!A-Za-z0-9_-]*) echo "The label may hold letters, digits, - and _ only." >&2; exit 1 ;; esac
mkdir -p "$dir"

say() { printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$log"; }
fail() { say "FAILED  $1"; echo "backup failed: $1" >&2; exit 1; }

database="$(docker compose exec -T db sh -c 'printf %s "$POSTGRES_DB"' 2>/dev/null || true)"
[ -n "$database" ] || fail "the db container did not answer (is Docker running and ILFMS started?)"

if [ -n "$label" ]; then
  name="${database}_$(date +%Y-%m-%d_%H%M)_${label}.dump"
else
  name="${database}_$(date +%Y-%m-%d).dump"
fi
inside="/tmp/$name"
target="$dir/$name"

docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -Fc -f "$1" "$2"' sh "$inside" "$database" \
    || fail "pg_dump did not finish"

# A dump that cannot be listed is not a backup.
entries="$(docker compose exec -T db pg_restore -l "$inside" | wc -l)" || fail "the dump could not be read back"
[ "$entries" -ge 10 ] || fail "the dump lists only $entries entries"

docker compose cp "db:$inside" "$target.part" > /dev/null 2>&1 || fail "the dump could not be copied out of the container"
docker compose exec -T db rm -f "$inside" > /dev/null 2>&1 || true
size="$(wc -c < "$target.part" | tr -d ' ')"
[ "$size" -ge 20000 ] || fail "the dump is only $size bytes"
mv -f "$target.part" "$target"
chmod 600 "$target"

removed=0
if [ -z "$label" ]; then
  while IFS= read -r old; do
    rm -f -- "$old"
    removed=$((removed + 1))
  done < <(ls -1 "$dir/${database}"_????-??-??.dump 2>/dev/null | sort -r | tail -n "+$((keep + 1))")
fi

say "ok      $name  $size bytes, $removed older removed"
echo "backup written: $target ($size bytes)"
