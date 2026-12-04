# compute: the model server (compute-machine-01)

As of 2026-12-03. `llama-server-setup.sh` rebuilds the local AI server from a fresh MAAS deploy of Ubuntu 24.04:
llama.cpp (Vulkan) serving Qwen3.8-Flash to the agents and the watchlist on port 8080, on the Threadripper 3990X
with the Radeon VII. A compute machine is not a MAAS role (never `deploy-role`/`update-role` it); the script is
copied there and run by hand. It is safe to run again: it changes only what differs and restarts the server
only when its files changed.

## Rebuild a machine

1. Owner: deploy Ubuntu 24.04 to the machine in MAAS. A deploy erases the disk, and `deploy-role` needs the owner's word.
2. From the Claude Code VM (the API key lives there, outside git, e.g. `~/.local/share/maas-roles/llama-api-key`, mode 600):

        scp compute/llama-server-setup.sh ubuntu@10.10.10.81:
        scp ~/.local/share/maas-roles/llama-api-key ubuntu@10.10.10.81:/tmp/llama-api-key
        ssh ubuntu@10.10.10.81 sudo bash llama-server-setup.sh --api-key-file /tmp/llama-api-key

3. Wait: the model copy (88 GB) and the build (llama.cpp on 64 cores) take the most time. The server starts at
   the end; loading the model takes about 35 s: `journalctl -fu llama-server`. `curl localhost:8080/health`.
4. Delete `/tmp/llama-api-key` on the machine. The clients need no change if the key and the address are the same.
5. The agents' prefix templates are not kept (`/srv/kv-cache` is empty on a new machine): rebuild them with
   `scripts/prefix_template.py build` in each project (battle-bots-poker, cad). The first requests are slower until then.

Look first: `sudo bash llama-server-setup.sh --dry-run` changes nothing (no root needed): it writes the files it
would install under a temp directory and prints the other steps. Other options: `--generate-key` (a new random
key, then every client must get it), `--replace-key`, `--verify-model`, `--skip-model`, `--model-src`. `--help` lists them.

## What it sets up

| Item | What |
| --- | --- |
| Packages | build tools, cmake, ninja, git, curl, rsync, nfs-common, Vulkan (libvulkan-dev, glslc, glslang-tools, spirv-headers, mesa-vulkan-drivers, vulkan-tools), lm-sensors, numactl, hwloc, pciutils. Apt gets the lab proxy from MAAS (curtin). |
| Time zone | America/Denver |
| `gpu-power-cap.service`, `/usr/local/sbin/gpu-power-cap` | every GPU at 200 W at every boot, before the server, one cap per card by PCI slot (Radeon VII 23:00.0, RX 6750 XT 4b:00.0), clamped to the card's own limits (6750 XT: 188-200 W, Radeon VII: up to 250 W), read back and logged (`journalctl -u gpu-power-cap`). The Radeon VII hangs at 250 W. The script refuses to start without an amdgpu power cap. |
| `cpu-performance.service` | CPU governor `performance` at every boot |
| `sp5100-tco-load.service`, `system.conf.d/watchdog.conf` | the AMD hardware watchdog: a hung kernel is reset after 60 s, a stuck shutdown after 10 min |
| `gpu-hang-reboot.timer` + `/usr/local/sbin/gpu-hang-reboot` | every minute: if `/health` has been down for 15 min, the unit is active and the kernel log shows `amdgpu_job_timedout` (or a thread is in D state), reboot by sysrq (at most once per 6 h). Log: `/var/log/gpu-hang-reboot.log` |
| User `llama` | system user in `render` and `video`; `/srv/kv-cache` (saved slot states) |
| Model | `Qwen3.8-Flash-Next-UD-IQ4_XS` (3 GGUF files, 88 GB) copied by rsync from the NAS NFS export `10.10.10.5:/mnt/network-archive-18TB/ai-models` (mounted read-only for the copy, unmounted after) to `/srv/models`. Sizes and SHA-256 are checked against the values in the script. |
| llama.cpp | `/opt/llama.cpp` at commit 78a8ae14b (b11868), `cmake -G Ninja -DGGML_VULKAN=ON -DGGML_NATIVE=ON`, only the `llama-server` target; git and the proxy as in the lab (`http://10.10.10.2:8000`) |
| API key | `/etc/llama-server/api-key` (root:llama 0640): installed from `--api-key-file`, or generated with `--generate-key`; an existing key is kept. Without one the server stays down. The key is never in git or in the script's output. |
| `/etc/llama-server/llama-server.env`, `llama-server.service` | the production settings (pool, slots, `-ncmoe 44`, `-ctk/-ctv q8_0`, core pinning `-Cr 0-63 --cpu-strict 1`, `--poll 100`, and `-lm none` only with enough RAM, see below); `MESA_VK_DEVICE_SELECT=1002:66af!` makes the Radeon VII the only GPU llama-server sees; the reasons are in the script |

