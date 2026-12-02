#!/bin/bash
# Role 'watchlist': the market events and news page (source: ~/watchlist on the Claude Code VM).
# Installs the release in /mnt/deploy/releases/watchlist/current (made by roles/watchlist/make-release).
# Two services: watchlist-web (the page and its API, port 18090) and watchlist-worker (collects the
# data through the MAAS proxy, asks the model server for summaries).
# After this: open http://<this machine>:18090/
# Safe to run again: the database in /var/lib/watchlist and /etc/watchlist/watchlist.env are kept.
set -euo pipefail

PORT=18090
NTFY_PORT=2586          # the notification server (ntfy): the owner's phone subscribes to it over Tailscale
TAILSCALE_PORTS="22 $PORT $NTFY_PORT"
REL=/mnt/deploy/releases/watchlist/current
echo "[watchlist] start: release $(cat "$REL/VERSION"), port $PORT"

# A machine has one job. The poker development server that ran here before is stopped, not removed:
# its files and /var/lib/poker stay on the disk.
if systemctl list-unit-files poker-server.service --no-legend 2>/dev/null | grep -q poker-server; then
  systemctl disable --now poker-server 2>/dev/null || true
  echo "[watchlist] poker-server is stopped and disabled (its data in /var/lib/poker is kept)"
fi

export DEBIAN_FRONTEND=noninteractive
apt-get install -y python3-venv

id watchlist >/dev/null 2>&1 || useradd --system --home /var/lib/watchlist --create-home watchlist
install -d -o watchlist -g watchlist -m 0750 /var/lib/watchlist
install -d -o root -g root -m 0755 /opt/watchlist

# The settings that are secrets are made here, on the machine, and filled in by the owner. They are
# never in the repository, on the share, or in MAAS user data.
install -d -o root -g watchlist -m 0750 /etc/watchlist
if [ ! -e /etc/watchlist/watchlist.env ]; then
  (umask 027; cat > /etc/watchlist/watchlist.env <<'ENV'
# Settings of the watchlist services. After a change: sudo systemctl restart watchlist-worker watchlist-web
# SEC requires a contact email address in the User-Agent of every request to sec.gov (sent only there).
SEC_CONTACT=
# The key of the model server (llama-server on compute-machine-01, 10.10.10.81).
LLM_API_KEY=
ENV
  )
fi
chown root:watchlist /etc/watchlist/watchlist.env
chmod 0640 /etc/watchlist/watchlist.env

# Alerts. The topic is the name the phone subscribes to; who knows it can read the alerts, so it is made
# here, one time, and kept with the other secrets.
grep -q '^NTFY_TOPIC=.' /etc/watchlist/watchlist.env \
  || echo "NTFY_TOPIC=watchlist-$(head -c 9 /dev/urandom | base64 | tr -d '/+=' | tr 'A-Z' 'a-z')" >> /etc/watchlist/watchlist.env

# The notification server: only what is new is installed.
if [ "$(dpkg-query -W -f='${Version}' ntfy 2>/dev/null)" != "$(cat "$REL/NTFY_VERSION")" ]; then
  dpkg -i "$REL/ntfy.deb" > /dev/null
  echo "[watchlist] ntfy $(cat "$REL/NTFY_VERSION") installed"
