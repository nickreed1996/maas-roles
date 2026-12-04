#!/bin/bash
# The model switcher of the 5950X (compute-machine-00, 10.10.10.100, RX 6750 XT 12 GB, 32 GB RAM):
# llama-swap runs one llama-server at a time and swaps it by the "model" field of the request:
#   qwen3.6-35b-a3b  the default, loaded at start, never unloaded (35B MoE, 3B active, experts split GPU/RAM)
#   qwen3-14b        the spare, loaded when asked for (dense 14B, all on the GPU); after 10 minutes idle it is
#                    unloaded and llama-swap-warm loads the default again.
# Listens on 10.10.10.100:8080, needs the API key in /etc/llama-swap/api-key (made here, root-only).
# The compute machines are not MAAS roles (never deploy-role or update-role them): copy this script there
# and run it by hand, as root. Safe to run again: the key, the models and the build are kept.
#   scp compute/5950x-llama-swap-setup.sh ubuntu@10.10.10.100: && ssh ubuntu@10.10.10.100 sudo bash 5950x-llama-swap-setup.sh
# The models are not in this repository: /srv/models/hf/{Qwen3.6-35B-A3B-Q4_K_M,Qwen3-14B-Q4_K_M}.gguf
# (Hugging Face, through the proxy; the NAS has a copy in network-archive-18TB/ai-models once exported).
# Measured on this machine 2026-12-03/04 (benchmark notes in the lab notes): 35B MoE 190-305 prompt t/s,
# ~35 generation t/s at 65k context; 14B 4-bit ~150 / ~22 t/s at 40k (its limit).
set -euo pipefail

LLAMA_CPP_REF=78a8ae14be559b45f5f13ddee82c188b683d5d8d   # same build as compute-machine-01
SWAP_VERSION=278
SWAP_SHA256=c1b425f9d3a90269d9f157e27bf7fd2a70f1b1657c2f2f1248bdef393b6e1a65   # llama-swap_278_linux_amd64.tar.gz
PROXY=http://10.10.10.2:8000
LISTEN=10.10.10.100:8080
SRC=/opt/llama.cpp
M35=/srv/models/hf/Qwen3.6-35B-A3B-Q4_K_M.gguf
M14=/srv/models/hf/Qwen3-14B-Q4_K_M.gguf
CORES=$(lscpu -p=CORE,SOCKET | grep -v '^#' | sort -u | wc -l)
echo "[llama-swap] start: llama.cpp ${LLAMA_CPP_REF:0:9}, llama-swap v$SWAP_VERSION, $CORES cores"

for m in "$M35" "$M14"; do [ -f "$m" ] || { echo "Model missing: $m"; exit 1; }; done

CHANGED=0
# put MODE PATH < content: writes the file only when it differs (sets CHANGED=1), owner root
put() {
    local t; t=$(mktemp); cat > "$t"
    if ! cmp -s "$t" "$2"; then install -m "$1" -o root -g root "$t" "$2"; CHANGED=1; echo "[llama-swap] wrote $2"; fi
    rm -f "$t"
}

export DEBIAN_FRONTEND=noninteractive
apt-get install -y -qq build-essential cmake ninja-build git curl python3 libvulkan-dev spirv-headers glslc \
    mesa-vulkan-drivers vulkan-tools > /dev/null

# The GPU power cap (200 W, the RX 6750 XT firmware maximum), the same script as on compute-machine-01
# (compute/gpu-power-cap beside this script, taken from llama-server-setup.sh), card by card by PCI slot at every boot.
HERE=$(dirname "$(readlink -f "$0")")
if [ -f "$HERE/gpu-power-cap" ]; then put 0755 /usr/local/sbin/gpu-power-cap < "$HERE/gpu-power-cap"
elif [ ! -x /usr/local/sbin/gpu-power-cap ]; then echo "Missing /usr/local/sbin/gpu-power-cap: copy compute/gpu-power-cap beside this script"; exit 1; fi
put 0644 /etc/systemd/system/gpu-power-cap.service <<EOF
[Unit]
Description=Cap every GPU at 200 W, card by card by PCI slot (the RX 6750 XT firmware maximum is 200 W)
After=systemd-modules-load.service systemd-udevd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/gpu-power-cap --default 200 0000:2f:00.0=200

[Install]
WantedBy=multi-user.target
EOF

# The old 180B server (an old leftover config of compute-machine-00: -ncmoe 44 for the 180B) must never start
# here. Its unit and settings are moved away (the copy is in /root/backup-llama-server-*).
if [ -f /etc/systemd/system/llama-server.service ] || [ -d /etc/llama-server ]; then
    systemctl disable --now llama-server.service 2>/dev/null || true
    bk=/root/backup-llama-server-$(date +%Y%m%d-%H%M%S)
    install -d -m 0700 "$bk"
    [ -f /etc/systemd/system/llama-server.service ] && mv /etc/systemd/system/llama-server.service "$bk/"
    [ -d /etc/llama-server ] && mv /etc/llama-server "$bk/"
    echo "[llama-swap] old llama-server unit and settings moved to $bk"
