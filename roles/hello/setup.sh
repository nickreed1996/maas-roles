#!/bin/bash
set -euo pipefail
echo "[hello] start"
echo "Deployed by MAAS role 'hello' on $(date)" > /etc/motd
echo "[hello] done"
