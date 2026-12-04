#!/bin/bash
# ai.maas: the one OpenAI-compatible endpoint of the lab, on lab-gateway (10.10.10.2:8080).
# llama-swap in router mode (no local models, only "peers"): it reads the "model" field of the request and
# forwards the request (streaming included) to the machine that has the model, replacing the client's key with
# that machine's key. /v1/models lists the models of all machines.
#   qwen3.8-flash                      -> compute-machine-01 (the Threadripper) http://10.10.10.81:8080 (llama-server)
#   qwen3.6-35b-a3b, qwen3-14b         -> compute-machine-00 (the 5950X)        http://10.10.10.100:8080 (llama-swap,
#                                         which swaps the two models on its one GPU; asking for the 14B takes ~30 s)
# Clients: base URL http://ai.maas:8080/v1 (or http://10.10.10.2:8080/v1), key = /etc/ai-router/client-key.
# Run on lab-gateway as root; safe to run again. Keys (never in the repository, root-only, 0600):
#   /etc/ai-router/client-key            the key of the clients (made here)
#   /etc/ai-router/backend-cm01.key      the API key of llama-server on compute-machine-01 (/etc/llama-server/api-key there)
#   /etc/ai-router/backend-5950x.key     the API key of llama-swap on the 5950X (/etc/llama-swap/api-key there)
# DNS: MAAS owns DNS. ai.maas is a MAAS DNS record (maas lg dnsresources create fqdn=ai.maas ip_addresses=10.10.10.2).
# Ports: MAAS holds 53, 80, 5240-5253, 8000 (proxy); 8080 was free.
set -euo pipefail

SWAP_VERSION=278
SWAP_SHA256=c1b425f9d3a90269d9f157e27bf7fd2a70f1b1657c2f2f1248bdef393b6e1a65   # llama-swap_278_linux_amd64.tar.gz
LISTEN=10.10.10.2:8080

if ! /usr/local/bin/llama-swap --version 2>/dev/null | grep -q "v$SWAP_VERSION "; then
    t=$(mktemp -d)
    curl -fsSL -o "$t/ls.tgz" \
        "https://github.com/mostlygeek/llama-swap/releases/download/v$SWAP_VERSION/llama-swap_${SWAP_VERSION}_linux_amd64.tar.gz"
    echo "$SWAP_SHA256  $t/ls.tgz" | sha256sum -c - > /dev/null
    tar xzf "$t/ls.tgz" -C "$t" llama-swap
    install -m 0755 "$t/llama-swap" /usr/local/bin/llama-swap
    rm -rf "$t"
fi
echo "[ai-router] $(/usr/local/bin/llama-swap --version)"

id ai-router >/dev/null 2>&1 || useradd --system --home /var/lib/ai-router --create-home --shell /usr/sbin/nologin ai-router
install -d -m 0755 /etc/ai-router
for k in backend-cm01.key backend-5950x.key; do
    [ -s /etc/ai-router/$k ] || { echo "Missing /etc/ai-router/$k (see the header)"; exit 1; }
    chown root:root /etc/ai-router/$k; chmod 0600 /etc/ai-router/$k
done
if [ ! -s /etc/ai-router/client-key ]; then
    (umask 077; printf 'sk-%s' "$(head -c 36 /dev/urandom | base64 | tr -d '/+=\n')" > /etc/ai-router/client-key)
fi
chown root:root /etc/ai-router/client-key; chmod 0600 /etc/ai-router/client-key
(umask 077; {
    printf 'AI_ROUTER_KEY=%s\n' "$(cat /etc/ai-router/client-key)"
    printf 'CM01_KEY=%s\n' "$(cat /etc/ai-router/backend-cm01.key)"
    printf 'C00_KEY=%s\n' "$(cat /etc/ai-router/backend-5950x.key)"
} > /etc/ai-router/env)
chown root:root /etc/ai-router/env; chmod 0600 /etc/ai-router/env

# responseHeader 600 s: a request for the 14B (or the 35B) may wait for the 5950X to swap its model.
cat > /etc/ai-router/config.yaml <<'EOF'
# llama-swap as the router of the lab. After a change: sudo systemctl restart ai-router
logLevel: info
healthCheckTimeout: 60
apiKeys:
  - "${env.AI_ROUTER_KEY}"
models: {}
peers:
  compute-machine-01:
    proxy: http://10.10.10.81:8080
    apiKey: ${env.CM01_KEY}
    models:
      - qwen3.8-flash
    timeouts:
      connect: 10
      responseHeader: 600
  compute-machine-00:
    proxy: http://10.10.10.100:8080
    apiKey: ${env.C00_KEY}
    models:
      - qwen3.6-35b-a3b
      - qwen3-14b
    timeouts:
      connect: 10
      responseHeader: 600
EOF
(set -a; . /etc/ai-router/env; set +a; /usr/local/bin/llama-swap -config /etc/ai-router/config.yaml -validate)

cat > /etc/systemd/system/ai-router.service <<EOF
[Unit]
Description=ai-router: one OpenAI-compatible endpoint (ai.maas) for the models of all compute machines, $LISTEN
Wants=network-online.target
After=network-online.target

[Service]
User=ai-router
Group=ai-router
EnvironmentFile=/etc/ai-router/env
ExecStart=/usr/local/bin/llama-swap -config /etc/ai-router/config.yaml -listen $LISTEN
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable ai-router.service > /dev/null
systemctl restart ai-router.service
echo "[ai-router] done: http://$LISTEN/v1 (key: /etc/ai-router/client-key)"
