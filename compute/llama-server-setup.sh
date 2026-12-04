#!/bin/bash
# The model server of the local agents and the watchlist: llama.cpp's llama-server with the production
# Qwen3.8-Flash, on a compute machine (compute-machine-01, 10.10.10.81, since 2026-12-02).
#
# A complete, repeatable build: it takes a fresh MAAS deploy of Ubuntu 24.04 on the Threadripper box (Radeon VII)
# to the state compute-machine-01 had on 2026-12-03. What it covers and what it cannot: compute/README.md.
# The compute machines are not MAAS roles (never deploy-role or update-role them): copy this script there
# and run it by hand, as root. Safe to run again: the key, the model and the saved slots are kept, and a
# service is restarted only when its files changed.
#
#   scp compute/llama-server-setup.sh ubuntu@10.10.10.81:
#   scp ~/.local/share/maas-roles/llama-api-key ubuntu@10.10.10.81:/tmp/llama-api-key     # not in git
#   ssh ubuntu@10.10.10.81 sudo bash llama-server-setup.sh --api-key-file /tmp/llama-api-key
#
# Options (all optional):
#   --api-key-file FILE   install the API key from FILE (only if /etc/llama-server/api-key is empty)
#   --replace-key         with --api-key-file: overwrite a key that is already installed
#   --generate-key        no key file and no key yet: make a new random key (then the clients need it)
#   --model-src SRC       copy the model from SRC instead of the NAS: a directory holding
#                         Qwen3.8-Flash-Next-UD-IQ4_XS/UD-IQ4_XS/*.gguf, or host:/dir for rsync over ssh
#   --verify-model        check the SHA-256 of the model files even if they are already there
#   --skip-model          do not touch the model (it must be in place already)
#   --dry-run             change nothing: write the files this would install under $DRY_ROOT (default: a new
#                         /tmp directory) and print the other steps; does not need root
#   -h, --help            this text
# Without a key the server stays down until /etc/llama-server/api-key holds one (the clients have it in
# qwen.env and /etc/watchlist/watchlist.env).
#
# What the clients rely on (battle-bots-poker and cad CLAUDE.md, decisions D-43): one 131,072-token pool
# shared by up to 4 sessions (-c 131072 -np 4 --kv-unified), idle sessions kept in the pool
# (--no-cache-idle-slots), slot states saved in /srv/kv-cache (the prefix templates), model name
# qwen3.8-flash. Don't change these without telling Nick; after a change of llama.cpp, the model or -ctk/-ctv,
# rebuild the prefix templates (scripts/prefix_template.py build in each project).
set -euo pipefail

