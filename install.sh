#!/usr/bin/env bash
# ILFMS installer (the same path as PortSight's).
#
#   curl -fsSL https://raw.githubusercontent.com/shunsing22/ilfms-releases/main/install.sh | bash
#
# Checks that Docker is there, asks where to install, which port to use and how people reach the
# server, writes .env with new random secrets, downloads the ready-built images and starts them.
# Running it again in the same folder keeps the existing .env and data.
#
# Answers can be given up front instead of typed:
#   ILFMS_DIR=/opt/ilfms ILFMS_PORT=9443 ILFMS_ADDRESS=server.example.edu

set -euo pipefail

DEFAULT_DIR="/opt/ilfms"
DEFAULT_PORT="9443"
RELEASES_URL="${ILFMS_RELEASES_URL:-https://raw.githubusercontent.com/shunsing22/ilfms-releases/main}"

echo ""
echo "  ILFMS installer"
echo ""

command -v docker >/dev/null 2>&1 || {
  echo "Error: Docker is not installed."
  echo "  Install Docker: https://docs.docker.com/engine/install/"
  exit 1
}
docker compose version >/dev/null 2>&1 || {
  echo "Error: Docker Compose is not installed (the 'docker compose' command)."
  echo "  See: https://docs.docker.com/compose/install/"
  exit 1
}
command -v openssl >/dev/null 2>&1 || { echo "Error: openssl is needed to make the secrets."; exit 1; }

ask() {  # ask "question" default  -> answer on stdout
  local answer=""
  printf "  %s [%s]: " "$1" "$2" > /dev/tty
  read -r answer < /dev/tty || true
  printf '%s' "${answer:-$2}"
}

port_in_use() {  # true when something on this server already answers on the port
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

if [ -n "${ILFMS_DIR:-}" ]; then
  INSTALL_DIR="$ILFMS_DIR"
else
  echo "  Where should ILFMS be installed? The folder holds docker-compose.yml, .env,"
  echo "  the certificate and the backups. The application itself runs inside Docker."
  INSTALL_DIR="$(ask "Install folder" "$DEFAULT_DIR")"
fi
echo ""
echo "Install folder: $INSTALL_DIR"
mkdir -p "$INSTALL_DIR/certs" "$INSTALL_DIR/backups"
cd "$INSTALL_DIR"

fetch() {  # fetch name target
  curl -fsSL "$RELEASES_URL/$1" -o "$2"
}

echo "Downloading the Docker file and the helper scripts..."
fetch docker-compose.prod.yml docker-compose.yml
for script in update.sh backup.sh restore.sh; do
  fetch "$script" "$script" && chmod +x "$script"
done

if [ -f .env ]; then
  chmod 600 .env 2>/dev/null || true
  echo "Existing .env found: keeping the current settings."
else
  if [ -n "${ILFMS_PORT:-}" ]; then
    PORT="$ILFMS_PORT"
    case "$PORT" in ''|*[!0-9]*) echo "Error: '$PORT' is not a port number."; exit 1 ;; esac
    if port_in_use "$PORT"; then
      echo "Error: port $PORT is already in use on this server. Choose another one."
      exit 1
    fi
  else
    echo ""
    echo "  Which port should ILFMS use on this server? It needs one that nothing else uses."
    suggested="$DEFAULT_PORT"
    while port_in_use "$suggested"; do suggested=$((suggested + 1)); done
    if [ "$suggested" != "$DEFAULT_PORT" ]; then
      echo "  Port $DEFAULT_PORT is already in use here, so $suggested is suggested."
    fi
    while true; do
      PORT="$(ask "Port" "$suggested")"
      case "$PORT" in
        ''|*[!0-9]*) echo "  '$PORT' is not a port number." ;;
        *) if port_in_use "$PORT"; then
             echo "  Port $PORT is already in use on this server. Choose another one."
           else
             break
           fi ;;
      esac
    done
  fi

  if [ -n "${ILFMS_ADDRESS:-}" ]; then
    ADDRESS="$ILFMS_ADDRESS"
  else
    echo ""
    echo "  What do people type in the browser to reach this server? A host name or an IP address,"
    echo "  without http:// and without the port."
    ADDRESS="$(ask "Server address" "$(hostname -f 2>/dev/null || hostname)")"
  fi
  ADDRESS="$(printf '%s' "$ADDRESS" | tr -d ' ')"

  echo ""
  echo "Writing .env with new random secrets..."
  old_umask="$(umask)"
  umask 077
  cat > .env << EOF
