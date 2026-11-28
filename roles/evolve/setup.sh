#!/bin/bash
# Role 'evolve': the Battle Bots Poker evolution server. It evolves bot strategies without end.
# Installs the release in /mnt/deploy/releases/evolve/current (made by roles/evolve/make-release)
# and the settings roles/evolve/evolve.conf. Evolution opens no network port: look with
#   ssh ubuntu@<this machine> evolve-status
# Second job on this machine (the owner's decision, 2026-11-27): the KiCad tools hub, when a release
# of it is on the share (~/kicad-plugins: hub/deploy/make-release). Its page is on port 18100 and its
# live KiCad screen on 18101. A failure of the hub is reported at the end and does not stop evolution.
# Safe to run again (update-role): the service starts again and the run goes on where it stopped.
set -euo pipefail

REL=/mnt/deploy/releases/evolve/current
ROLE_DIR=/mnt/deploy/roles/evolve
echo "[evolve] start: release $(cat "$REL/VERSION")"

id evolve >/dev/null 2>&1 || useradd --system --home /var/lib/poker-evolve --create-home evolve
install -d -o evolve -g evolve -m 0755 /var/lib/poker-evolve
install -d -o root -g root -m 0755 /etc/poker-evolve /usr/local/lib/poker-evolve
install -o root -g root -m 0755 "$REL/poker_evolve" "$REL/evolve-loop" "$REL/evolve-status" /usr/local/bin/
install -o root -g root -m 0644 "$REL/theory_report.py" "$REL/split_report.py" "$REL/VERSION" /usr/local/lib/poker-evolve/
install -o root -g root -m 0644 "$ROLE_DIR/evolve.conf" /etc/poker-evolve/evolve.conf
install -o root -g root -m 0644 "$REL/poker-evolve.service" /etc/systemd/system/poker-evolve.service

# The program must start on this machine (a library or a CPU instruction that is missing shows here).
/usr/local/bin/poker_evolve status --db /tmp/evolve-check.$$.db > /dev/null
rm -f /tmp/evolve-check.$$.db*

HUB_REL=/mnt/deploy/releases/kicad-hub/current
HUB_PORTS="18100 18101"

# Tailscale: the owner's SSH and the hub (roles/common/tailscale.sh). A failure is reported, not fatal.
bash /mnt/deploy/roles/common/tailscale.sh "22 $HUB_PORTS" || echo "[evolve] WARNING: the Tailscale setup failed; evolution runs without it"

systemctl daemon-reload
systemctl enable poker-evolve
systemctl restart poker-evolve
sleep 5
if [ "$(systemctl is-active poker-evolve)" != active ]; then
  echo "[evolve] FAILED: the service does not run"
  systemctl status poker-evolve --no-pager || true
  exit 1
fi
echo "[evolve] the service runs"

if [ -f "$HUB_REL/setup.sh" ]; then
  bash "$HUB_REL/setup.sh" "$HUB_REL" || { echo "[evolve] FAILED: the KiCad tools hub setup (evolution runs)"; exit 1; }
fi
echo "[evolve] done"