# ---- What is installed (change a version here, nowhere else) ----------------------------------------------
LLAMA_CPP_REF=78a8ae14be559b45f5f13ddee82c188b683d5d8d   # b11868, the build the agents' metrics were taken with
MODEL_NAME=Qwen3.8-Flash-Next-UD-IQ4_XS
MODEL_SUBDIR=$MODEL_NAME/UD-IQ4_XS
MODELS_DIR=/srv/models
MODEL=$MODELS_DIR/$MODEL_SUBDIR/$MODEL_NAME-00001-of-00003.gguf
# The model files: name, size in bytes, SHA-256 (the Hugging Face file hashes, kept in the NAS copy's
# .cache/huggingface/download/UD-IQ4_XS/*.metadata). The 88 GB copy is checked against both.
MODEL_FILES=(
    "$MODEL_NAME-00001-of-00003.gguf 10946624 5ce89370720f8bf90890f439361282104c1aa1482d4013bb9a50923e758e71a4"
    "$MODEL_NAME-00002-of-00003.gguf 49835229856 577a38a2392b40ca2193cea502e1d92f60b8cd370675d308e0ec21885d9daaa7"
    "$MODEL_NAME-00003-of-00003.gguf 43836407744 d4634e6d84f0ebb0940be15c90d3790bf6464e3dea3a1cddc567dc0e83ad8833"
)
# The lab LAN address of the NAS (the VMs and the compute machines have no other route to it). The export
# is mounted read-only, for the copy only.
MODEL_NFS=10.10.10.5:/mnt/network-archive-18TB/ai-models
MODEL_MOUNT=/mnt/ai-models
GPU_CAP_W=200          # owner, 2026-12-01 and 12-03: every GPU always runs at 200 W (the Radeon VII hangs at 250 W)
# The GPUs by PCI slot (lspci -D | grep -i vga), each capped at GPU_CAP_W, clamped to the card's own limits (the RX 6750 XT's
# firmware maximum is 200 W). A card that is not listed gets GPU_CAP_W too; the slots are the explicit record.
GPU_SLOTS=(0000:23:00.0 0000:4b:00.0)      # 23:00.0 Radeon VII (1002:66af), 4b:00.0 RX 6750 XT (1002:73df), since 2026-12-03
# llama-server sees only this GPU (the Radeon VII), chosen by PCI vendor:device ID through Mesa: the Vulkan index and the
# DRM card number of the two cards change between boots. The 6750 XT is not used by the model (12 GB; no spare for it).
VK_DEVICE=1002:66af
# -lm none pins the CPU-side weights (tens of GiB) in GPU-visible memory, whose limit is half the RAM. It worked with 125 GiB RAM
# and failed with 94 GiB (amdgpu: Not enough memory for command submission): only used from this much RAM on.
LM_NONE_MIN_KB=125000000
PROXY=http://10.10.10.2:8000    # the lab has no internet but this proxy (MAAS); apt gets it from curtin
SRC=/opt/llama.cpp
TIMEZONE=America/Denver
PACKAGES=(build-essential cmake ninja-build git curl rsync nfs-common libvulkan-dev spirv-headers glslc
          glslang-tools mesa-vulkan-drivers vulkan-tools lm-sensors numactl hwloc pciutils)

# ---- Options ----------------------------------------------------------------------------------------------
API_KEY_FILE=""
REPLACE_KEY=0
GENERATE_KEY=0
MODEL_SRC=""
VERIFY_MODEL=0
SKIP_MODEL=0
DRY=0
DRY_ROOT=${DRY_ROOT:-}

usage() { sed -n '2,/^# What the clients rely on/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
die() { echo "[llama-server] ERROR: $*" >&2; exit 1; }
say() { echo "[llama-server] $*"; }

while [ $# -gt 0 ]; do
    case $1 in
        --api-key-file) [ $# -ge 2 ] || die "--api-key-file needs a file"; API_KEY_FILE=$2; shift ;;
        --replace-key) REPLACE_KEY=1 ;;
        --generate-key) GENERATE_KEY=1 ;;
        --model-src) [ $# -ge 2 ] || die "--model-src needs a source"; MODEL_SRC=$2; shift ;;
        --verify-model) VERIFY_MODEL=1 ;;
        --skip-model) SKIP_MODEL=1 ;;
        --dry-run) DRY=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option: $1 (see --help)" ;;
    esac
    shift
done
if [ "$REPLACE_KEY" = 1 ] && [ -z "$API_KEY_FILE" ]; then die "--replace-key needs --api-key-file"; fi
if [ -n "$API_KEY_FILE" ] && [ "$GENERATE_KEY" = 1 ]; then die "--api-key-file and --generate-key exclude each other"; fi

if [ "$DRY" = 1 ]; then
    [ -n "$DRY_ROOT" ] || DRY_ROOT=$(mktemp -d /tmp/llama-server-setup-dry.XXXXXX)
    say "DRY RUN: nothing is changed; the files that would be installed are written under $DRY_ROOT"
else
    DRY_ROOT=""
    [ "$(id -u)" = 0 ] || die "run as root: sudo bash $0"
fi

# run COMMAND...: do it, or in a dry run only print it
run() { if [ "$DRY" = 1 ]; then echo "  + $*"; else "$@"; fi; }