fi
# This machine's Tailscale address: the phone reaches the page and the notification server there.
TS_IP=$(tailscale ip -4 2>/dev/null | head -1 || true)
cat > /etc/watchlist/site.env <<ENV
# Written by roles/watchlist/setup.sh at each install. Not secrets.
NTFY_URL=http://127.0.0.1:$NTFY_PORT
NTFY_PUBLIC_URL=${TS_IP:+http://$TS_IP:$NTFY_PORT}
WATCHLIST_PUBLIC_URL=${TS_IP:+http://$TS_IP:$PORT}
ENV
chmod 0644 /etc/watchlist/site.env
# base-url must be the address the phone uses. upstream-base-url: an iPhone gets a wake-up through ntfy.sh
# (a notice that something is new for a topic, by a hash of its name; never the text of an alert).
cat > /etc/ntfy/server.yml <<YML
# Written by roles/watchlist/setup.sh. Reached over Tailscale and from this machine only (the guard in
# roles/common/tailscale.sh opens the port on tailscale0; nothing is published to the internet).
base-url: "http://${TS_IP:-127.0.0.1}:$NTFY_PORT"
listen-http: ":$NTFY_PORT"
upstream-base-url: "https://ntfy.sh"
cache-file: "/var/cache/ntfy/cache.db"
cache-duration: "72h"
enable-signup: false
enable-login: false
YML
# The lab network has no internet: the wake-up for the iPhone goes through the MAAS proxy.
mkdir -p /etc/systemd/system/ntfy.service.d
cat > /etc/systemd/system/ntfy.service.d/proxy.conf <<UNIT
[Service]
Environment=HTTPS_PROXY=http://10.10.10.2:8000
Environment=NO_PROXY=127.0.0.1,localhost
UNIT

# The Python dependencies: a venv from the wheels of the release, made again only when they changed.
WANT=$(cat "$REL/requirements.txt" | sha256sum | cut -d' ' -f1)-$(ls "$REL/wheels" | sha256sum | cut -d' ' -f1)
if [ "$(cat /opt/watchlist/venv/.wheels 2>/dev/null)" != "$WANT" ]; then
  rm -rf /opt/watchlist/venv
  python3 -m venv /opt/watchlist/venv
  /opt/watchlist/venv/bin/pip install -q --no-index --find-links "$REL/wheels" -r "$REL/requirements.txt"
  echo "$WANT" > /opt/watchlist/venv/.wheels
  echo "[watchlist] new venv: $(/opt/watchlist/venv/bin/pip list --format=freeze 2>/dev/null | wc -l) packages"
fi

# The code and the client: copy to a new directory, then switch, so a running process never sees half.
for part in watchlist static; do
  rm -rf "/opt/watchlist/$part.new"
  cp -r "$REL/$part" "/opt/watchlist/$part.new"
  rm -rf "/opt/watchlist/$part.old"
  [ ! -e "/opt/watchlist/$part" ] || mv "/opt/watchlist/$part" "/opt/watchlist/$part.old"
  mv "/opt/watchlist/$part.new" "/opt/watchlist/$part"
  rm -rf "/opt/watchlist/$part.old"
done
install -o root -g root -m 0644 "$REL/VERSION" /opt/watchlist/release
install -o root -g root -m 0755 "$REL/watchlist-run" /usr/local/bin/watchlist-run
install -o root -g root -m 0644 "$REL/watchlist-web.service" "$REL/watchlist-worker.service" /etc/systemd/system/

systemctl daemon-reload
systemctl enable ntfy watchlist-web watchlist-worker
systemctl restart ntfy watchlist-web watchlist-worker

bash /mnt/deploy/roles/common/tailscale.sh "$TAILSCALE_PORTS" || echo "[watchlist] WARNING: the Tailscale setup failed; the page works on the lab network without it"

for name in SEC_CONTACT LLM_API_KEY; do
  grep -Eq "^$name=.+" /etc/watchlist/watchlist.env \
    || echo "[watchlist] WARNING: $name is empty in /etc/watchlist/watchlist.env (see the comments in that file)"
done

# The page must answer and the worker must still run before the role is done.
for i in $(seq 1 30); do
  if /opt/watchlist/venv/bin/python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:$PORT/api/health', timeout=3).status == 200 else 1)" 2>/dev/null \
     && systemctl is-active --quiet watchlist-worker; then
    echo "[watchlist] the page answers on port $PORT and the worker runs"
    echo "[watchlist] done"
    exit 0
  fi
  sleep 1
done
echo "[watchlist] FAILED: no answer on port $PORT, or the worker stopped"
systemctl status watchlist-web watchlist-worker --no-pager || true
exit 1
