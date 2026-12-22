#!/usr/bin/env bash
set -euo pipefail

# Create the host keys first, so the two servers do not race to do it.
for type in rsa ecdsa ed25519; do
  key="/etc/dropbear/dropbear_${type}_host_key"
  [[ -f "$key" ]] || dropbearkey -t "$type" -f "$key" >/dev/null 2>&1
done

# -W is the channel window: the most a client may send before the server lets it send more. A request larger than what
# is left of it goes out in parts, which OpenSSH's 2 MiB window never shows. Dropbear gives back window only once
# about a third of it is used, so an idle channel may have only two thirds of it left.
#
# Port 22: smaller than a rename of two long paths.
dropbear -F -E -p 22 -W 6000 -P /run/dropbear-22.pid &
# Port 23: smaller than the 38 bytes of an fsync request, the shortest of the extended requests, but with room at any
# time for the 17 bytes of a close or fstat request.
dropbear -F -E -p 23 -W 36 -P /run/dropbear-23.pid &

# Stop the container if either server exits.
trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT
wait -n
exit 1
