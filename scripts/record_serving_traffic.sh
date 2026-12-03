#!/usr/bin/env bash
# Record the full Cloud Run traffic map and print one rollback target.
# The file from --out contains only revision, percent, tag, and latestRevision.
# It never contains container env values.
#
# The target is the untagged revision at 100%, or, if traffic is split, the
# untagged revision with the largest share. A tie, or no untagged revision
# with traffic, is a closed failure after the map has been written.
#
# Usage: record_serving_traffic.sh --service NAME [--region R] [--project P] [--out FILE]
set -euo pipefail

SERVICE=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"
OUT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      SERVICE="${2:-}"
      shift 2
      ;;
    --region)
      REGION="${2:-}"
      shift 2
      ;;
    --project)
      PROJECT="${2:-}"
      shift 2
      ;;
    --out)
      OUT="${2:-}"
      shift 2
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$SERVICE" ]]; then
  echo "error: --service is required" >&2
  exit 2
fi

json="$(gcloud run services describe "$SERVICE" \
  --region "$REGION" \
  --project "$PROJECT" \
  --format='json(status.traffic)')"

set +e
revision="$(printf '%s' "$json" | TRAFFIC_OUT="$OUT" python3 -c 'import json, os, sys
out_path = os.environ.get("TRAFFIC_OUT", "")
try:
    doc = json.loads(sys.stdin.read())
except Exception:
    sys.stderr.write("error: traffic describe was not JSON\n")
    sys.exit(1)

def read_traffic(value):
    if not isinstance(value, dict):
        return []
    status = value.get("status")
    if isinstance(status, dict) and isinstance(status.get("traffic"), list):
        return status["traffic"]
    if isinstance(value.get("traffic"), list):
        return value["traffic"]
    return []

sanitized = []
for entry in read_traffic(doc):
    if not isinstance(entry, dict):
        continue
    try:
        percent = int(entry.get("percent") or 0)
    except (TypeError, ValueError):
        percent = 0
    name = str(entry.get("revisionName") or "").replace("\n", "").replace("\t", "").strip()
    tag = str(entry.get("tag") or "").replace("\n", "").replace("\t", "").strip()
    latest = bool(entry.get("latestRevision"))
    sanitized.append({
        "revisionName": name,
        "percent": percent,
        "tag": tag,
        "latestRevision": latest,
    })
    shown_tag = tag or "-"
    sys.stderr.write(
        "pre-promote traffic: %s=%s latestRevision=%s tag=%s\n"
        % (name or "(unnamed)", percent, "true" if latest else "false", shown_tag)
    )

if out_path:
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump({"status": {"traffic": sanitized}}, handle)
        handle.write("\n")

untagged = [item for item in sanitized if item["revisionName"] and not item["tag"] and item["percent"] > 0]
hundred = [item for item in untagged if item["percent"] == 100]
pool = hundred or untagged
if not pool:
    sys.stderr.write("error: no untagged revision with traffic to roll back to\n")
    sys.exit(1)
best = max(item["percent"] for item in pool)
winners = [item for item in pool if item["percent"] == best]
if len(winners) != 1:
    sys.stderr.write("error: rollback target is ambiguous\n")
    sys.exit(1)
sys.stdout.write(winners[0]["revisionName"] + "\n")
')"
record_rc=$?
set -e
if [[ "$record_rc" -ne 0 ]]; then
  exit "$record_rc"
fi

if [[ ! "$revision" =~ ^[a-z0-9-]+$ ]]; then
  echo "error: refusing unexpected revision name" >&2
  exit 1
fi
printf '%s\n' "$revision"