fi
# gpu-hang-reboot is installed later in this script, pointed at llama-swap (not the old
# llama-server.service). compute/README.md describes the thresholds.
if [ "$(timedatectl show -p Timezone --value 2>/dev/null || true)" != "America/Denver" ]; then
    timedatectl set-timezone America/Denver
fi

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
echo "[llama-swap] built: $("$SRC/build/bin/llama-server" --version 2>&1 | grep -m1 version)"

# llama-swap: the pinned release binary, checksum verified.
if ! /usr/local/bin/llama-swap --version 2>/dev/null | grep -q "v$SWAP_VERSION "; then
    t=$(mktemp -d)
    curl -fsSL -x $PROXY -o "$t/ls.tgz" \
        "https://github.com/mostlygeek/llama-swap/releases/download/v$SWAP_VERSION/llama-swap_${SWAP_VERSION}_linux_amd64.tar.gz"
    echo "$SWAP_SHA256  $t/ls.tgz" | sha256sum -c - > /dev/null
    tar xzf "$t/ls.tgz" -C "$t" llama-swap
    install -m 0755 "$t/llama-swap" /usr/local/bin/llama-swap
    rm -rf "$t"
fi
echo "[llama-swap] $(/usr/local/bin/llama-swap --version)"

id llama >/dev/null 2>&1 || useradd --system --home /var/lib/llama --create-home --shell /usr/sbin/nologin llama
usermod -aG render,video llama

# The API key (never printed): /etc/llama-swap/api-key is the key alone (clients: Authorization: Bearer <key>);
# /etc/llama-swap/env is the same key as an environment file for systemd. Both root-only.
install -d -m 0755 /etc/llama-swap
if [ ! -s /etc/llama-swap/api-key ]; then
    (umask 077; printf 'sk-%s' "$(head -c 36 /dev/urandom | base64 | tr -d '/+=\n')" > /etc/llama-swap/api-key)
fi
chown root:root /etc/llama-swap/api-key; chmod 0600 /etc/llama-swap/api-key
printf 'LLAMA_SWAP_API_KEY=%s\n' "$(cat /etc/llama-swap/api-key)" | put 0600 /etc/llama-swap/env

# The two models. One llama-server at a time (one group, swap: true) on the one GPU.
# Flags: measured on this machine 2026-12-03/04 (see the header). Both pinned to the 16 physical cores
# (CPUs 0-15 are one thread of each core; the SMT siblings are 16-31).
# - 35B: 20 of the expert layers' tensors stay in RAM (-ncmoe 20); -c 65536 is ONE pool shared by up to 2
#   requests (-np 2 --kv-unified), so a single request still gets all 65k.
# - 14B: all layers on the GPU, 40,960 tokens is the model's own limit (-ub 512 keeps the compute buffer small).
# llama-server listens on 127.0.0.1 only, the port is chosen by llama-swap.
put 0644 /etc/llama-swap/config.yaml <<EOF
# llama-swap on the 5950X. After a change: sudo systemctl restart llama-swap  (the default model reloads at once)
healthCheckTimeout: 300
logLevel: info
startPort: 10001
globalTTL: 0
apiKeys:
  - "\${env.LLAMA_SWAP_API_KEY}"
macros:
  llama: >
    $SRC/build/bin/llama-server --host 127.0.0.1 --port \${PORT}
    -dev Vulkan0 -ngl 99 -fa on -ctk q8_0 -ctv q8_0
    -t $CORES -Cr 0-$((CORES - 1)) --cpu-strict 1 --jinja
models:
  "qwen3.6-35b-a3b":
    name: "Qwen3.6 35B-A3B (MoE, Q4_K_M) - default"
    ttl: 0
    cmd: |
      \${llama}
      -m $M35 --alias qwen3.6-35b-a3b
      -ncmoe 20 -c 65536 -np 2 --kv-unified -b 2048 -ub 1024 --poll 100
  "qwen3-14b":
    name: "Qwen3 14B (dense, Q4_K_M) - spare"
    ttl: 600
    cmd: |
      \${llama}
      -m $M14 --alias qwen3-14b
      -c 40960 -np 1 -b 2048 -ub 512
routing:
  router:
    use: group
    settings:
      groups:
        gpu:
          swap: true
          exclusive: true
          members:
            - "qwen3.6-35b-a3b"
            - "qwen3-14b"
hooks:
  on_startup:
    preload:
      - "qwen3.6-35b-a3b"
EOF
(set -a; . /etc/llama-swap/env; set +a; /usr/local/bin/llama-swap -config /etc/llama-swap/config.yaml -validate)

