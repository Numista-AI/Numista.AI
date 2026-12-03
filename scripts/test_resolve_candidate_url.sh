#!/usr/bin/env bash
# Stubbed-gcloud tests for scripts/resolve_candidate_url.sh.
# No production service and no live gcloud.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/resolve_candidate_url.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

CANDIDATE_URL="https://candidate---numista-backend-qntvrqvxma-uc.a.run.app"
SERVICE_URL="https://numista-backend-qntvrqvxma-uc.a.run.app"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${STUB_GCLOUD_LOG:?}"
if [[ "$*" != *"--format=json"* ]]; then
  echo "describe did not use --format=json: $*" >&2
  exit 1
fi
printf '%s\n' "${STUB_SERVICE_JSON-}"
EOF
chmod +x "${TMP}/gcloud"
export PATH="${TMP}:${PATH}"
export STUB_GCLOUD_LOG="${TMP}/gcloud.log"

run_expect() {
  local expected="$1"
  shift
  : > "${STUB_GCLOUD_LOG}"
  set +e
  "$@" >"${TMP}/out" 2>"${TMP}/err"
  local rc=$?
  set -e
  if [[ "$rc" != "$expected" ]]; then
    echo "FAIL: expected exit ${expected} got ${rc} for: $*" >&2
    echo "stdout: $(cat "${TMP}/out")" >&2
    echo "stderr: $(cat "${TMP}/err")" >&2
    exit 1
  fi
}

export STUB_SERVICE_JSON="{\"status\":{\"url\":\"${SERVICE_URL}\",\"traffic\":[{\"revisionName\":\"numista-backend-old\",\"percent\":100,\"latestRevision\":true,\"url\":\"${SERVICE_URL}\"},{\"revisionName\":\"numista-backend-new\",\"percent\":0,\"tag\":\"candidate\",\"url\":\"${CANDIDATE_URL}\"}]}}"
run_expect 0 bash "$SCRIPT" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --attempts 3 \
  --sleep 0
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "$CANDIDATE_URL" ]]; then
  echo "FAIL: candidate tag URL was not selected" >&2
  echo "stdout: $(cat "${TMP}/out")" >&2
  exit 1
fi
if [[ "$(wc -l < "${STUB_GCLOUD_LOG}" | tr -d ' ')" != "1" ]]; then
  echo "FAIL: a present candidate tag should not retry" >&2
  exit 1
fi
echo "PASS JSON candidate tag returns the URL"

export STUB_SERVICE_JSON="{\"status\":{\"url\":\"${SERVICE_URL}\",\"traffic\":[{\"revisionName\":\"numista-backend-old\",\"percent\":100,\"latestRevision\":true,\"url\":\"${SERVICE_URL}\"}]}}"
run_expect 1 bash "$SCRIPT" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --attempts 3 \
  --sleep 0
if [[ "$(wc -l < "${STUB_GCLOUD_LOG}" | tr -d ' ')" != "3" ]]; then
  echo "FAIL: missing tag did not retry before failing" >&2
  echo "calls: $(wc -l < "${STUB_GCLOUD_LOG}")" >&2
  exit 1
fi
if ! grep -q "empty" "${TMP}/err"; then
  echo "FAIL: missing tag did not report an empty URL" >&2
  exit 1
fi
if grep -q "$CANDIDATE_URL" "${TMP}/out"; then
  echo "FAIL: missing tag printed a candidate URL" >&2
  exit 1
fi
echo "PASS missing tag retries and then fails"

cat > "${TMP}/deploy.log" <<EOF
Service [numista-backend] revision [numista-backend-gb6b9d61-r438-a1] has been deployed and is serving 0 percent of traffic.
The revision can be reached directly at ${CANDIDATE_URL}
Service URL: ${SERVICE_URL}
EOF
run_expect 0 bash "$SCRIPT" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --deploy-log "${TMP}/deploy.log" \
  --attempts 2 \
  --sleep 0
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "$CANDIDATE_URL" ]]; then
  echo "FAIL: deploy-output fallback did not return the candidate URL" >&2
  echo "stdout: $(cat "${TMP}/out")" >&2
  exit 1
fi
if grep -q "$SERVICE_URL" "${TMP}/out"; then
  echo "FAIL: fallback returned the live service URL" >&2
  exit 1
fi
if [[ "$(wc -l < "${STUB_GCLOUD_LOG}" | tr -d ' ')" != "2" ]]; then
  echo "FAIL: fallback did not wait until describe retries were exhausted" >&2
  exit 1
fi
echo "PASS deploy-output fallback"

echo "All resolve_candidate_url stub tests passed"