## Two GPUs, 94 GiB RAM (2026-12-03)

The owner added a Radeon RX 6750 XT (12 GB, 4b:00.0) next to the Radeon VII and the RAM is now 3 x 32 GB at 2666 MHz (94 GiB).

- **Which GPU**: with two cards llama.cpp uses both by default, and the Vulkan index and the DRM card number change between boots
  (`GGML_VK_VISIBLE_DEVICES` and `--device` take that index). The env file therefore sets `MESA_VK_DEVICE_SELECT=1002:66af!`: Mesa
  then shows the program only the card with that PCI vendor:device ID, so the Vulkan device 0 is always the Radeon VII. The 6750 XT is idle (runtime-suspended).
- **`-lm none` and the RAM**: `-lm none` pins the CPU-side weights (tens of GiB) in GPU-visible memory, and the amdgpu limit for that is half the RAM.
  With 125 GiB RAM (limit 62 GiB) it worked; with 94 GiB (limit 47 GiB) the model load fails with `amdgpu: Not enough memory for
  command submission` and `device lost`. The script leaves `-lm none` out below `LM_NONE_MIN_KB` (125,000,000 kB; not tested in between):
  the model is then memory-mapped, it loads, and prompts are 10-35% slower. To get the speed back: more RAM, or raise the limit with the kernel
  parameter `amdgpu.gttsize=<MiB>` (e.g. 80000, untested; needs a reboot and a change of `/etc/default/grub`), then add `-lm none` back.

Checked on 2026-12-03 without touching compute-machine-01 (the file comparison was repeated after the two-GPU change): the ten files above (units, env, watchdog, scripts) the
script writes are byte for byte the ones on the machine (read-only copy compared in a dry run), the CPU
topology logic gives the same pinning, and the script passes `shellcheck`. It has not been run for real on a
new machine yet (apt, NFS mount, build, systemd are only read, not executed).

## ai.maas: one endpoint for all models, and the 5950X (2026-12-04)

