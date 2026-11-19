#!/bin/bash
# Tailscale on a homelab machine. Called by a role's setup.sh:
#     bash /mnt/deploy/roles/common/tailscale.sh "<tcp ports that may be reached over Tailscale>"
# for example "18080" (the production poker server, shared with friends: the game only) or "22 18080"
# (a development machine: SSH for the owner and the game).
# What it does:
#   - installs Tailscale from its apt repository (through the apt proxy when the machine has one);
#   - lets tailscaled reach the internet through that proxy (the ThinkCentres have no direct route out);
#   - a guard: traffic that comes in over Tailscale reaches only the ports given. Nothing else.
# What it does NOT do: sign in. That needs the owner's Tailscale account and is done once, by hand:
#     sudo tailscale up
# After that the machine keeps its Tailscale identity over a redeploy: update-role saves the identity
# file on the Claude Code VM (outside git and outside the share) and puts it back on a fresh machine.
# No key or token is stored in this repository, on the share or in MAAS.
# This machine is never a subnet router or an exit node: a friend reaches this machine only.
set -euo pipefail
PORTS=${1:?usage: tailscale.sh "<ports>"}
case "$PORTS" in *[!0-9\ ]*) echo "ports must be numbers"; exit 2;; esac
PORT_SET=$(echo $PORTS | tr ' ' ',')

PROXY=$(apt-config dump Acquire::http::Proxy 2>/dev/null | sed -n 's/^Acquire::http::Proxy "\(.*\)";$/\1/p' | head -1)
CURL=(curl -fsSL --max-time 30)
[ -z "$PROXY" ] || CURL+=(-x "$PROXY")

if ! command -v tailscale >/dev/null 2>&1; then
  . /etc/os-release
  "${CURL[@]}" "https://pkgs.tailscale.com/stable/ubuntu/$VERSION_CODENAME.noarmor.gpg" \
    > /usr/share/keyrings/tailscale-archive-keyring.gpg
  "${CURL[@]}" "https://pkgs.tailscale.com/stable/ubuntu/$VERSION_CODENAME.tailscale-keyring.list" \
    > /etc/apt/sources.list.d/tailscale.list
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q tailscale
fi

# tailscaled reads /etc/default/tailscaled. Through the proxy it reaches the coordination server and
# the relays over HTTPS; the connection to a friend is then relayed, which is fast enough for cards.
if [ -n "$PROXY" ]; then
  sed -i '/^\(HTTPS_PROXY\|HTTP_PROXY\|NO_PROXY\)=/d' /etc/default/tailscaled
  printf 'HTTPS_PROXY=%s\nHTTP_PROXY=%s\nNO_PROXY=localhost,127.0.0.1,10.10.10.0/24\n' "$PROXY" "$PROXY" >> /etc/default/tailscaled
fi

# The guard runs before every other firewall rule (priority -10), so it holds whatever Tailscale's own
# rules allow. Only the given ports, answers to what this machine started, and ping.
mkdir -p /etc/homelab
cat > /etc/homelab/tailscale-guard.nft <<NFT
table inet poker_guard
delete table inet poker_guard
table inet poker_guard {
  chain input {
    type filter hook input priority -10; policy accept;
    iifname != "tailscale0" accept
    ct state established,related accept
    tcp dport { $PORT_SET } accept
    icmp type echo-request accept
    icmpv6 type { echo-request, nd-neighbor-solicit, nd-neighbor-advert } accept
    drop
  }
}
NFT
cat > /etc/systemd/system/tailscale-guard.service <<'UNIT'
[Unit]
Description=Traffic over Tailscale reaches only the allowed ports
Before=tailscaled.service
After=nftables.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/homelab/tailscale-guard.nft

[Install]
WantedBy=multi-user.target tailscaled.service
UNIT
systemctl daemon-reload
systemctl enable tailscale-guard >/dev/null 2>&1
systemctl restart tailscale-guard
systemctl enable tailscaled >/dev/null 2>&1
systemctl restart tailscaled

# An older name of the guard (first version of this script).
systemctl disable --now poker-tailscale-guard >/dev/null 2>&1 || true
rm -f /etc/systemd/system/poker-tailscale-guard.service /etc/poker/tailscale-guard.nft

# tailscaled needs a few seconds to connect after a restart: wait before saying whether it is signed in.
for i in $(seq 1 15); do
  case "$(tailscale status --json 2>/dev/null | sed -n 's/.*"BackendState": *"\([A-Za-z]*\)".*/\1/p' | head -1)" in
    Starting|NoState|"") ;;   # not connected yet
    *) break ;;
  esac
  sleep 2
done
if tailscale status >/dev/null 2>&1; then
  echo "[tailscale] signed in as $(tailscale ip -4 2>/dev/null | head -1); ports open over Tailscale: $PORTS"
else
  echo "[tailscale] Tailscale is installed but NOT signed in. The owner runs once on this machine: sudo tailscale up"
fi
