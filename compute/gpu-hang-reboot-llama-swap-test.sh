#!/bin/sh
# Dry-run tests for compute/gpu-hang-reboot-llama-swap. Never reboots, never writes sysrq.
# Usage (as root, on the 5950X or any box with the script and mocked inputs):
#   sudo sh compute/gpu-hang-reboot-llama-swap-test.sh [path-to-script]
set -eu
SCRIPT=${1:-$(dirname "$(readlink -f "$0")")/gpu-hang-reboot-llama-swap}
[ -x "$SCRIPT" ] || { echo "not executable: $SCRIPT"; exit 1; }
# Refuse to run unless dry-run cannot be turned off by accident: the harness always
# exports DRY_RUN=1 and the script is invoked with --dry-run.
export DRY_RUN=1
BASE=$(mktemp -d /tmp/gpu-hang-reboot-test.XXXXXX)
trap 'rm -rf "$BASE"' EXIT
pass=0
fail=0

run() {
  name=$1
  shift
  log=$BASE/run.log
  rm -f "$log"
  set +e
  "$@" >"$BASE/stdout" 2>"$BASE/stderr"
  rc=$?
  set -e
  if [ -f "$BASE/work/gpu-hang-reboot.log" ]; then cat "$BASE/work/gpu-hang-reboot.log" >"$log"; fi
  printf '%s\n' "--- $name rc=$rc ---"
  if [ "$rc" -ne 0 ]; then
    echo "FAIL $name: exit $rc (expected 0; dry-run must not fail)"
    fail=$((fail + 1))
    cat "$BASE/stderr" "$BASE/stdout" "$log" 2>/dev/null || true
    return
  fi
  pass=$((pass + 1))
}

assert_log_has() {
  name=$1
  pat=$2
  if [ ! -f "$BASE/work/gpu-hang-reboot.log" ] || ! grep -Eq "$pat" "$BASE/work/gpu-hang-reboot.log"; then
    echo "FAIL $name: log should match /$pat/"
    fail=$((fail + 1))
    pass=$((pass - 1))
    cat "$BASE/work/gpu-hang-reboot.log" 2>/dev/null || echo "(no log)"
  else
    echo "OK   $name: log matches /$pat/"
  fi
}

assert_log_empty_or_absent() {
  name=$1
  if [ -s "$BASE/work/gpu-hang-reboot.log" ]; then
    echo "FAIL $name: expected no log lines"
    fail=$((fail + 1))
    pass=$((pass - 1))
    cat "$BASE/work/gpu-hang-reboot.log"
  else
    echo "OK   $name: no reboot/log line"
  fi
}

common() {
  rm -rf "$BASE/work"
  mkdir -p "$BASE/work"
  # Environment for one run. Callers add extras.
  export STATE_DIR="$BASE/work"
  export UPTIME_MIN=0
  export GAP_H=0
  export HEALTH_TIMEOUT=2
  export NO_WARM="$BASE/no-warm-absent"
  unset HANG_FILE
}

# 1. Planned stop: UNIT is a definitely-inactive name. Even with a dead health URL,
#    pre-seeded down time, and a fake hang log, must not "would reboot".
common
export UNIT=gpu-hang-reboot-test-not-a-unit.service
export HEALTH_URL=http://127.0.0.1:1/health
export DOWN_MIN=0
export HANG_FILE=$BASE/hang.txt
printf '%s\n' 'amdgpu_job_timedout ring gfx timeout GPU reset' > "$HANG_FILE"
mkdir -p "$BASE/work/run" "$BASE/work/state"
echo 1 > "$BASE/work/run/down-since"
run "intentional-stop" env "$SCRIPT" --dry-run
assert_log_empty_or_absent "intentional-stop"

