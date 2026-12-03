#!/usr/bin/env bash
# Read the digest of an Artifact Registry image and print sha256:<hex>.
# Plan PLAN_DEPLOY_BACKEND_HANDSOFF v1.1 section 4.2.
#
# Usage: read_pushed_digest.sh IMAGE_REF
# IMAGE_REF is <repo>/<image>:<tag>.
# Prefers `gcloud artifacts docker images describe`. Falls back to
# `docker inspect` RepoDigests. Both forms are normalized with ${X##*@}
# so the printed value is always sha256:<hex>, never <repo>@sha256:<hex>.
# Exits 1 when the digest is empty or not sha256:<64 hex>.
#
# READ_DIGEST_ATTEMPTS (default 1) and READ_DIGEST_SLEEP (default 0) retry
# the gcloud read. Registry describe can lag a few seconds behind docker push.
set -euo pipefail

REF="${1:-}"
if [[ -z "$REF" ]]; then
  echo "error: image ref required" >&2
  exit 2
fi

ATTEMPTS="${READ_DIGEST_ATTEMPTS:-1}"
SLEEP_SECONDS="${READ_DIGEST_SLEEP:-0}"
if [[ ! "$ATTEMPTS" =~ ^[1-9][0-9]*$ ]]; then
  echo "error: READ_DIGEST_ATTEMPTS must be a positive integer" >&2
  exit 2
fi
if [[ ! "$SLEEP_SECONDS" =~ ^[0-9]+$ ]]; then
  echo "error: READ_DIGEST_SLEEP must be a non-negative integer" >&2
  exit 2
fi

normalize() {
  local value="$1"
  value="${value##*@}"
  value="${value//[[:space:]]/}"
  printf '%s' "$value"
}

is_digest() {
  [[ "$1" =~ ^sha256:[0-9a-f]{64}$ ]]
}

attempt=1
while [[ "$attempt" -le "$ATTEMPTS" ]]; do
  raw=""
  if raw="$(gcloud artifacts docker images describe "$REF" --format='value(image_summary.digest)' 2>/dev/null)"; then
    normalized="$(normalize "$raw")"
    if is_digest "$normalized"; then
      printf '%s\n' "$normalized"
      exit 0
    fi
  fi
  if [[ "$attempt" -lt "$ATTEMPTS" && "$SLEEP_SECONDS" -gt 0 ]]; then
    sleep "$SLEEP_SECONDS"
  fi
  attempt=$((attempt + 1))
done

raw=""
if raw="$(docker inspect --format='{{index .RepoDigests 0}}' "$REF" 2>/dev/null)"; then
  normalized="$(normalize "$raw")"
  if is_digest "$normalized"; then
    printf '%s\n' "$normalized"
    exit 0
  fi
fi

echo "error: pushed image digest is empty or not sha256:<hex>" >&2
exit 1
