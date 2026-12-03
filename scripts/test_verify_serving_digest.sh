#!/usr/bin/env bash
# Stubbed-gcloud tests for scripts/verify_serving_digest.sh.
# No live workflow and no production service.
# The match case feeds Cloud Run's <repo>@sha256:<hex> on one side and
# sha256:<hex> on the other, so ${X##*@} is actually exercised.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/verify_serving_digest.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HEX_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
HEX_B="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
REPO_A="us-central1-docker.pkg.dev/studio-9101802118-8c9a8/cloud-run-source-deploy/numista-backend@sha256:${HEX_A}"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
if [[ "$joined" == *"revisions describe"* ]]; then
  printf '%s\n' "${STUB_IMAGE_DIGEST-}"
  exit 0
fi
if [[ "$joined" == *"services describe"* ]]; then
  printf '%s\n' "${STUB_SERVICE_JSON-}"
  exit 0
fi
echo "unexpected gcloud invocation: $joined" >&2
exit 1
EOF
cat > "${TMP}/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl should not be called" >&2
exit 99
EOF
chmod +x "${TMP}/gcloud" "${TMP}/curl"

export PATH="${TMP}:${PATH}"
export STUB_SERVICE_JSON='{"status":{"url":"https://numista-backend-test-uc.a.run.app","traffic":[{"revisionName":"numista-backend-test","percent":100,"latestRevision":true}]}}'

run_expect() {
  local expected="$1"
  shift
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

export STUB_IMAGE_DIGEST="$REPO_A"
run_expect 0 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}"
if ! grep -q "sha256:${HEX_A}" "${TMP}/out"; then
  echo "FAIL: match did not report the normalized digest" >&2
  echo "stdout: $(cat "${TMP}/out")" >&2
  exit 1
fi
echo "PASS match (repo@sha256 vs sha256)"

export STUB_IMAGE_DIGEST="sha256:${HEX_A}"
run_expect 0 bash "$SCRIPT" --service numista-backend --digest "$REPO_A"
echo "PASS swapped normalization (sha256 vs repo@sha256)"

export STUB_IMAGE_DIGEST="$REPO_A"
run_expect 1 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_B}"
if ! grep -q "sha256:${HEX_A}" "${TMP}/err" || ! grep -q "sha256:${HEX_B}" "${TMP}/err"; then
  echo "FAIL: mismatch error did not name both normalized digests" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS mismatch exits 1"

run_expect 1 bash "$SCRIPT" --service numista-backend --digest ""
if ! grep -q "empty" "${TMP}/err"; then
  echo "FAIL: empty digest error did not say empty" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS empty pushed digest exits 1"

export STUB_IMAGE_DIGEST=""
run_expect 1 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}"
if ! grep -q "empty" "${TMP}/err"; then
  echo "FAIL: empty serving digest error did not say empty" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS empty serving digest exits 1"

export STUB_IMAGE_DIGEST="$REPO_A"
export STUB_SERVICE_JSON='{"status":{"url":"https://numista-backend-test-uc.a.run.app","traffic":[{"revisionName":"numista-backend-a","percent":50,"latestRevision":true},{"revisionName":"numista-backend-b","percent":50,"latestRevision":false}]}}'
run_expect 1 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}"
if ! grep -q "split" "${TMP}/err"; then
  echo "FAIL: split traffic was not rejected" >&2
  exit 1
fi
echo "PASS split traffic exits 1"

export STUB_SERVICE_JSON='{"status":{"url":"https://numista-backend-test-uc.a.run.app","traffic":[{"revisionName":"numista-backend-old","percent":100,"latestRevision":false}]}}'
run_expect 1 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}"
if ! grep -q "non-latest" "${TMP}/err"; then
  echo "FAIL: non-latest pin was not rejected" >&2
  exit 1
fi
echo "PASS non-latest pin exits 1"

export STUB_SERVICE_JSON='{"status":{"url":"https://numista-backend-test-uc.a.run.app","traffic":[{"revisionName":"numista-backend-test","percent":100,"latestRevision":true}]}}'
cat > "${TMP}/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
outfile=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "-o" ]]; then
    outfile="$arg"
  fi
  prev="$arg"
done
if [[ -n "$outfile" ]]; then
  printf '%s\n' '{"git_sha":"abc123","service":"numista-backend"}' > "$outfile"
fi
printf '%s' "200"
EOF
chmod +x "${TMP}/curl"
run_expect 0 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}" --expect-sha abc123
echo "PASS version sha match"

run_expect 1 bash "$SCRIPT" --service numista-backend --digest "sha256:${HEX_A}" --expect-sha ffffffffffffffffffffffffffffffffffffffff
if ! grep -q "git_sha" "${TMP}/err"; then
  echo "FAIL: version mismatch was not reported" >&2
  exit 1
fi
echo "PASS version sha mismatch exits 1"

echo "All verify_serving_digest stub tests passed"
