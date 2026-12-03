#!/usr/bin/env bash
# Download a Geofabrik extract, resuming where it left off if the connection
# drops or stalls, and check it against Geofabrik's MD5.
#   scripts/download_extract.sh URL OUTPUT
set -euo pipefail

url=$1
out=$2
attempts=${ATTEMPTS:-20}
delay=${RETRY_DELAY:-30}

# "-latest" redirects to a dated file. Pin that, so a resume can't join two
# different days' files together.
pinned=$(curl -fsSLI --connect-timeout 30 --max-time 60 --retry 5 --retry-delay 10 --retry-all-errors \
  -o /dev/null -w '%{url_effective}' "$url")
md5=$(curl -fsSL --connect-timeout 30 --max-time 60 --retry 5 --retry-delay 10 --retry-all-errors \
  "$pinned.md5" | cut -d' ' -f1)
echo "Downloading $pinned (MD5 $md5)"

size() { if [ -f "$out" ]; then wc -c < "$out" | tr -d ' '; else echo 0; fi; }
md5_ok() { [ -s "$out" ] && [ "$(md5sum "$out" | cut -d' ' -f1)" = "$md5" ]; }

# Log progress once a minute, so a timeout shows whether it was slow or stuck
(
  last=$(size)
  while sleep 60; do
    now=$(size)
    echo "$(date -u +%H:%M:%S) $((now / 1000000)) MB, $(((now - last) / 60000)) kB/s"
    last=$now
  done
) &
progress=$!
trap 'kill "$progress" 2>/dev/null || true' EXIT

for attempt in $(seq 1 "$attempts"); do
  status=0
  # Gives up on a stalled transfer: under 100 kB/s for 2 minutes
  curl -fsSL --connect-timeout 30 --speed-limit 100000 --speed-time 120 \
    -C - -o "$out" "$pinned" || status=$?
  if md5_ok; then
    echo "Done: $(($(size) / 1000000)) MB, MD5 matches"
    exit 0
  fi
  # 0: finished but wrong. 33 and 36: can't resume. Those start again from zero;
  # anything else keeps the partial file.
  echo "Attempt $attempt of $attempts failed (curl exit $status, $(size) bytes so far)"
  case $status in 0|33|36) rm -f "$out" ;; esac
  if [ "$attempt" -lt "$attempts" ]; then sleep "$delay"; fi
done
echo "::error::Could not download $pinned"
exit 1
