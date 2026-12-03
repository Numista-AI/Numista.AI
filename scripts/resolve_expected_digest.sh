#!/usr/bin/env bash
# Resolve the digest a weekly drift check should compare against.
# Plan PLAN_DEPLOY_BACKEND_HANDSOFF v1.1 section 4.7.
#
# Order:
#   (a) digest recorded by the latest successful deploy-backend job
#       (Actions artifact backend-image-digest), else
#   (b) Artifact Registry tag :latest, via read_pushed_digest.sh.
#
# Does not read the schedule checkout SHA. A schedule event checks out current
# main, which may be a frontend or docs commit that never pushed a backend image.
#
# Usage:
#   resolve_expected_digest.sh \
#     --workflow deploy-production.yml \
#     --job-name "Build & Deploy Backend (Cloud Run)" \
#     --artifact backend-image-digest \
#     --image IMAGE:latest
set -euo pipefail

usage() {
  echo "Usage: $0 --workflow FILE --job-name NAME --artifact NAME --image IMAGE:latest" >&2
  exit 2
}

WORKFLOW=""
JOB_NAME=""
ARTIFACT=""
IMAGE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workflow)
      WORKFLOW="${2:-}"
      shift 2
      ;;
    --job-name)
      JOB_NAME="${2:-}"
      shift 2
      ;;
    --artifact)
      ARTIFACT="${2:-}"
      shift 2
      ;;
    --image)
      IMAGE="${2:-}"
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

if [[ -z "$WORKFLOW" || -z "$JOB_NAME" || -z "$ARTIFACT" || -z "$IMAGE" ]]; then
  echo "error: --workflow, --job-name, --artifact, and --image are required" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

normalize() {
  local value="$1"
  value="${value##*@}"
  value="${value//[[:space:]]/}"
  printf '%s' "$value"
}

is_digest() {
  [[ "$1" =~ ^sha256:[0-9a-f]{64}$ ]]
}

run_ids="$(gh run list --workflow "$WORKFLOW" --limit 40 --json databaseId --jq '.[].databaseId')"
while IFS= read -r run_id; do
  [[ -z "$run_id" ]] && continue
  conclusion="$(gh run view "$run_id" --json jobs --jq ".jobs[] | select(.name==\"${JOB_NAME}\") | .conclusion" || true)"
  if [[ "$conclusion" != "success" ]]; then
    continue
  fi
  tmp="$(mktemp -d)"
  if gh run download "$run_id" --name "$ARTIFACT" --dir "$tmp" >/dev/null 2>&1; then
    if [[ -f "$tmp/digest.txt" ]]; then
      found="$(normalize "$(cat "$tmp/digest.txt")")"
      rm -rf "$tmp"
      if is_digest "$found"; then
        echo "expected digest from deploy-backend artifact run ${run_id}" >&2
        printf '%s\n' "$found"
        exit 0
      fi
    else
      rm -rf "$tmp"
    fi
  else
    rm -rf "$tmp"
  fi
done <<< "$run_ids"

echo "no deploy-backend digest artifact; falling back to Artifact Registry :latest" >&2
bash "${SCRIPT_DIR}/read_pushed_digest.sh" "$IMAGE"
