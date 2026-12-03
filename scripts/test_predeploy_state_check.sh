#!/usr/bin/env bash
# Stubbed-gcloud tests for scripts/predeploy_state_check.sh.
# Confirms warnings do not fail the run, a leftover candidate tag is removed,
# and a planted env value is never printed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/predeploy_state_check.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SECRET_MARKER="super-secret-value-do-not-print"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
printf '%s\n' "$joined" >> "${STUB_GCLOUD_LOG:?}"
if [[ "$joined" == *"update-traffic"* ]]; then
  exit 0
fi
if [[ "$joined" == *"services describe"* ]]; then
  printf '%s\n' "${STUB_SERVICE_JSON-}"
  exit 0
fi
echo "unexpected gcloud invocation: $joined" >&2
exit 1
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
  if grep -q "$SECRET_MARKER" "${TMP}/out" "${TMP}/err" "${STUB_GCLOUD_LOG}"; then
    echo "FAIL: env value was printed" >&2
    exit 1
  fi
}

export STUB_SERVICE_JSON="{\"spec\":{\"template\":{\"metadata\":{\"name\":\"\"},\"spec\":{\"containers\":[{\"env\":[{\"name\":\"SMTP_PASSWORD\",\"value\":\"${SECRET_MARKER}\"}]}]}}},\"status\":{\"traffic\":[{\"revisionName\":\"numista-backend-ok\",\"percent\":100,\"latestRevision\":true}]}}"
run_expect 0 bash "$SCRIPT" --service numista-backend
if ! grep -q "no named template" "${TMP}/out"; then
  echo "FAIL: clean service did not report a clear state" >&2
  exit 1
fi
if grep -q "update-traffic" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: clean service removed a tag" >&2
  exit 1
fi
echo "PASS clean service"

export STUB_SERVICE_JSON="{\"spec\":{\"template\":{\"metadata\":{\"name\":\"numista-backend-stripetest-002\"},\"spec\":{\"containers\":[{\"env\":[{\"name\":\"SMTP_PASSWORD\",\"value\":\"${SECRET_MARKER}\"}]}]}}},\"status\":{\"traffic\":[{\"revisionName\":\"numista-backend-stripetest-002\",\"percent\":100,\"latestRevision\":true}]}}"
run_expect 0 bash "$SCRIPT" --service numista-backend
if ! grep -q "numista-backend-stripetest-002" "${TMP}/out"; then
  echo "FAIL: named template was not warned" >&2
  exit 1
fi
echo "PASS named template warns and continues"

export STUB_SERVICE_JSON="{\"spec\":{\"traffic\":[{\"revisionName\":\"numista-backend-old\",\"percent\":100}],\"template\":{\"spec\":{\"containers\":[{\"env\":[{\"name\":\"SMTP_PASSWORD\",\"value\":\"${SECRET_MARKER}\"}]}]}}},\"status\":{\"traffic\":[{\"revisionName\":\"numista-backend-old\",\"percent\":100,\"latestRevision\":false}]}}"
run_expect 0 bash "$SCRIPT" --service numista-backend
if ! grep -q "non-latest traffic pin" "${TMP}/out"; then
  echo "FAIL: non-latest pin was not warned" >&2
  exit 1
fi
echo "PASS non-latest pin warns and continues"

export STUB_SERVICE_JSON="{\"status\":{\"traffic\":[{\"revisionName\":\"numista-backend-old\",\"percent\":100,\"latestRevision\":true},{\"revisionName\":\"numista-backend-candidate\",\"percent\":0,\"tag\":\"candidate\"}]},\"spec\":{\"template\":{\"spec\":{\"containers\":[{\"env\":[{\"name\":\"SMTP_PASSWORD\",\"value\":\"${SECRET_MARKER}\"}]}]}}}}"
run_expect 0 bash "$SCRIPT" --service numista-backend
if ! grep -q "update-traffic" "${STUB_GCLOUD_LOG}" || ! grep -q -- "--remove-tags candidate" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: leftover candidate tag was not removed" >&2
  echo "log: $(cat "${STUB_GCLOUD_LOG}")" >&2
  exit 1
fi
echo "PASS leftover candidate tag removed"

echo "All predeploy_state_check stub tests passed"
