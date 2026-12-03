#!/usr/bin/env bash
# Run verify_serving_digest.sh. If it fails, restore traffic to the
# pre-promote revision and exit 1. A passing verify does not change traffic.
#
# Usage:
#   verify_or_rollback.sh --rollback-revision REV --traffic-map FILE \
#     --service NAME [--region R] [--project P] -- <verify_serving_digest.sh args>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROLLBACK_REVISION=""
TRAFFIC_MAP=""
SERVICE=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rollback-revision)
      ROLLBACK_REVISION="${2:-}"
      shift 2
      ;;
    --traffic-map)
      TRAFFIC_MAP="${2:-}"
      shift 2
      ;;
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
    --)
      shift
      break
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

set +e
bash "${SCRIPT_DIR}/verify_serving_digest.sh" "$@"
verify_rc=$?
set -e
if [[ "$verify_rc" -eq 0 ]]; then
  exit 0
fi

echo "::error::Post-promote verify failed (exit ${verify_rc})." >&2
if [[ -z "$ROLLBACK_REVISION" ]]; then
  echo "::error::No pre-promote revision was recorded. Traffic was not rolled back." >&2
  exit 1
fi

echo "::error::Rolling back ${SERVICE} to ${ROLLBACK_REVISION}." >&2
if ! bash "${SCRIPT_DIR}/rollback_traffic.sh" \
    --service "$SERVICE" \
    --revision "$ROLLBACK_REVISION" \
    --traffic-map "$TRAFFIC_MAP" \
    --region "$REGION" \
    --project "$PROJECT"; then
  echo "::error::Rollback to ${ROLLBACK_REVISION} failed." >&2
  exit 1
fi
echo "::error::Rollback to ${ROLLBACK_REVISION} completed. The deploy job is still failed." >&2
exit 1
