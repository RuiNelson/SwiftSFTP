#!/usr/bin/env bash
set -euo pipefail

for name in swiftsftp-testserver swiftsftp-testserver-dropbear; do
  if docker ps -a --format '{{.Names}}' | grep -qx "$name"; then
    docker rm -f "$name" >/dev/null
    echo "Stopped and removed test server container (${name})."
  else
    echo "Test server container is not present (${name})."
  fi
done
