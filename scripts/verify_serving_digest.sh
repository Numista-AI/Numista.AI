#!/usr/bin/env bash
# Fail unless the Cloud Run revision serving 100% traffic is the pushed digest.
# Plan PLAN_DEPLOY_BACKEND_HANDSOFF v1.1 section 4.6.
#
# Usage:
#   verify_serving_digest.sh --service NAME --digest DIGEST \
#     [--expect-sha SHA] [--region REGION] [--project PROJECT] \
#     [--attempts N] [--sleep SECONDS]
#
# --digest and the revision status.imageDigest are both normalized with
# ${X##*@} before compare, so <repo>/<image>@sha256:<hex> equals sha256:<hex>.
# A raw string compare of those two gcloud formats is not used.
#
# A pushed manifest list digest does not equal the linux/amd64 image digest
# Cloud Run reports. Serving may equal the pushed digest OR any child digest
# of that list (--child-digest, --manifest-json, or --image-ref when no
# manifest file was captured). Any other
# digest still fails.
#
# --expect-sha, when set, GETs $LIVE_URL/api/version (status.url, the
# *.run.app URL) and requires git_sha to match. Omit it for services with
# no /api/version route (numista-scan-service) and for the weekly drift check.
#
# Exits 1 when the pushed digest is empty, the serving digest is empty,
# the digests differ, traffic is split, or any percent>0 target is not
# latestRevision. Does not print service env vars.
set -euo pipefail

usage() {
  echo "Usage: $0 --service NAME --digest DIGEST [--expect-sha SHA] [--region REGION] [--project PROJECT] [--attempts N] [--sleep SECONDS]" >&2
  exit 2
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE=""
DIGEST=""
EXPECT_SHA=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"
ATTEMPTS=1
SLEEP_SECONDS=5
MANIFEST_JSON=""
IMAGE_REF=""
CHILD_DIGESTS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      SERVICE="${2:-}"
      shift 2
      ;;
    --digest)
      if [[ $# -lt 2 ]]; then
        echo "error: --digest requires a value" >&2
        exit 2
      fi
      DIGEST="$2"
      shift 2
      ;;
    --expect-sha)
      EXPECT_SHA="${2:-}"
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
    --attempts)
      ATTEMPTS="${2:-}"
      shift 2
      ;;
    --sleep)
      SLEEP_SECONDS="${2:-}"
      shift 2
      ;;
    --child-digest)
      CHILD_DIGESTS+=("${2:-}")
      shift 2
      ;;
    --manifest-json)
      MANIFEST_JSON="${2:-}"
      shift 2
      ;;
    --image-ref)
      IMAGE_REF="${2:-}"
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

normalize() {
  local value="$1"
  value="${value##*@}"
  value="${value//[[:space:]]/}"
  printf '%s' "$value"
}

PUSHED="$(normalize "$DIGEST")"
if [[ -z "$PUSHED" ]]; then
  echo "error: pushed digest is empty" >&2
  exit 1
