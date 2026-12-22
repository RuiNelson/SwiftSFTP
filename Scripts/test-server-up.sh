#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_SERVER="$ROOT/TestServer"

if [[ ! -d "$TEST_SERVER/KeyPairs" || ! -d "$TEST_SERVER/Fixtures" ]]; then
  echo "Missing TestServer/KeyPairs or TestServer/Fixtures." >&2
  echo "Run ./Scripts/generate-test-keys-and-fixtures.sh from the repository root first." >&2
  exit 1
fi

# Builds the image and starts its container, replacing any existing one. The image and the container share a name.
start_server() {
  local name="$1" dockerfile="$2"
  shift 2

  docker build -t "$name" -f "$dockerfile" "$TEST_SERVER"
  if docker ps -a --format '{{.Names}}' | grep -qx "$name"; then
    docker rm -f "$name" >/dev/null
  fi
  docker run -d --name "$name" "$@" "$name" >/dev/null
}

start_server swiftsftp-testserver "$TEST_SERVER/Dockerfile" -p 6922:22
start_server swiftsftp-testserver-dropbear "$TEST_SERVER/Dropbear/Dockerfile" -p 6923:22 -p 6924:23

echo "OpenSSH test server running on port 6922 (container: swiftsftp-testserver)"
echo "Dropbear test servers running on ports 6923 and 6924 (container: swiftsftp-testserver-dropbear)"
