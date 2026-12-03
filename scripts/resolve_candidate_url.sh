#!/usr/bin/env bash
# Print the Cloud Run URL for the traffic entry tagged "candidate".
#
# gcloud value() does not apply a [tag=candidate] projection filter, so describe
# uses --format=json and a small parser selects status.traffic[].tag == candidate.
# The describe is retried, then the URL is taken from the deploy log line
# "The revision can be reached directly at https://candidate---....run.app".
#
# The raw describe document is never printed. Only the candidate URL is written
# to stdout.
#
# Usage:
#   resolve_candidate_url.sh --service NAME --region REGION --project PROJECT \
#     [--deploy-log FILE] [--attempts N] [--sleep SECONDS]
set -euo pipefail

usage() {
  echo "Usage: $0 --service NAME --region REGION --project PROJECT [--deploy-log FILE] [--attempts N] [--sleep SECONDS]" >&2
  exit 2
}

SERVICE=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"
DEPLOY_LOG=""
ATTEMPTS=6
SLEEP_SECONDS=5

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
    --deploy-log)
      DEPLOY_LOG="${2:-}"
      shift 2
      ;;
    --attempts)
      ATTEMPTS="${2:-}"
      shift 2
      ;;
    --sleep)
      SLEEP_SECONDS="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage
      ;;
  esac
done

if [[ -z "$SERVICE" || -z "$REGION" || -z "$PROJECT" ]]; then
  echo "error: --service, --region, and --project are required" >&2
  exit 2
fi
if [[ ! "$ATTEMPTS" =~ ^[1-9][0-9]*$ ]]; then
  echo "error: --attempts must be a positive integer" >&2
  exit 2
fi
if [[ ! "$SLEEP_SECONDS" =~ ^[0-9]+$ ]]; then
  echo "error: --sleep must be a non-negative integer" >&2
  exit 2
fi

# Read a Cloud Run service JSON document on stdin. Print the candidate tag URL.
candidate_url_from_json() {
  python3 -c 'import json, sys
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(1)
try:
    doc = json.loads(raw)
except Exception:
    sys.stderr.write("error: service describe was not JSON\n")
    sys.exit(1)
traffic = []
if isinstance(doc, dict):
    status = doc.get("status")
    if isinstance(status, dict) and isinstance(status.get("traffic"), list):
        traffic = status.get("traffic")
    elif isinstance(doc.get("traffic"), list):
        traffic = doc.get("traffic")
elif isinstance(doc, list):
    traffic = doc
for entry in traffic:
    if not isinstance(entry, dict) or entry.get("tag") != "candidate":
        continue
    url = str(entry.get("url") or "").strip().rstrip("/")
    if url.startswith("https://") and "candidate---" in url and "\n" not in url:
        sys.stdout.write(url + "\n")
        sys.exit(0)
sys.exit(1)
'
}

# Read deploy stdout/stderr on stdin. Print only a candidate--- host.
candidate_url_from_deploy_log() {
  python3 -c 'import re, sys
text = sys.stdin.read()
patterns = (
    r"reached directly at (https://candidate---[A-Za-z0-9._-]+\.run\.app)",
    r"(https://candidate---[A-Za-z0-9._-]+\.run\.app)",
)
for pattern in patterns:
    match = re.search(pattern, text)
    if match:
        sys.stdout.write(match.group(1).rstrip("/") + "\n")
        sys.exit(0)
sys.exit(1)
'
}

describe_candidate_url() {
  local json url
  if ! json="$(gcloud run services describe "$SERVICE" \
      --region "$REGION" \
      --project "$PROJECT" \
      --format=json 2>/dev/null)"; then
    return 1
  fi
  if ! url="$(printf '%s' "$json" | candidate_url_from_json)"; then
    return 1
  fi
  printf '%s\n' "$url"
}

attempt=1
while [[ "$attempt" -le "$ATTEMPTS" ]]; do
  if url="$(describe_candidate_url)"; then
    printf '%s\n' "$url"
    exit 0
  fi
  if [[ "$attempt" -lt "$ATTEMPTS" ]]; then
    echo "candidate tag URL not in service describe (attempt ${attempt}/${ATTEMPTS}); retrying" >&2
    if [[ "$SLEEP_SECONDS" -gt 0 ]]; then
      sleep "$SLEEP_SECONDS"
    fi
  fi
  attempt=$((attempt + 1))
done

if [[ -n "$DEPLOY_LOG" && -f "$DEPLOY_LOG" ]]; then
  if url="$(candidate_url_from_deploy_log < "$DEPLOY_LOG")"; then
    echo "candidate URL taken from deploy output" >&2
    printf '%s\n' "$url"
    exit 0
  fi
fi

echo "error: candidate URL is empty. Live traffic was not changed." >&2
exit 1
