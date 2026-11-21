#!/usr/bin/env bash
# Two-way sync with the hub: push this host's new thoughts, then pull everyone
# else's. Run hourly on every clones-brain host (LaunchAgent on macOS, systemd
# timer on Linux). Push runs first so the pull never misses this host's own
# latest captures on the hub.
#
#   ./sync-hub.sh             # push then pull
#   ./sync-hub.sh --dry-run   # show both directions, change nothing
set -uo pipefail

cd "$(dirname "$0")"
echo "== $(date '+%Y-%m-%d %H:%M:%S %Z') $(hostname -s)"
status=0
./sync-to-hub.sh "$@" || status=$?
./sync-from-hub.sh "$@" || status=$?
exit "$status"
