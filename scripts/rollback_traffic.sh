#!/usr/bin/env bash
# Restore Cloud Run traffic from the recorded pre-promote map.
# The rollback target gets 100%. Every other recorded revision stays at 0%
# and keeps its tag. After the update, a describe must show the target at
# 100% and every recorded tag still present. Does not print service env.
#
# Usage:
#   rollback_traffic.sh --service NAME --revision REVISION --traffic-map FILE \
#     [--region R] [--project P]
set -euo pipefail

SERVICE=""
REVISION=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"
TRAFFIC_MAP=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      SERVICE="${2:-}"
      shift 2
      ;;
    --revision)
      REVISION="${2:-}"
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
    --traffic-map)
      TRAFFIC_MAP="${2:-}"
      shift 2
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$SERVICE" || -z "$REGION" || -z "$PROJECT" ]]; then
  echo "error: --service, --region, and --project are required" >&2
  exit 2
fi
if [[ -z "$REVISION" ]]; then
  echo "error: rollback revision is empty" >&2
  exit 2
fi
if [[ ! "$REVISION" =~ ^[a-z0-9-]+$ ]]; then
  echo "error: refusing unexpected revision name" >&2
  exit 2
fi
if [[ -z "$TRAFFIC_MAP" || ! -f "$TRAFFIC_MAP" ]]; then
  echo "error: pre-promote traffic map is missing; refusing to change traffic" >&2
  exit 1
fi

plan="$(ROLLBACK_TARGET="$REVISION" TRAFFIC_MAP="$TRAFFIC_MAP" python3 -c 'import json, os, sys
target = os.environ["ROLLBACK_TARGET"]
with open(os.environ["TRAFFIC_MAP"], encoding="utf-8") as handle:
    doc = json.load(handle)
traffic = []
if isinstance(doc, dict):
    status = doc.get("status")
    if isinstance(status, dict) and isinstance(status.get("traffic"), list):
        traffic = status["traffic"]
    elif isinstance(doc.get("traffic"), list):
        traffic = doc["traffic"]
revisions = []
tags = []
seen = set()
for entry in traffic:
    if not isinstance(entry, dict):
        continue
    name = str(entry.get("revisionName") or "").strip()
    tag = str(entry.get("tag") or "").strip()
    if name and not name.replace("-", "").isalnum():
        sys.stderr.write("error: refusing unexpected revision in traffic map\n")
        sys.exit(1)
    if tag and not tag.replace("-", "").isalnum():
        sys.stderr.write("error: refusing unexpected tag in traffic map\n")
        sys.exit(1)
    if name and name not in seen:
        seen.add(name)
        revisions.append(name)
    if tag and name:
        tags.append("%s=%s" % (tag, name))
if target not in seen:
    revisions.insert(0, target)
assignments = ["%s=100" % target]
for name in revisions:
    if name != target:
        assignments.append("%s=0" % name)
sys.stdout.write(",".join(assignments) + "\n")
sys.stdout.write(",".join(tags) + "\n")
')"

to_revisions="$(printf '%s\n' "$plan" | sed -n '1p')"
set_tags="$(printf '%s\n' "$plan" | sed -n '2p')"

echo "rollback: restoring 100% traffic to ${REVISION} and keeping recorded tags" >&2
if [[ -n "$set_tags" ]]; then
  gcloud run services update-traffic "$SERVICE" \
    --to-revisions "$to_revisions" \
    --set-tags "$set_tags" \
    --region "$REGION" \
    --project "$PROJECT"
else
  gcloud run services update-traffic "$SERVICE" \
    --to-revisions "$to_revisions" \
    --region "$REGION" \
    --project "$PROJECT"
fi

confirm="$(gcloud run services describe "$SERVICE" \
  --region "$REGION" \
  --project "$PROJECT" \
  --format='json(status.traffic)')"

ROLLBACK_TARGET="$REVISION" TRAFFIC_MAP="$TRAFFIC_MAP" python3 -c 'import json, os, sys
target = os.environ["ROLLBACK_TARGET"]
live = json.loads(sys.stdin.read())
with open(os.environ["TRAFFIC_MAP"], encoding="utf-8") as handle:
    recorded = json.load(handle)

def entries(doc):
    if not isinstance(doc, dict):
        return []
    status = doc.get("status")
    if isinstance(status, dict) and isinstance(status.get("traffic"), list):
        return status["traffic"]
    if isinstance(doc.get("traffic"), list):
        return doc["traffic"]
    return []

required = {}
for entry in entries(recorded):
    if not isinstance(entry, dict):
        continue
    tag = str(entry.get("tag") or "").strip()
    name = str(entry.get("revisionName") or "").strip()
    if tag and name:
        required[tag] = name
found_tags = {}
target_percent = None
for entry in entries(live):
    if not isinstance(entry, dict):
        continue
    name = str(entry.get("revisionName") or "").strip()
    tag = str(entry.get("tag") or "").strip()
    try:
        percent = int(entry.get("percent") or 0)
    except (TypeError, ValueError):
        percent = 0
    if name == target and percent == 100:
        target_percent = 100
    if tag and name:
        found_tags[tag] = name
failed = False
if target_percent != 100:
    sys.stderr.write("error: rollback target %s is not serving 100%%\n" % target)
    failed = True
for tag, name in sorted(required.items()):
    if found_tags.get(tag) != name:
        sys.stderr.write("error: tag %s is missing after rollback (expected revision %s)\n" % (tag, name))
        failed = True
if failed:
    sys.exit(1)
sys.stderr.write("rollback confirmed: %s=100 tags=%s\n" % (target, ",".join(sorted(required)) or "-"))
' <<<"$confirm"
