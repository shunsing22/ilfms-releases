#!/usr/bin/env bash
# Replace the ILFMS database on this server with a backup file. Lives in the install folder.
#
#   ./restore.sh <backup file>
#
# The file is a pg_dump custom-format dump: one made by ./backup.sh here, or one made on another
# machine (for example the development PC's ilfms_pilot_<date>.dump). Everything now in this
# server's database is replaced. The current database is backed up first (backups/..._before-restore.dump).
#
# The backup may come from an older release than the one running here: the app brings it up to date
# when it starts. It must not come from a NEWER release than the one running here.
#
# ILFMS_RESTORE_YES=1 skips the question (for scripts).

set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
cd "$root"

file="${1:-}"
[ -n "$file" ] && [ -f "$file" ] || { echo "Usage: ./restore.sh <backup file>" >&2; exit 1; }
[ "$(head -c 5 "$file")" = "PGDMP" ] || { echo "'$file' is not a database backup made with pg_dump -Fc." >&2; exit 1; }

docker compose exec -T db true 2>/dev/null || { echo "The db container is not running. Start ILFMS first: docker compose up -d" >&2; exit 1; }

q() { docker compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "$1"' sh "$1"; }

now="$(q "select count(*) from asset" 2>/dev/null || echo "none yet")"
echo ""
echo "  This replaces EVERYTHING in this server's ILFMS database with:"
echo "    $file"
echo "  Assets in the database now: $now"
echo ""
if [ "${ILFMS_RESTORE_YES:-}" != "1" ]; then
  printf "  Type yes to go on: " > /dev/tty
  read -r answer < /dev/tty || answer=""
  [ "$answer" = "yes" ] || { echo "Nothing was changed."; exit 1; }
fi

if [ "$now" != "none yet" ]; then
  echo "Backing up the current database first..."
  ./backup.sh before-restore
fi

echo "Stopping the app..."
docker compose stop backend > /dev/null

docker compose cp "$file" db:/tmp/restore.dump > /dev/null
# Checked before anything is removed: a file that cannot be listed is not loaded.
docker compose exec -T db pg_restore -l /tmp/restore.dump > /dev/null \
  || { docker compose start backend > /dev/null; echo "The file could not be read as a backup. Nothing was changed." >&2; exit 1; }

echo "Loading the backup..."
# Start from an empty schema, so nothing of the old database is left beside the restored one.
q "set client_min_messages to warning; drop schema public cascade; create schema public;" > /dev/null
if ! docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges --exit-on-error /tmp/restore.dump'; then
  echo "" >&2
  echo "The backup did not load completely. The app is left stopped." >&2
  echo "Put the previous database back with:  ./restore.sh backups/<the newest ..._before-restore.dump>" >&2
  exit 1
fi
docker compose exec -T db rm -f /tmp/restore.dump
# A freshly loaded database has no statistics yet, and the lists and the dashboard are slow without them.
q "analyze" > /dev/null 2>&1 || true

echo "Starting the app (it brings the database up to date if the backup is from an older release)..."
docker compose start backend > /dev/null
port="$(grep '^ILFMS_PORT=' .env 2>/dev/null | cut -d= -f2-)"; port="${port:-9443}"
scheme=http; if [ -f certs/cert.pem ] && [ -f certs/key.pem ]; then scheme=https; fi
ok=no
for _ in $(seq 1 60); do
  if [ "$(curl -ks -o /dev/null -w '%{http_code}' "$scheme://localhost:$port/api/v1/health" || true)" = "200" ]; then ok=yes; break; fi
  sleep 2
done
[ "$ok" = yes ] || { echo "The app did not answer after the restore. Look at: docker compose logs backend" >&2; exit 1; }

echo ""
echo "  Done. Assets in the database now: $(q "select count(*) from asset")"
echo ""
echo "  The people and their passwords are now the ones in the backup. If you cannot sign in, set a"
echo "  password for your account from here:"
echo "    docker compose exec backend python -m scripts.set_password <your e-mail>"
echo "  Passwords typed into the app on the other machine (Cisco, Catalyst Center, PortSight key)"
echo "  cannot be read here: type them in again on their Setup screens."
echo ""
