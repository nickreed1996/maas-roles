#!/bin/bash
# The model server of the local agents and the watchlist: llama.cpp's llama-server with the production
# Qwen3.8-Flash, on the compute machine (compute-machine-01, 10.10.10.81, since 2026-12-02).
# The compute machines are not MAAS roles (never deploy-role or update-role them): copy this script there
# and run it by hand, as root. Safe to run again: the key, the models and the saved slots are kept.
#   scp compute/llama-server-setup.sh ubuntu@10.10.10.81: && ssh ubuntu@10.10.10.81 sudo bash llama-server-setup.sh
# The API key is not in this repository. The first run makes /etc/llama-server/api-key empty, and the server
# will not start until it holds the key (the clients have it in qwen.env and /etc/watchlist/watchlist.env).
#
# What the clients rely on (battle-bots-poker and cad CLAUDE.md, decisions D-43): one 131,072-token pool
# shared by up to 4 sessions (-c 131072 -np 4 --kv-unified), idle sessions kept in the pool
# (--no-cache-idle-slots), slot states saved in /srv/kv-cache (the prefix templates), model name
# qwen3.8-flash. Don't change these without telling Nick; after a change of llama.cpp, the model or -ctk/-ctv,
# rebuild the prefix templates (scripts/prefix_template.py build in each project).
set -euo pipefail

LLAMA_CPP_REF=78a8ae14be559b45f5f13ddee82c188b683d5d8d   # the build the agents' metrics were taken with
MODEL=/srv/models/Qwen3.8-Flash-Next-UD-IQ4_XS/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf
GPU_CAP_W=200          # owner, 2026-12-01: the Radeon VII always runs at 200 W (it hangs at 250 W)
PROXY=http://10.10.10.2:8000
SRC=/opt/llama.cpp
CORES=$(lscpu -p=CORE,SOCKET | grep -v '^#' | sort -u | wc -l)
echo "[llama-server] start: llama.cpp ${LLAMA_CPP_REF:0:9}, $CORES cores"

[ -f "$MODEL" ] || { echo "Model missing: $MODEL (copy it from the NAS: network-archive-18TB/ai-models)"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq build-essential cmake ninja-build git libvulkan-dev spirv-headers glslc \
    mesa-vulkan-drivers vulkan-tools > /dev/null

# The GPU power cap, set at every boot before the server starts.
cat > /etc/systemd/system/gpu-power-cap.service <<EOF
[Unit]
Description=Cap the GPU at $GPU_CAP_W W (owner 2026-12-01: the Radeon VII hot spot passes 120 C and it hangs at 250 W)
After=systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c "for f in /sys/class/drm/card*/device/hwmon/hwmon*/power1_cap; do echo $((GPU_CAP_W * 1000000)) > \$f; done"

[Install]
WantedBy=multi-user.target
EOF

id llama >/dev/null 2>&1 || useradd --system --home /var/lib/llama --create-home --shell /usr/sbin/nologin llama
usermod -aG render,video llama
install -d -o llama -g llama -m 0750 /srv/kv-cache

# llama.cpp at the pinned commit, Vulkan build of llama-server only.
if [ ! -d "$SRC/.git" ]; then git -c http.proxy=$PROXY clone -q https://github.com/ggml-org/llama.cpp "$SRC"; fi
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$LLAMA_CPP_REF" ]; then
    git -C "$SRC" -c http.proxy=$PROXY fetch -q origin
    git -C "$SRC" -c advice.detachedHead=false checkout -q "$LLAMA_CPP_REF"
    rm -rf "$SRC/build"
fi
if [ ! -x "$SRC/build/bin/llama-server" ]; then
    cmake -S "$SRC" -B "$SRC/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON -DGGML_NATIVE=ON \
        -DLLAMA_CURL=OFF > /dev/null
    ninja -C "$SRC/build" -j "$(nproc)" llama-server > /dev/null
fi
echo "[llama-server] built: $("$SRC/build/bin/llama-server" --version 2>&1 | grep -m1 version)"

install -d -o root -g llama -m 0750 /etc/llama-server
[ -e /etc/llama-server/api-key ] || install -o root -g llama -m 0640 /dev/null /etc/llama-server/api-key
# The production settings, as on compute-machine-00 (benchkit LLM_PROD_ARGS) with the same pool and slots.
cat > /etc/llama-server/llama-server.env <<EOF
# Settings of llama-server. After a change: sudo systemctl restart llama-server
LLAMA_ARGS=-m $MODEL --alias qwen3.8-flash --host 0.0.0.0 --port 8080 --api-key-file /etc/llama-server/api-key -c 131072 -np 4 --kv-unified --no-cache-idle-slots --slot-save-path /srv/kv-cache -ngl 99 -ncmoe 44 -fa on -b 4096 -ub 4096 -ctk q8_0 -ctv q8_0 -t $CORES
EOF

cat > /etc/systemd/system/llama-server.service <<EOF
[Unit]
Description=llama-server: Qwen3.8-Flash for the local agents and the watchlist (port 8080)
Wants=network-online.target
After=network-online.target gpu-power-cap.service
Requires=gpu-power-cap.service

[Service]
User=llama
Group=llama
EnvironmentFile=/etc/llama-server/llama-server.env
ExecCondition=/bin/sh -c 'test -s /etc/llama-server/api-key || { echo "no key in /etc/llama-server/api-key"; exit 1; }'
ExecStart=/bin/sh -c 'exec $SRC/build/bin/llama-server \$LLAMA_ARGS'
Restart=on-failure
RestartSec=10
LimitMEMLOCK=infinity

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now gpu-power-cap.service
systemctl enable llama-server.service
if [ -s /etc/llama-server/api-key ]; then
    systemctl restart llama-server
    echo "[llama-server] started; loading the model takes a minute: journalctl -fu llama-server"
else
    echo "[llama-server] put the key in /etc/llama-server/api-key, then: sudo systemctl start llama-server"
fi
echo "[llama-server] done"