# Before the server starts: the GPU's runtime power management off (with it on auto the card drops its VRAM
# between requests: slow, and it hangs the load) and the CPU governor on performance.
put 0755 /usr/local/sbin/gpu-serve-prep <<'EOF'
#!/bin/sh
# Run by llama-swap.service before it starts (ExecStartPre=+): every AMD GPU stays powered while serving.
for d in /sys/bus/pci/devices/*; do
    [ "$(cat "$d/vendor")" = 0x1002 ] || continue
    case "$(cat "$d/class")" in 0x03*) echo on > "$d/power/control";; esac
done
for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do echo performance > "$f"; done
exit 0
EOF

put 0644 /etc/systemd/system/llama-swap.service <<EOF
[Unit]
Description=llama-swap: model switching on the 5950X (qwen3.6-35b-a3b default, qwen3-14b spare), $LISTEN
Wants=network-online.target
After=network-online.target gpu-power-cap.service
Requires=gpu-power-cap.service

[Service]
User=llama
Group=llama
EnvironmentFile=/etc/llama-swap/env
ExecStartPre=+/usr/local/sbin/gpu-serve-prep
ExecStart=/usr/local/bin/llama-swap -config /etc/llama-swap/config.yaml -listen $LISTEN
Restart=on-failure
RestartSec=10
LimitMEMLOCK=infinity
TimeoutStopSec=60

[Install]
WantedBy=multi-user.target
EOF

# Back to the default: llama-swap unloads the 14B after 10 minutes idle but loads nothing by itself. This loop
# asks for the default model whenever nothing is loaded or loading for 40 s in a row (also after a crash).
# Switch it off for a while (e.g. to free the GPU by hand): touch /etc/llama-swap/no-warm
put 0755 /usr/local/sbin/llama-swap-warm <<'EOF'
#!/usr/bin/python3
import json, os, sys, time, urllib.request
BASE = os.environ.get("BASE", "http://10.10.10.100:8080")
DEFAULT = "qwen3.6-35b-a3b"
KEY = open("/etc/llama-swap/api-key").read().strip()
H = {"Authorization": "Bearer " + KEY}
def get(path, timeout=5):
    return urllib.request.urlopen(urllib.request.Request(BASE + path, headers=H), timeout=timeout).read()
idle = 0
while True:
    time.sleep(20)
    try:
        if os.path.exists("/etc/llama-swap/no-warm"):
            idle = 0; continue
        running = json.loads(get("/running")).get("running", [])
        idle = idle + 1 if not running else 0
        if idle >= 2:
            print("nothing loaded: loading", DEFAULT, flush=True)
            get("/upstream/%s/health" % DEFAULT, timeout=400)   # a request for the model loads it
            idle = 0
    except Exception as e:
        print("warm check failed:", e, file=sys.stderr, flush=True)
        idle = 0
EOF
put 0644 /etc/systemd/system/llama-swap-warm.service <<EOF
[Unit]
Description=Load the default model (qwen3.6-35b-a3b) again when llama-swap has nothing loaded
After=llama-swap.service
Requires=llama-swap.service

[Service]
ExecStart=/usr/local/sbin/llama-swap-warm
Restart=always
RestartSec=20

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now gpu-power-cap.service > /dev/null
systemctl enable llama-swap.service llama-swap-warm.service > /dev/null
if [ $CHANGED = 1 ] || ! systemctl is-active -q llama-swap.service; then
    systemctl restart llama-swap.service
    systemctl restart llama-swap-warm.service
fi

# Watchdog: reboot only on a genuine GPU hang under llama-swap (15 min down window, hang
# evidence required). Installed after the restart check so a watchdog-only change does not
# reload the model. Source: compute/gpu-hang-reboot-llama-swap beside this script.
if [ -f "$HERE/gpu-hang-reboot-llama-swap" ]; then
    put 0755 /usr/local/sbin/gpu-hang-reboot < "$HERE/gpu-hang-reboot-llama-swap"
elif [ ! -x /usr/local/sbin/gpu-hang-reboot ]; then
    echo "Missing /usr/local/sbin/gpu-hang-reboot: copy compute/gpu-hang-reboot-llama-swap beside this script"
    exit 1
fi
put 0644 /etc/systemd/system/gpu-hang-reboot.service <<'EOF'
[Unit]
Description=Reboot if the 6750 XT has hung under llama-swap (see /usr/local/sbin/gpu-hang-reboot)

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/gpu-hang-reboot
EOF
put 0644 /etc/systemd/system/gpu-hang-reboot.timer <<'EOF'
[Unit]
Description=Check every minute for a GPU hang that took llama-swap down

[Timer]
OnBootSec=5min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF
# Stale state from the old llama-server.service watchdog must not count as 15 min down.
rm -f /run/gpu-hang-reboot/down-since /run/gpu-hang-reboot/logged-nogpu /run/gpu-hang-reboot/logged-gap
rm -f /run/gpu-hang-reboot.down-since
install -d -m 0755 /run/gpu-hang-reboot /var/lib/gpu-hang-reboot
systemctl daemon-reload
systemctl enable --now gpu-hang-reboot.timer > /dev/null

echo "[llama-swap] done: $LISTEN (key: /etc/llama-swap/api-key). The default model takes ~20-60 s to load; check: systemctl status llama-swap"