# put MODE OWNER FILE < content: install FILE (under $DRY_ROOT in a dry run), only if it differs.
# PUT_CHANGED says whether it did; LLAMA_CHANGED is set by hand when something llama-server runs on changed.
PUT_CHANGED=0
LLAMA_CHANGED=0
put() {
    local mode=$1 owner=$2 file=$3 dest tmp
    dest=$DRY_ROOT$file
    tmp=$(mktemp)
    cat > "$tmp"
    PUT_CHANGED=0
    if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
        say "unchanged: $file"
    else
        mkdir -p "$(dirname "$dest")"
        install -m "$mode" "$tmp" "$dest"
        if [ "$DRY" = 0 ]; then chown "$owner" "$dest"; fi
        PUT_CHANGED=1
        say "wrote: $file"
    fi
    rm -f "$tmp"
}

# The CPU topology: lscpu -p=CPU,CORE,SOCKET (LSCPU_FILE holds a saved copy of it, for tests)
lscpu_p() { if [ -n "${LSCPU_FILE:-}" ]; then cat "$LSCPU_FILE"; else lscpu -p=CPU,CORE,SOCKET; fi; }
CORES=$(lscpu_p | awk -F, '!/^#/ {print $2 "," $3}' | sort -u | wc -l)
say "start: llama.cpp ${LLAMA_CPP_REF:0:9}, $CORES cores"

export DEBIAN_FRONTEND=noninteractive

# ---- Checks before anything is changed --------------------------------------------------------------------
if [ "$DRY" = 0 ]; then
    # Never start the model uncapped: without the cap the Radeon VII hangs.
    compgen -G '/sys/class/drm/card*/device/hwmon/hwmon*/power1_cap' > /dev/null \
        || die "no amdgpu power cap in /sys/class/drm (is the Radeon VII fitted and the amdgpu driver loaded? lspci | grep -i vega)"
    if [ "$SKIP_MODEL" = 0 ]; then
        avail=$(df --output=avail -B1 / | tail -1 | tr -d ' ')
        [ "$avail" -ge 100000000000 ] || [ -s "$MODEL" ] || die "less than 100 GB free on / for the model"
    fi
fi
if [ -n "$API_KEY_FILE" ] && [ ! -s "$API_KEY_FILE" ]; then die "key file $API_KEY_FILE is missing or empty"; fi

# ---- Packages, time zone ----------------------------------------------------------------------------------
run apt-get install -y -qq "${PACKAGES[@]}"
if [ "$DRY" = 1 ] || [ "$(timedatectl show -p Timezone --value)" != "$TIMEZONE" ]; then
    run timedatectl set-timezone "$TIMEZONE"
fi

# ---- The GPU power cap, the CPU governor -------------------------------------------------------------------
# The GPU power caps, set at every boot before the server starts: one cap per card, by PCI slot, clamped to the card's
# limits and logged (journalctl -u gpu-power-cap).
put 0755 root:root /usr/local/sbin/gpu-power-cap <<'EOF'
#!/bin/sh
# Cap the power of every AMD GPU, one card at a time, by its PCI slot (the DRM card number and the Vulkan
# index change between boots, the slot does not). Run at boot by gpu-power-cap.service, before llama-server.
#   gpu-power-cap [--default WATTS] [SLOT=WATTS ...]      e.g. gpu-power-cap --default 200 0000:23:00.0=200
# A card that is not listed gets the default. The value is clamped to the card's own limits
# (power1_cap_min / power1_cap_max in its hwmon: the RX 6750 XT cannot go above 200 W, the Radeon VII to 250 W),
# written, read back, and logged (journalctl -u gpu-power-cap). Exit 1 if a card did not take its cap or no card
# was capped at all: llama-server must never start on an uncapped Radeon VII (it hangs at 250 W).
# Testing only: PCI_DIR (default /sys/bus/pci/devices) and WAIT (seconds to wait for listed cards, default 60).
set -u
PCI_DIR=${PCI_DIR:-/sys/bus/pci/devices}
WAIT=${WAIT:-60}
DEFAULT_W=200
SLOTS=""

while [ $# -gt 0 ]; do
  case $1 in
    --default) DEFAULT_W=$2; shift ;;
    *=*) SLOTS="$SLOTS $1" ;;
    *) echo "gpu-power-cap: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

