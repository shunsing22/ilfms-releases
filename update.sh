#!/usr/bin/env bash
# Update ILFMS on this server to the newest release (or to the one named by ILFMS_VERSION in .env).
# Lives in the install folder.
#
#   ./update.sh
#
# Backs up the database first, refreshes docker-compose.yml and the helper scripts, downloads the
# images and restarts. The start-up applies any database changes. .env, certs/ and backups/ are not touched.
#
# Going back to an older release afterwards: set ILFMS_VERSION=<that version> in .env, then
# ./restore.sh backups/<the ..._before-update.dump made by this run>, because a newer release may
# have changed the database.

set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
cd "$root"
RELEASES_URL="${ILFMS_RELEASES_URL:-https://raw.githubusercontent.com/shunsing22/ilfms-releases/main}"
chmod 600 .env 2>/dev/null || true

echo "Backing up the database..."
./backup.sh before-update

echo "Refreshing docker-compose.yml and the helper scripts..."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if curl -fsSL "$RELEASES_URL/docker-compose.prod.yml" -o "$tmp/docker-compose.yml"; then
  if ! cmp -s "$tmp/docker-compose.yml" docker-compose.yml; then
    # Checked before it replaces the working file; the old one is kept beside it.
    if docker compose -f "$tmp/docker-compose.yml" --env-file .env config -q 2>/dev/null; then
      cp docker-compose.yml "docker-compose.yml.bak-$(date +%Y%m%d)"
      cp "$tmp/docker-compose.yml" docker-compose.yml
      echo "  docker-compose.yml updated (the previous one is kept as docker-compose.yml.bak-$(date +%Y%m%d))"
    else
      echo "  The new docker-compose.yml did not pass Docker's check; keeping the current one."
    fi
  fi
  for script in backup.sh restore.sh update.sh; do
    if curl -fsSL "$RELEASES_URL/$script" -o "$tmp/$script" && ! cmp -s "$tmp/$script" "$script"; then
      # Replaced by a move, so this running copy of update.sh is not rewritten under itself.
      chmod +x "$tmp/$script" && mv -f "$tmp/$script" "$script"
      echo "  $script updated"
    fi
  done
else
  echo "  The release files could not be reached; going on with the files already here."
fi

if [ "${ILFMS_SKIP_PULL:-}" != "1" ]; then
  echo "Downloading the images..."
  docker compose pull
fi
echo "Restarting..."
docker compose up -d

port="$(grep '^ILFMS_PORT=' .env 2>/dev/null | cut -d= -f2-)"; port="${port:-9443}"
scheme=http; if [ -f certs/cert.pem ] && [ -f certs/key.pem ]; then scheme=https; fi
printf "Waiting for it to answer"
ok=no
for _ in $(seq 1 90); do
  if [ "$(curl -ks -o /dev/null -w '%{http_code}' "$scheme://localhost:$port/api/v1/health" || true)" = "200" ]; then ok=yes; break; fi
  printf "."
  sleep 2
done
echo ""
if [ "$ok" != yes ]; then
  echo "ILFMS did not answer after the update. Look at:  docker compose logs backend"
  echo "The database as it was before this update is in backups/ (the newest ..._before-update.dump)."
  exit 1
fi

# Old ILFMS images no container uses any more.
docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' \
  | awk '$1 ~ /^ghcr\.io\/shunsing22\/inventoryapp\// {print $2}' | sort -u \
  | while read -r id; do docker image rm "$id" > /dev/null 2>&1 || true; done

echo "ILFMS is up to date and running."