fi
if [[ ! "$PUSHED" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "error: pushed digest is not sha256:<hex> (${PUSHED})" >&2
  exit 1
fi

NORMALIZED_CHILDREN=()
add_child() {
  local child
  child="$(normalize "$1")"
  if [[ "$child" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    NORMALIZED_CHILDREN+=("$child")
  fi
}
for child in "${CHILD_DIGESTS[@]}"; do
  add_child "$child"
done
if [[ -n "$MANIFEST_JSON" && -f "$MANIFEST_JSON" ]]; then
  while IFS= read -r child; do
    add_child "$child"
  done < <(bash "${SCRIPT_DIR}/manifest_list_digests.sh" --json-file "$MANIFEST_JSON" || true)
elif [[ -n "$IMAGE_REF" ]]; then
  while IFS= read -r child; do
    add_child "$child"
  done < <(bash "${SCRIPT_DIR}/manifest_list_digests.sh" "$IMAGE_REF" || true)
fi

serving_is_acceptable() {
  local candidate="$1"
  local child
  if [[ "$candidate" == "$PUSHED" ]]; then
    return 0
  fi
  for child in "${NORMALIZED_CHILDREN[@]}"; do
    if [[ "$candidate" == "$child" ]]; then
      return 0
    fi
  done
  return 1
}

LAST_ERROR=""
MATCHED_SERVING=""

verify_once() {
  local err_file json parsed kind rest rev live raw_serving serving body_file http_code got

  err_file="$(mktemp)"
  if ! json="$(gcloud run services describe "$SERVICE" \
      --region "$REGION" \
      --project "$PROJECT" \
      --format='json(status.url,status.traffic)' 2>"$err_file")"; then
    LAST_ERROR="error: gcloud run services describe failed: $(tr '\n' ' ' < "$err_file")"
    rm -f "$err_file"
    return 1
  fi
  rm -f "$err_file"

  if ! parsed="$(printf '%s' "$json" | python3 -c '
import json, sys
try:
    doc = json.load(sys.stdin)
except Exception:
    sys.stderr.write("error: service describe was not JSON\n")
    sys.exit(1)
status = doc.get("status") or {}
live = str(status.get("url") or "").strip()
traffic = status.get("traffic") or []
active = []
for entry in traffic:
    if not isinstance(entry, dict):
        continue
    try:
        percent = int(entry.get("percent") or 0)
    except (TypeError, ValueError):
        percent = 0
    if percent <= 0:
        continue
    latest = bool(entry.get("latestRevision"))
    rev = str(entry.get("revisionName") or "").strip()
    active.append((percent, latest, rev))
if len(active) != 1 or active[0][0] != 100:
    sys.stdout.write("split\n")
    sys.exit(0)
percent, latest, rev = active[0]
if not latest:
    sys.stdout.write("pin\n")
    sys.exit(0)
if not rev or not live:
    sys.stdout.write("missing\n")
    sys.exit(0)
sys.stdout.write("ok\t%s\t%s\n" % (rev, live))
')"; then
    LAST_ERROR="error: could not read service traffic"
    return 1
  fi

  kind="${parsed%%$'\t'*}"
  case "$kind" in
    split)
      LAST_ERROR="error: traffic is split; expected one revision at 100%"
      return 1
      ;;
    pin)
      LAST_ERROR="error: traffic has a non-latest pin; expected latestRevision at 100%"
      return 1
      ;;
    missing)
      LAST_ERROR="error: serving revision name or live URL is empty"
      return 1
      ;;
    ok)
      ;;
    *)
      LAST_ERROR="error: unexpected traffic parse"
      return 1
      ;;
  esac

  rest="${parsed#*$'\t'}"
  rev="${rest%%$'\t'*}"
  live="${rest#*$'\t'}"
  if [[ ! "$rev" =~ ^[a-z0-9-]+$ ]]; then
    LAST_ERROR="error: refusing unexpected revision name"
    return 1
  fi
  if [[ "$live" != https://* || "$live" == *$'\n'* ]]; then
    LAST_ERROR="error: refusing unexpected live URL"
    return 1
  fi

  err_file="$(mktemp)"
  if ! raw_serving="$(gcloud run revisions describe "$rev" \
      --region "$REGION" \
      --project "$PROJECT" \
      --format='value(status.imageDigest)' 2>"$err_file")"; then
    LAST_ERROR="error: gcloud run revisions describe failed: $(tr '\n' ' ' < "$err_file")"
    rm -f "$err_file"
    return 1
  fi
  rm -f "$err_file"

  serving="$(normalize "$raw_serving")"
  if [[ -z "$serving" ]]; then
    LAST_ERROR="error: serving image digest is empty (revision ${rev})"
    return 1
  fi
  if ! serving_is_acceptable "$serving"; then
    LAST_ERROR="error: serving digest ${serving} != pushed digest ${PUSHED}"
    if [[ ${#NORMALIZED_CHILDREN[@]} -gt 0 ]]; then
      LAST_ERROR="${LAST_ERROR} and is not a manifest-list child (${NORMALIZED_CHILDREN[*]})"
    fi
    return 1
  fi
  MATCHED_SERVING="$serving"

  if [[ -n "$EXPECT_SHA" ]]; then
    body_file="$(mktemp)"
    http_code="$(curl -sS -o "$body_file" -w '%{http_code}' --max-time 30 "${live%/}/api/version" || true)"
    if [[ "$http_code" != "200" ]]; then
      LAST_ERROR="error: GET /api/version returned HTTP ${http_code}"
      rm -f "$body_file"
      return 1
    fi
    got="$(python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.stdout.write("\n")
    sys.exit(0)
value = data.get("git_sha")
sys.stdout.write("" if value is None else str(value))
' < "$body_file")"
    rm -f "$body_file"
    if [[ "$got" != "$EXPECT_SHA" ]]; then
      LAST_ERROR="error: live /api/version git_sha ${got:-<empty>} != expected ${EXPECT_SHA}"
      return 1
    fi
  fi

  return 0
}

attempt=1
while [[ "$attempt" -le "$ATTEMPTS" ]]; do
  if verify_once; then
    echo "ok: serving digest ${MATCHED_SERVING:-$PUSHED} accepted for pushed digest ${PUSHED}"
    if [[ -n "$EXPECT_SHA" ]]; then
      echo "ok: live /api/version matches ${EXPECT_SHA}"
    fi
    exit 0
  fi
  if [[ "$attempt" -eq "$ATTEMPTS" ]]; then
    echo "${LAST_ERROR:-error: digest verification failed}" >&2
    exit 1
  fi
  echo "verify attempt ${attempt}/${ATTEMPTS} not ready; retrying" >&2
  if [[ "$SLEEP_SECONDS" -gt 0 ]]; then
    sleep "$SLEEP_SECONDS"
  fi
  attempt=$((attempt + 1))
done

echo "error: digest verification failed" >&2
exit 1