# ILFMS settings. Keep this file private: it holds the secrets.
ILFMS_PORT=${PORT}
# Which release to run. latest follows new releases at each ./update.sh; a version (for example 1.0.0) pins one.
ILFMS_VERSION=latest
PUBLIC_BASE_URL=https://${ADDRESS}:${PORT}
CORS_ORIGINS=https://${ADDRESS}:${PORT},http://${ADDRESS}:${PORT}
POSTGRES_USER=ilfms
POSTGRES_DB=ilfms
POSTGRES_PASSWORD=$(openssl rand -hex 24)
SECRET_KEY=$(openssl rand -hex 32)
# Protects the passwords typed into the app (Catalyst Center, Cisco, PortSight). Keep a copy somewhere safe.
CREDENTIAL_ENCRYPTION_KEY=$(openssl rand -base64 32 | tr '+/' '-_')
ACCESS_TOKEN_EXPIRE_MINUTES=480
# Password sign-in. Set to false once single sign-on is in use and passwords are no longer wanted.
LOCAL_LOGIN=true
# Outgoing mail for lifecycle notices. Mail stays off unless SMTP_HOST and SMTP_FROM are both set.
# SMTP_HOST=
# SMTP_PORT=587
# SMTP_USERNAME=
# SMTP_PASSWORD=
# SMTP_FROM=
EOF
  umask "$old_umask"
  chmod 600 .env
fi

PORT="$(grep '^ILFMS_PORT=' .env | cut -d= -f2-)"
PORT="${PORT:-$DEFAULT_PORT}"

if [ "${ILFMS_SKIP_PULL:-}" != "1" ]; then
  echo ""
  echo "Downloading the images..."
  if ! docker compose pull; then
    echo ""
    echo "The images could not be downloaded. If they are private, sign this server in to GitHub's"
    echo "registry once, then run the installer again:"
    echo "    docker login ghcr.io -u <GitHub user name>     (password: a token that may read packages)"
    exit 1
  fi
fi

echo ""
echo "Starting ILFMS..."
docker compose up -d

SCHEME=http
if [ -f certs/cert.pem ] && [ -f certs/key.pem ]; then SCHEME=https; fi
printf "Waiting for it to answer"
ok=no
for _ in $(seq 1 60); do
  if [ "$(curl -ks -o /dev/null -w '%{http_code}' "$SCHEME://localhost:$PORT/api/v1/health" || true)" = "200" ]; then ok=yes; break; fi
  printf "."
  sleep 2
done
echo ""
if [ "$ok" != yes ]; then
  echo "ILFMS did not answer on port $PORT yet. Look at:  cd $INSTALL_DIR && docker compose logs backend"
  exit 1
fi

ADDRESS_SHOWN="$(grep '^PUBLIC_BASE_URL=' .env | cut -d= -f2- | sed 's#^https\?://##')"
echo ""
echo "  ILFMS is running:  $SCHEME://${ADDRESS_SHOWN:-localhost:$PORT}"
echo ""
if [ "$SCHEME" = http ]; then
  echo "  It is on plain HTTP for now. For HTTPS put the certificate and its key in"
  echo "    $INSTALL_DIR/certs/cert.pem  and  $INSTALL_DIR/certs/key.pem"
  echo "  then run:  cd $INSTALL_DIR && docker compose restart frontend"
  echo "  Do this before people sign in with passwords."
  echo ""
fi
echo "  A new, empty install asks the first visitor to create the administrator account."
echo "  To load a database backup from another machine instead:"
echo "    cd $INSTALL_DIR && ./restore.sh <backup file>"
echo ""
echo "  Every day:   ./backup.sh     (add it to cron, see the guide)"
echo "  New release: ./update.sh"
echo ""
