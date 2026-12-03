#!/usr/bin/env bash
# Log the Cloud Run traffic map and print the revision that has 100%.
# The JSON written by --out contains only status.traffic (no container env).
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

if [[ -n "$OUT" ]]; then
  printf '%s\n' "$json" > "$OUT"
fi

revision="$(printf '%s' "$json" | python3 -c 'import json, sys
try:
    doc = json.loads(sys.stdin.read())
except Exception:
    sys.stderr.write("error: traffic describe was not JSON\n")
    sys.exit(1)
traffic = []
if isinstance(doc, dict):
    status = doc.get("status")
    if isinstance(status, dict) and isinstance(status.get("traffic"), list):
        traffic = status["traffic"]
    elif isinstance(doc.get("traffic"), list):
        traffic = doc["traffic"]
full = []
for entry in traffic:
    if not isinstance(entry, dict):
        continue
    try:
        percent = int(entry.get("percent") or 0)
    except (TypeError, ValueError):
        percent = 0
    name = str(entry.get("revisionName") or "").replace("\n", "").replace("\t", "")
    latest = "true" if entry.get("latestRevision") else "false"
    tag = str(entry.get("tag") or "-").replace("\n", "").replace("\t", "")
    sys.stderr.write(
        "pre-promote traffic: %s=%s latestRevision=%s tag=%s\n" % (name or "(unnamed)", percent, latest, tag)
    )
    if percent == 100 and name:
        full.append(name)
if len(full) != 1:
    sys.stderr.write("error: expected exactly one revision at 100% traffic\n")
    sys.exit(1)
sys.stdout.write(full[0] + "\n")
')"

if [[ ! "$revision" =~ ^[a-z0-9-]+$ ]]; then
  echo "error: refusing unexpected revision name" >&2
  exit 1
fi
printf '%s\n' "$revision"
