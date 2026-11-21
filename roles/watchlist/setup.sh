#!/bin/bash
# Role 'watchlist': the market events and news page (source: ~/watchlist on the Claude Code VM).
# Installs the release in /mnt/deploy/releases/watchlist/current (made by roles/watchlist/make-release).
# Two services: watchlist-web (the page and its API, port 18090) and watchlist-worker (collects the
# data through the MAAS proxy, asks the model server for summaries).
# After this: open http://<this machine>:18090/
# Safe to run again: the database in /var/lib/watchlist and /etc/watchlist/watchlist.env are kept.
set -euo pipefail

PORT=18090
TAILSCALE_PORTS="22 $PORT"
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
# The key of the model server (llama-server on 10.10.10.100).
LLM_API_KEY=
ENV
  )
fi
chown root:watchlist /etc/watchlist/watchlist.env
chmod 0640 /etc/watchlist/watchlist.env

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
systemctl enable watchlist-web watchlist-worker
systemctl restart watchlist-web watchlist-worker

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