Two more pieces, both set up by hand like the compute machines themselves (never `deploy-role` them). Both use
[llama-swap](https://github.com/mostlygeek/llama-swap) v278 (one pinned binary, SHA-256 checked in the scripts).

| Where | What |
| --- | --- |
| `compute-machine-00` (the 5950X, 10.10.10.100: Ryzen 9 5950X, 32 GB, RX 6750 XT 12 GB at 200 W) | `5950x-llama-swap-setup.sh`: llama-swap on `10.10.10.100:8080` runs ONE llama-server at a time and swaps by the request's `model`. `qwen3.6-35b-a3b` (MoE, 3B active, `-ncmoe 20`, 65,536 tokens in one pool for 2 requests) is loaded at start and never unloaded; `qwen3-14b` (dense, all on the GPU, 40,960 tokens) loads when asked for (about 5 s with the file cached) and is unloaded after 10 min idle, then `llama-swap-warm.service` (checks every 20 s) loads the 35B again. `touch /etc/llama-swap/no-warm` pauses that. Key: `/etc/llama-swap/api-key` (root 0600, made by the script, never in git). Before the server starts `gpu-serve-prep` sets the GPU's `power/control` to `on` (with `auto` the card evicts its VRAM) and the CPU governor to `performance`. The old 180B `llama-server.service` of this machine is moved to `/root/backup-llama-server-*` by the script (it must never start there). Copy `compute/gpu-power-cap` beside the script. |
| `lab-gateway` (10.10.10.2) | `ai-router-setup.sh`: llama-swap with no models of its own, only peers. `http://ai.maas:8080/v1` (or `http://10.10.10.2:8080/v1`) takes the OpenAI API, reads `model` and forwards (streaming too) to `qwen3.8-flash` on compute-machine-01 (10.10.10.81:8080) or to `qwen3.6-35b-a3b` / `qwen3-14b` on the 5950X, putting that backend's key in place of the client's. `/v1/models` lists all three (as `compute-machine-01/qwen3.8-flash`, ...; the plain names work in requests). One client key: `/etc/ai-router/client-key` (root 0600); the backend keys are copied into `/etc/ai-router/backend-*.key`. Service `ai-router`. The DNS name `ai.maas` is a MAAS DNS record (`maas lg dnsresources create fqdn=ai.maas ip_addresses=10.10.10.2`); MAAS owns ports 53, 80, 5240-5253 and 8000, so the router uses 8080. |

Tests: `ai-e2e-test.py` (`echo KEY | python3 ai-e2e-test.py http://ai.maas:8080 qwen3-14b qwen3.6-35b-a3b qwen3.8-flash`): model list, request without key
(401), a short completion of each model, streaming and not. The agents and the watchlist keep using compute-machine-01 directly
(http://10.10.10.81:8080/v1); they are not changed.
The `gpu-hang-reboot` timer of the 5950X is inert there (it watches `llama-server.service`, which is gone).

## What the script cannot capture

- **BIOS** (MSI TRX40 PRO 10G, AMI BIOS 1.81 of 2021-09-29). Settings can't be read from the OS. Known to be
  in effect: UEFI boot, Secure Boot off, SMT on, the GPU's 16 GB BAR is mapped (Above 4G Decoding / Resizable
  BAR on). The memory runs at 2666 MHz since 2026-12-03 (the owner turned it down from its rated speed to make the machine boot with 3 x 32 GB). Also set by hand and not recorded anywhere: PXE/network boot first for MAAS,
  CPU boost/PBO, fan curves, what happens after a power loss. Save a BIOS profile to USB and note them next time you are in the BIOS.
- **MAAS**: the address 10.10.10.81 and the DNS name belong to the machine's MAC in MAAS, not to the script;
  the SSH keys that may log in (`ubuntu`) come from the MAAS user's keys; MAAS cannot power this machine.
- **Versions float**: the Ubuntu kernel and Mesa (RADV 25.2.8) are whatever noble has on the day of the deploy
  (6.8.0-151 / 25.2.8 on 2026-12-03). llama.cpp and the model are pinned. A new Mesa can change speed or stability.
- **The GPU**: a Vega 20 that has hung may need a power cycle; there is no remote power. `GGML_NATIVE=ON` builds for the CPU
  it runs on, so a machine with another CPU gets its own build (slower first run, fine).
- **Not covered, deliberately**: the benchmark kit (`~/benchkit`, its own repository; `/srv/models/bench`, 27 GB of test models),
  raw tuning data (`~/llama-tune`, 1.1 GB; the four result notes are in `tuning-notes/`), `thermald`, and a firewall
  (none on the live machine; port 8080 is open to the whole lab and protected by the key only).
- **The NAS export** `ai-models` is read-write for all of 10.10.10.0/24 (no squash). The script mounts it read-only,
  but any lab machine could write to it. Tighten it on the NAS (read-only, or only the compute machines).