# is_gpu DIR: an AMD (1002) display-class PCI device
is_gpu() {
  [ "$(cat "$1/vendor" 2>/dev/null)" = 0x1002 ] || return 1
  case $(cat "$1/class" 2>/dev/null) in 0x03*) return 0 ;; esac
  return 1
}
# capfile SLOT: the power1_cap file of that card ("" while its driver has not created it yet)
capfile() {
  for f in "$PCI_DIR/$1"/hwmon/hwmon*/power1_cap; do [ -f "$f" ] && { echo "$f"; return; }; done
  echo ""
}

# The listed cards may be probed a little after this unit starts: wait for them.
i=0
while [ "$i" -lt "$WAIT" ]; do
  missing=0
  for s in $SLOTS; do
    [ -d "$PCI_DIR/${s%%=*}" ] && [ -z "$(capfile "${s%%=*}")" ] && missing=1
  done
  [ "$missing" = 0 ] && break
  sleep 1; i=$((i + 1))
done

rc=0
capped=0
for slot in $SLOTS; do
  [ -d "$PCI_DIR/${slot%%=*}" ] || echo "gpu-power-cap: ${slot%%=*} is listed but not in this machine: skipped"
done
for dir in "$PCI_DIR"/*; do
  is_gpu "$dir" || continue
  slot=$(basename "$dir")
  watts=$DEFAULT_W
  for s in $SLOTS; do [ "${s%%=*}" = "$slot" ] && watts=${s#*=}; done
  id="$(cat "$dir/vendor" | sed 's/0x//'):$(cat "$dir/device" | sed 's/0x//')"
  f=$(capfile "$slot")
  if [ -z "$f" ]; then
    echo "gpu-power-cap: $slot ($id): no power1_cap (driver not loaded?): NOT capped"
    rc=1; continue
  fi
  hw=$(dirname "$f")
  min=$(cat "$hw/power1_cap_min" 2>/dev/null || echo 0)
  max=$(cat "$hw/power1_cap_max" 2>/dev/null || echo 0)
  before=$(cat "$f")
  want=$((watts * 1000000))
  note=""
  if [ "$want" -lt "$min" ]; then want=$min; note=" (clamped up to the card's minimum)"; fi
  if [ "$max" -gt 0 ] && [ "$want" -gt "$max" ]; then want=$max; note=" (clamped down to the card's maximum)"; fi
  if ! echo "$want" > "$f" 2>/dev/null; then
    echo "gpu-power-cap: $slot ($id): writing $f FAILED, still $((before / 1000000)) W"
    rc=1; continue
  fi
  after=$(cat "$f")
  if [ "$after" = "$want" ]; then
    echo "gpu-power-cap: $slot ($id): asked $watts W, cap was $((before / 1000000)) W, now $((after / 1000000)) W$note [limits $((min / 1000000))-$((max / 1000000)) W]"
    capped=$((capped + 1))
  else
    echo "gpu-power-cap: $slot ($id): wrote $((want / 1000000)) W but it reads $((after / 1000000)) W: NOT capped"
    rc=1
  fi
done
if [ "$capped" = 0 ]; then echo "gpu-power-cap: no AMD GPU capped"; rc=1; fi
exit $rc
EOF
GPU_CAPS=""
for slot in "${GPU_SLOTS[@]}"; do GPU_CAPS="$GPU_CAPS $slot=$GPU_CAP_W"; done
put 0644 root:root /etc/systemd/system/gpu-power-cap.service <<EOF
[Unit]
Description=Cap every GPU at $GPU_CAP_W W, card by card by PCI slot (owner 2026-12-03: the Radeon VII hangs at 250 W and its hot spot passes 120 C; the RX 6750 XT's firmware maximum is 200 W)
After=systemd-modules-load.service systemd-udevd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/gpu-power-cap --default $GPU_CAP_W$GPU_CAPS

[Install]
WantedBy=multi-user.target
EOF

# The CPU at full clock (2026-12-03: generation +2-3% over schedutil; the cores still idle in C-states).
put 0644 root:root /etc/systemd/system/cpu-performance.service <<EOF
[Unit]
Description=CPU frequency governor performance (llama-server generation speed)
After=systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c "for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do echo performance > \$f; done"

[Install]
WantedBy=multi-user.target
EOF

# ---- The hardware watchdog and the GPU-hang reboot (installed on compute-machine-01 on 2026-12-02) ---------
# systemd pets the AMD chipset watchdog (sp5100_tco; Ubuntu deny-lists the module, so a unit loads it): a hung
# kernel is reset after 60 s, a shutdown stuck for 10 min is forced.
WATCHDOG=0
if [ "$DRY" = 1 ] || modinfo sp5100_tco > /dev/null 2>&1; then
    WATCHDOG=1
    put 0644 root:root /etc/systemd/system/sp5100-tco-load.service <<'EOF'
[Unit]
Description=Load the sp5100_tco hardware watchdog (Ubuntu deny-lists it, so systemd-modules-load will not)
DefaultDependencies=no
Before=sysinit.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/modprobe sp5100_tco

[Install]
WantedBy=sysinit.target
EOF
    put 0644 root:root /etc/systemd/system.conf.d/watchdog.conf <<'EOF'
# systemd pets the sp5100_tco hardware watchdog (loaded by sp5100-tco-load.service). A hung kernel is
# reset after 60 s; a shutdown stuck longer than 10 min is forced. Installed 2026-12-02 (compute-machine-01).
[Manager]
RuntimeWatchdogSec=60s
RebootWatchdogSec=10min
EOF
    WATCHDOG_CONF_CHANGED=$PUT_CHANGED
else
    say "WARNING: no sp5100_tco module on this kernel: the hardware watchdog is not set up"
    WATCHDOG_CONF_CHANGED=0
fi

# A hung Radeon VII leaves llama-server an unkillable zombie; the timer below reboots the machine then.
put 0755 root:root /usr/local/sbin/gpu-hang-reboot <<'EOF'
#!/bin/sh
# Reboot when llama-server's GPU has hung. Run every minute by gpu-hang-reboot.timer.
#
# A hung Radeon VII (amdgpu_job_timedout) leaves llama-server an unkillable zombie: port 8080 is down
# but the unit stays "active". This reboots by sysrq when all of these hold:
#   /health has failed for 15 min; llama-server.service is active (a planned stop is not a hang);
#   the kernel log of this boot has amdgpu_job_timedout, or a llama-server thread is in D state;
#   uptime is at least 30 min; no reboot by this script in the last 6 h.
# A warm reset may not clear a hung Vega 20 (on compute-machine-00 it stuck in POST): then only a power
# cycle helps. Log: /var/log/gpu-hang-reboot.log. Installed 2026-12-02 on compute-machine-01.
# Testing only: DRY_RUN=1 prints instead of rebooting; HEALTH_URL, HANG_PATTERN, STATE_DIR override.
set -u
HEALTH_URL=${HEALTH_URL:-http://127.0.0.1:8080/health}
HANG_PATTERN=${HANG_PATTERN:-amdgpu_job_timedout}
DOWN=${STATE_DIR:-/run}/gpu-hang-reboot.down-since    # tmpfs: cleared at boot
LAST=${STATE_DIR:-/var/lib}/gpu-hang-reboot.last      # survives reboots
LOG=${STATE_DIR:-/var/log}/gpu-hang-reboot.log
now=$(date +%s)

if curl -sf -m 20 -o /dev/null "$HEALTH_URL"; then
  rm -f "$DOWN"
  exit 0
fi
[ -s "$DOWN" ] || echo "$now" > "$DOWN"
down=$(( now - $(cat "$DOWN") ))
[ "$down" -ge 900 ] || exit 0
[ "$(systemctl is-active llama-server)" = active ] || exit 0
[ "$(cut -d. -f1 /proc/uptime)" -ge 1800 ] || exit 0
if [ -s "$LAST" ] && [ $(( now - $(cat "$LAST") )) -lt 21600 ]; then exit 0; fi

why=""
if journalctl -k -b -q --no-pager | grep -q "$HANG_PATTERN"; then
  why="$HANG_PATTERN in the kernel log"
elif ps -L -C llama-server -o stat= | grep -q '^D'; then
  why="a llama-server thread is in D state"
fi
[ -n "$why" ] || exit 0

msg="$(date -Is) /health down ${down}s, unit active, $why: sysrq reboot"
if [ -n "${DRY_RUN:-}" ]; then echo "DRY RUN: $msg"; exit 0; fi
echo "$now" > "$LAST"
echo "$msg" >> "$LOG"
sync
echo 1 > /proc/sys/kernel/sysrq
echo s > /proc/sysrq-trigger; sleep 5
echo u > /proc/sysrq-trigger; sleep 2
echo b > /proc/sysrq-trigger
EOF
put 0644 root:root /etc/systemd/system/gpu-hang-reboot.service <<'EOF'
[Unit]
Description=Reboot if the GPU has hung and llama-server is down (see /usr/local/sbin/gpu-hang-reboot)

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/gpu-hang-reboot
EOF
put 0644 root:root /etc/systemd/system/gpu-hang-reboot.timer <<'EOF'
[Unit]
Description=Check every minute for a GPU hang that took llama-server down

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF

# ---- The service user and its directories ----------------------------------------------------------------
if [ "$DRY" = 1 ]; then
    echo "  + useradd --system --home /var/lib/llama --create-home --shell /usr/sbin/nologin llama   (if missing)"
else
    id llama > /dev/null 2>&1 || useradd --system --home /var/lib/llama --create-home --shell /usr/sbin/nologin llama
fi
run usermod -aG render,video llama
run install -d -o llama -g llama -m 0750 /srv/kv-cache
run install -d -m 0755 "$MODELS_DIR"

# ---- The model, from the NAS ------------------------------------------------------------------------------
# model_present: every file there, with the right size.
model_present() {
    local line name size sum
    for line in "${MODEL_FILES[@]}"; do
        read -r name size sum <<< "$line"
        [ "$(stat -c %s "$MODELS_DIR/$MODEL_SUBDIR/$name" 2>/dev/null || echo -1)" = "$size" ] || return 1
    done
}
# model_verify: the SHA-256 of every file (about a minute for each 45 GB).
model_verify() {
    local line name size sum
    for line in "${MODEL_FILES[@]}"; do
        read -r name size sum <<< "$line"
        say "checking $name"
        echo "$sum  $MODELS_DIR/$MODEL_SUBDIR/$name" | sha256sum --check --quiet - || die "SHA-256 of $name differs from the expected one: delete it and run again"
    done
    say "model: SHA-256 of all ${#MODEL_FILES[@]} files is right"
}
copy_model() {
    local from mounted=0
    if [ -n "$MODEL_SRC" ]; then
        from=${MODEL_SRC%/}/$MODEL_SUBDIR/
    else
        run install -d "$MODEL_MOUNT"
        run mount -t nfs -o ro,vers=4 "$MODEL_NFS" "$MODEL_MOUNT"
        mounted=1
        from=$MODEL_MOUNT/$MODEL_SUBDIR/
    fi
    say "copying the model (88 GB) from $from"
    run install -d -m 0755 "$MODELS_DIR/$MODEL_SUBDIR"
    # --partial --inplace: an interrupted copy goes on where it stopped; the files are compared by size and time
    local rc=0
    run rsync -a --partial --inplace --info=progress2 --include='*.gguf' --exclude='*' "$from" "$MODELS_DIR/$MODEL_SUBDIR/" || rc=$?
    if [ "$mounted" = 1 ]; then run umount "$MODEL_MOUNT" || true; fi
    [ "$rc" = 0 ] || die "copying the model failed (rsync exit $rc); run again to continue"
}
if [ "$SKIP_MODEL" = 1 ]; then
    [ "$DRY" = 1 ] || [ -s "$MODEL" ] || die "--skip-model, but $MODEL is not there"
    say "model: skipped"
elif [ "$DRY" = 1 ]; then
    echo "  + copy the model if it is missing or its size is wrong: $MODEL_NFS (read-only NFS) -> $MODELS_DIR/$MODEL_SUBDIR, then check the SHA-256"
elif model_present; then
    say "model: present, sizes right"
    if [ "$VERIFY_MODEL" = 1 ]; then model_verify; fi
else
    copy_model
    model_present || die "the model files are not complete after the copy"
    model_verify
fi

# ---- llama.cpp at the pinned commit, Vulkan build of llama-server only -----------------------------------
# GGML_NATIVE=ON tunes the build to the CPU it is built on: build on the machine that runs it.
if [ "$DRY" = 1 ]; then
    echo "  + git clone/checkout https://github.com/ggml-org/llama.cpp ${LLAMA_CPP_REF:0:9} in $SRC (via $PROXY); cmake -G Ninja -DGGML_VULKAN=ON -DGGML_NATIVE=ON; ninja llama-server"
else
    BUILT_NEW=0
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
        BUILT_NEW=1
    fi
    [ "$BUILT_NEW" = 0 ] || LLAMA_CHANGED=1
    say "built: $("$SRC/build/bin/llama-server" --version 2>&1 | grep -m1 version)"
fi

# ---- The API key (never in git) --------------------------------------------------------------------------
KEY=/etc/llama-server/api-key
run install -d -o root -g llama -m 0750 /etc/llama-server
key_installed() { [ -s "$DRY_ROOT$KEY" ]; }
if [ -n "$API_KEY_FILE" ]; then
    if [ "$DRY" = 1 ]; then
        echo "  + install the key from $API_KEY_FILE as $KEY (root:llama 0640)"
    elif ! key_installed || [ "$REPLACE_KEY" = 1 ]; then
        install -o root -g llama -m 0640 "$API_KEY_FILE" "$KEY"
        LLAMA_CHANGED=1
        say "key: installed from $API_KEY_FILE (you can delete that copy now)"
    else
        say "key: already installed, kept (--replace-key overwrites it)"
    fi
elif key_installed; then
    say "key: already installed, kept"
elif [ "$GENERATE_KEY" = 1 ]; then
    if [ "$DRY" = 1 ]; then
        echo "  + generate a random 64-character key into $KEY (root:llama 0640)"
    else
        ( umask 077; od -An -N32 -tx1 /dev/urandom | tr -d ' \n' > "$KEY.new"; echo >> "$KEY.new" )
        install -o root -g llama -m 0640 "$KEY.new" "$KEY"
        rm -f "$KEY.new"
        LLAMA_CHANGED=1
        say "key: a NEW key was generated in $KEY. Every client must get it: sudo cat $KEY (qwen.env, /etc/watchlist/watchlist.env)"
    fi
else
    if [ "$DRY" = 1 ]; then
        echo "  + (no key file, no --generate-key: an empty $KEY would be made and the server stays down)"
    else
        install -o root -g llama -m 0640 /dev/null "$KEY"
        say "key: none given: the server stays down until $KEY holds one"
    fi
fi

# ---- The settings and the service -------------------------------------------------------------------------
# The production settings, as on compute-machine-00 (benchkit LLM_PROD_ARGS) with the same pool and slots,
# plus two tuned on compute-machine-01 on 2026-12-03 (replay of the agents' traffic at ~48k depth):
# - one worker thread pinned to each physical core (-Cr, --cpu-strict 1): unpinned, two of the 64 threads
#   sometimes share a core and every step waits for them (generation fell from 12.8 to 8.7 t/s at random);
# - the model loaded into RAM, not memory-mapped (-lm none): the CPU-side experts then sit in pinned
#   memory and reach the GPU faster, so prompts are 10-35% faster. Loading takes ~35 s instead of ~12 s.
#   Needs the RAM: with 94 GiB it fails, see LM_NONE_MIN_KB;
# - --poll 100: the workers spin a little longer between steps (a prompt beside a generation ~9% faster).
# Tried and rejected: -ub 2048/3072, GGML_OP_OFFLOAD_MIN_BATCH, --no-host (each put the server in the
# slow state above), --no-op-offload (slower from ~1,400 prompt tokens up), CPU-only, other -t values.
# Pinning assumes CPUs 0..CORES-1 are one thread of each core (Linux numbers SMT siblings after them).
PIN=""
FIRST_THREADS=$(lscpu_p | awk -F, '!/^#/ {print $1 " " $2}' | sort -k2,2n -k1,1n | awk '!s[$2]++ {print $1}' | sort -n | tr '\n' ' ')
if [ "$FIRST_THREADS" = "$(seq -s ' ' 0 $((CORES - 1))) " ]; then
    PIN="-Cr 0-$((CORES - 1)) --cpu-strict 1"
else
    say "WARNING: the CPU numbering is not 'one thread of each core first': the threads are not pinned"
fi
# -lm none only with enough RAM (see LM_NONE_MIN_KB). Without it the model is memory-mapped: prompts 10-35% slower, it loads.
MEMTOTAL_KB=${MEMTOTAL_KB:-$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)}
EXTRA=""
LM_NOTE=""
if [ -n "$PIN" ]; then EXTRA=" $PIN"; fi
if [ "$MEMTOTAL_KB" -ge "$LM_NONE_MIN_KB" ]; then
    EXTRA="$EXTRA -lm none"
else
    LM_NOTE="# No -lm none here: this machine has $((MEMTOTAL_KB / 1048576)) GiB RAM, and -lm none pins the CPU-side weights (tens of GiB) in GPU-visible memory,
# whose limit is half the RAM (amdgpu: Not enough memory for command submission). It needs ~120 GiB RAM or amdgpu.gttsize (compute/README.md).
"
    say "WARNING: $((MEMTOTAL_KB / 1048576)) GiB RAM: no -lm none (prompts ~10-35% slower); the model is memory-mapped"
fi
put 0644 root:root /etc/llama-server/llama-server.env <<EOF
# Settings of llama-server. After a change: sudo systemctl restart llama-server
${LM_NOTE}LLAMA_ARGS=-m $MODEL --alias qwen3.8-flash --host 0.0.0.0 --port 8080 --api-key-file /etc/llama-server/api-key -c 131072 -np 4 --kv-unified --no-cache-idle-slots --slot-save-path /srv/kv-cache -ngl 99 -ncmoe 44 -fa on -b 4096 -ub 4096 -ctk q8_0 -ctv q8_0 -t $CORES$EXTRA --poll 100
# llama-server sees only the Radeon VII (PCI $VK_DEVICE), whatever the Vulkan index or DRM card number of the two GPUs is this boot.
MESA_VK_DEVICE_SELECT=$VK_DEVICE!
EOF
if [ "$PUT_CHANGED" = 1 ]; then LLAMA_CHANGED=1; fi

put 0644 root:root /etc/systemd/system/llama-server.service <<EOF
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
if [ "$PUT_CHANGED" = 1 ]; then LLAMA_CHANGED=1; fi

# ---- Start everything --------------------------------------------------------------------------------------
run systemctl daemon-reload
if [ "$WATCHDOG" = 1 ]; then
    run systemctl enable --now sp5100-tco-load.service
    if [ "$WATCHDOG_CONF_CHANGED" = 1 ]; then run systemctl daemon-reexec; fi
fi
run systemctl enable --now gpu-power-cap.service cpu-performance.service gpu-hang-reboot.timer
run systemctl enable llama-server.service
if [ "$DRY" = 1 ]; then
    echo "  + systemctl restart llama-server   (if a key is installed and its files changed or it is not running)"
    say "dry run done: compare the files under $DRY_ROOT with the live ones"
elif [ -s "$KEY" ]; then
    if [ "$LLAMA_CHANGED" = 1 ] || ! systemctl is-active --quiet llama-server; then
        systemctl restart llama-server
        say "started; loading the model takes a minute: journalctl -fu llama-server"
    else
        say "nothing changed; llama-server left running"
    fi
else
    say "put the key in $KEY, then: sudo systemctl start llama-server"
fi
say "done"
