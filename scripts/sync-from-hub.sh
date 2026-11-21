#!/usr/bin/env bash
# One-way pull: a hub node's clones-brain -> this host's clones-brain.
#
# The other half of sync-to-hub.sh. Pushes alone left every host holding only
# its own captures plus whatever it had at setup; the hub (blues) had
# everything but nothing ever flowed back. This brings the hub's thoughts down.
#
# Safe to run repeatedly. The local import_bundle dedups via thought_exists()
# on external_id, then (title, body, created_at), then (title, body), so a
# re-run only adds what is genuinely missing. Imports do not re-enqueue for
# sync, so pulled thoughts are not pushed back as new.
#
# Record ids are per host and are dropped. A hub thought with no external_id
# is stamped "<hub>:<hub id>" so its provenance survives the hop.
#
#   ./sync-from-hub.sh              # pull from the default hub (blues)
#   ./sync-from-hub.sh --dry-run    # show what would be pulled, change nothing
#   CLONES_BRAIN_HUB_SSH=jazz ./sync-from-hub.sh
set -euo pipefail

LOCAL_URL="${CLONES_BRAIN_BASE_URL:-http://127.0.0.1:8765}"
HUB_SSH="${CLONES_BRAIN_HUB_SSH:-blues}"
HUB_URL="${CLONES_BRAIN_HUB_URL:-http://127.0.0.1:8765}"
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

HUB_TAG="${HUB_SSH%%.*}"
export HUB_TAG

echo "hub:   $HUB_SSH ($HUB_URL)"
echo "local: $LOCAL_URL"

local_count() {
  curl -sS -m 10 "$LOCAL_URL/health" | python3 -c 'import json,sys; print(json.load(sys.stdin)["thought_count"])'
}

local_before="$(local_count)" || {
  echo "ERROR: local clones-brain is not reachable at $LOCAL_URL" >&2
  exit 1
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

ssh -o BatchMode=yes -o ConnectTimeout=15 "$HUB_SSH" "curl -sS -m 120 '$HUB_URL/export_bundle'" \
  > "$work/hub.json" || {
  echo "ERROR: hub clones-brain is not reachable via $HUB_SSH" >&2
  exit 1
}

curl -sS -m 120 "$LOCAL_URL/export_bundle" > "$work/local.json"

# Send only what this host lacks, judged the way import_bundle judges it.
# The server would skip the rest anyway; filtering keeps the request small
# and makes the dry run's count honest.
payload="$(python3 -c '
import json, os, sys

tag = os.environ["HUB_TAG"]
hub = json.load(open(sys.argv[1])).get("thoughts", [])
mine = json.load(open(sys.argv[2])).get("thoughts", [])
ext = {t.get("external_id") for t in mine if t.get("external_id")}
exact = {(t.get("title"), t.get("body"), t.get("created_at")) for t in mine}
loose = {(t.get("title"), t.get("body")) for t in mine}
out = []
for t in hub:
    hub_id = t.pop("id", None)
    if not t.get("external_id") and hub_id is not None:
        t["external_id"] = f"{tag}:{hub_id}"
    if t["external_id"] in ext:
        continue
    if (t.get("title"), t.get("body"), t.get("created_at")) in exact:
        continue
    if (t.get("title"), t.get("body")) in loose:
        continue
    out.append(t)
json.dump({"thoughts": out}, sys.stdout)
' "$work/hub.json" "$work/local.json")"

count="$(printf '%s' "$payload" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["thoughts"]))')"
echo "local thoughts before: $local_before"
echo "missing here: $count"

if [ "$DRY_RUN" -eq 1 ]; then
  printf '%s' "$payload" | python3 -c '
import json, sys
for t in json.load(sys.stdin)["thoughts"][:20]:
    print("  ", t.get("created_at", "")[:16], t.get("external_id"), (t.get("title") or "")[:60])
'
  echo "(dry run -- nothing imported)"
  exit 0
fi

if [ "$count" -eq 0 ]; then
  echo "nothing to pull"
  exit 0
fi

printf '%s' "$payload" | curl -sS -m 600 -X POST "$LOCAL_URL/import_bundle" \
  -H 'Content-Type: application/json' -d @- \
  | python3 -c '
import json, sys
r = json.load(sys.stdin)
print("imported:", r.get("imported"), " skipped:", r.get("skipped"))
errs = r.get("errors") or []
if errs:
    print("errors:", len(errs))
    for e in errs[:5]:
        print("  ", e)
    sys.exit(1)
'

echo "local thoughts after: $(local_count)"
