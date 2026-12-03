#!/usr/bin/env bash
# Send 100% of Cloud Run traffic back to one revision.
# Used when digest verification fails after promote.
# Does not print service env vars.
#
# Usage: rollback_traffic.sh --service NAME --revision REVISION [--region R] [--project P]
set -euo pipefail

SERVICE=""
REVISION=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"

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
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$SERVICE" || -z "$REVISION" || -z "$REGION" || -z "$PROJECT" ]]; then
  echo "error: --service, --revision, --region, and --project are required" >&2
  exit 2
fi
if [[ ! "$REVISION" =~ ^[a-z0-9-]+$ ]]; then
  echo "error: refusing unexpected revision name" >&2
  exit 2
fi

echo "rollback: restoring 100% traffic to ${REVISION}" >&2
gcloud run services update-traffic "$SERVICE" \
  --to-revisions "${REVISION}=100" \
  --region "$REGION" \
  --project "$PROJECT"
echo "rollback: ${SERVICE} traffic set to ${REVISION}=100" >&2