# 2. Healthy llama-swap (live /health) should clear state and not log a reboot.
#    Skip if llama-swap is not reachable (e.g. running the harness off-box).
common
if curl -sf -m 5 -o /dev/null http://10.10.10.100:8080/health; then
  export UNIT=llama-swap.service
  export HEALTH_URL=http://10.10.10.100:8080/health
  export DOWN_MIN=15
  mkdir -p "$BASE/work/run"
  echo 1 > "$BASE/work/run/down-since"
  run "healthy-live" env "$SCRIPT" --dry-run
  if [ -e "$BASE/work/run/down-since" ]; then
    echo "FAIL healthy-live: down-since should have been cleared"
    fail=$((fail + 1)); pass=$((pass - 1))
  else
    echo "OK   healthy-live: down-since cleared"
  fi
  assert_log_empty_or_absent "healthy-live"
else
  echo "SKIP healthy-live: 10.10.10.100:8080/health not reachable"
fi

# 3. Simulated health failure, 15 min already elapsed, no hang evidence: log, do not reboot.
common
export UNIT=llama-swap.service
# If llama-swap is not the active unit here, the script exits quietly. Force a running unit
# by using a unit that is active on this machine: -- we still want "service active".
# Use llama-swap when it is active; otherwise skip this and the next two.
if systemctl is-active --quiet llama-swap.service 2>/dev/null; then
  export UNIT=llama-swap.service
  export HEALTH_URL=http://127.0.0.1:1/health
  export DOWN_MIN=0
  # Seed a down-since 20 minutes ago so the window is clearly elapsed even if DOWN_MIN is raised.
  mkdir -p "$BASE/work/run" "$BASE/work/state"
  echo $(( $(date +%s) - 1200 )) > "$BASE/work/run/down-since"
  # Empty hang file: no evidence
  export HANG_FILE=$BASE/nohang.txt
  : > "$HANG_FILE"
  run "fail-no-hang" env "$SCRIPT" --dry-run
  assert_log_has "fail-no-hang" "no GPU hang seen: not rebooting"

  # 4. Simulated health failure + hang evidence: DRYRUN would reboot.
  common
  export UNIT=llama-swap.service
  export HEALTH_URL=http://127.0.0.1:1/health
  export DOWN_MIN=0
  mkdir -p "$BASE/work/run" "$BASE/work/state"
  echo $(( $(date +%s) - 1200 )) > "$BASE/work/run/down-since"
  export HANG_FILE=$BASE/hang.txt
  printf '%s\n' 'kernel: amdgpu_job_timedout: ring gfx_0.0.0 timeout' > "$HANG_FILE"
  run "fail-with-hang-dryrun" env "$SCRIPT" --dry-run
  assert_log_has "fail-with-hang-dryrun" "DRYRUN: GPU hang .* would reboot"

  # 5. 6-hour gap: last-reboot is recent, hang evidence present, must not would-reboot.
  common
  export UNIT=llama-swap.service
  export HEALTH_URL=http://127.0.0.1:1/health
  export DOWN_MIN=0
  export GAP_H=6
  mkdir -p "$BASE/work/run" "$BASE/work/state"
  echo $(( $(date +%s) - 1200 )) > "$BASE/work/run/down-since"
  date +%s > "$BASE/work/state/last-reboot"
  export HANG_FILE=$BASE/hang.txt
  printf '%s\n' 'kernel: amdgpu_job_timedout: ring gfx_0.0.0 timeout' > "$HANG_FILE"
  run "recent-reboot-gap" env "$SCRIPT" --dry-run
  assert_log_has "recent-reboot-gap" "last auto reboot was under 6 h ago: not rebooting"

  # 6. no-warm present, health of llama-swap OK: missing model is not a problem.
  #    (Covered by healthy-live when a model is loaded; here we only document that
  #    NO_WARM is honoured by pointing at a real file and a good HEALTH_URL.)
  common
  export UNIT=llama-swap.service
  export HEALTH_URL=http://10.10.10.100:8080/health
  export DOWN_MIN=0
  touch "$BASE/no-warm"
  export NO_WARM="$BASE/no-warm"
  run "no-warm-health-ok" env "$SCRIPT" --dry-run
  assert_log_empty_or_absent "no-warm-health-ok"
else
  echo "SKIP fail-no-hang / fail-with-hang-dryrun / gap / no-warm: llama-swap.service is not active"
fi

echo
echo "passed=$pass failed=$fail (workspace $BASE, cleaned on exit)"
[ "$fail" = 0 ]
