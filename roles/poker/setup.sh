#!/bin/bash
# Role 'poker': the Battle Bots Poker game server (one binary with the browser client in it).
# Installs the release in /mnt/deploy/releases/poker/current (made by roles/poker/make-release); the
# production server installs releases/poker/production (set by ./promote).
# After this: players open http://<this machine>:18080/ ; the backend viewer is at /admin.
set -euo pipefail

# --- Settings ---------------------------------------------------------------------------------
# DEV_MODE=1 starts the server with --dev. This is FOR DEMOS ONLY: anybody can sign in with only a
# name (no password), open practice tables, and make tournaments. Set DEV_MODE=0 for a real
# server: then players register with an email and a password.
DEV_MODE=1
# The production server: players register with an email and a password. Every other machine is a
# development server.
case "$(hostname)" in thinkcenter-01) DEV_MODE=0 ;; esac
PORT=18080
# Tailscale (roles/common/tailscale.sh): what may be reached over it. The production server is shared
# with friends: the game only. On a development server the owner also gets SSH.
TAILSCALE_PORTS="22 $PORT"
case "$(hostname)" in thinkcenter-01) TAILSCALE_PORTS="$PORT" ;; esac
# ----------------------------------------------------------------------------------------------

REL=/mnt/deploy/releases/poker/current
# The production server installs the release ./promote chose for it (releases/poker/production), so an
# update of that machine never installs a release that did not run on the development server.
case "$(hostname)" in thinkcenter-01) [ -e /mnt/deploy/releases/poker/production ] && REL=/mnt/deploy/releases/poker/production ;; esac
echo "[poker] start: release $(cat "$REL/VERSION"), DEV_MODE=$DEV_MODE, port $PORT"

# The runtime libraries of the server (Drogon and what it needs). apt uses the MAAS proxy.
export DEBIAN_FRONTEND=noninteractive
apt-get install -y libdrogon1t64

id poker >/dev/null 2>&1 || useradd --system --home /var/lib/poker --create-home poker
install -o root -g root -m 0755 "$REL/poker_server" "$REL/poker_admin" /usr/local/bin/

# The operator token for the backend viewer is made here, on the machine. It is never in the
# repository, on the share, or in MAAS user data.
mkdir -p /etc/poker
if [ ! -s /etc/poker/admin.token ]; then
  (umask 077; head -c 24 /dev/urandom | base64 | tr -d '/+=' > /etc/poker/admin.token)
fi
chown root:poker /etc/poker/admin.token
chmod 0640 /etc/poker/admin.token
install -o root -g root -m 0644 "$REL/word-list.txt" /etc/poker/word-list.txt
# The bot set: the evolved bots this server fields. A release from before bot sets has none.
[ ! -f "$REL/bots.json" ] || install -o root -g root -m 0644 "$REL/bots.json" /etc/poker/bots.json
# Which release runs here: ./promote compares it between the development and the production server.
install -o root -g root -m 0644 "$REL/VERSION" /etc/poker/release

DEV_FLAG=""
[ "$DEV_MODE" = "1" ] && DEV_FLAG=" --dev"
sed -e "s/--port 18080/--port $PORT/" -e "/^ExecStart=/ s/\$/$DEV_FLAG/" \
  "$REL/poker-server.service" > /etc/systemd/system/poker-server.service
systemctl daemon-reload
systemctl enable poker-server
systemctl restart poker-server

# Tailscale is not needed for the game on the home network: a failure is reported, not fatal.
bash /mnt/deploy/roles/common/tailscale.sh "$TAILSCALE_PORTS" || echo "[poker] WARNING: the Tailscale setup failed; the game runs without it"

# The server must answer before the role is done.
for i in $(seq 1 20); do
  if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
    echo "[poker] the server answers on port $PORT"
    echo "[poker] done"
    exit 0
  fi
  sleep 1
done
echo "[poker] FAILED: no answer on port $PORT"
systemctl status poker-server --no-pager || true
exit 1
