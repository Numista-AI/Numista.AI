#!/usr/bin/env bash
# Stubbed gcloud/docker tests for scripts/read_pushed_digest.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/read_pushed_digest.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HEX_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
REF="us-central1-docker.pkg.dev/studio-9101802118-8c9a8/cloud-run-source-deploy/numista-backend:deadbeef"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${STUB_GCLOUD_FAIL:-}" == "1" ]]; then
  echo "gcloud failed" >&2
  exit 1
fi
printf '%s\n' "${STUB_GCLOUD_DIGEST-}"
EOF
cat > "${TMP}/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" != "inspect" ]]; then
  echo "unexpected docker invocation: $*" >&2
  exit 1
fi
if [[ "${STUB_DOCKER_FAIL:-}" == "1" ]]; then
  echo "docker failed" >&2
  exit 1
fi
printf '%s\n' "${STUB_DOCKER_DIGEST-}"
EOF
chmod +x "${TMP}/gcloud" "${TMP}/docker"
export PATH="${TMP}:${PATH}"
export READ_DIGEST_ATTEMPTS=1
export READ_DIGEST_SLEEP=0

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

export STUB_GCLOUD_FAIL=0
export STUB_DOCKER_FAIL=1
export STUB_GCLOUD_DIGEST="sha256:${HEX_A}"
run_expect 0 bash "$SCRIPT" "$REF"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "sha256:${HEX_A}" ]]; then
  echo "FAIL: plain sha256 digest was not passed through" >&2
  exit 1
fi
echo "PASS gcloud sha256:<hex>"

export STUB_GCLOUD_DIGEST="us-central1-docker.pkg.dev/p/r/numista-backend@sha256:${HEX_A}"
run_expect 0 bash "$SCRIPT" "$REF"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "sha256:${HEX_A}" ]]; then
  echo "FAIL: repo@sha256 digest was not normalized" >&2
  exit 1
fi
echo "PASS gcloud repo@sha256 normalized"

export STUB_GCLOUD_FAIL=1
export STUB_DOCKER_FAIL=0
export STUB_DOCKER_DIGEST="us-central1-docker.pkg.dev/p/r/numista-backend@sha256:${HEX_A}"
run_expect 0 bash "$SCRIPT" "$REF"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "sha256:${HEX_A}" ]]; then
  echo "FAIL: docker inspect fallback was not normalized" >&2
  exit 1
fi
echo "PASS docker inspect fallback"

export STUB_DOCKER_FAIL=1
run_expect 1 bash "$SCRIPT" "$REF"
if ! grep -q "empty" "${TMP}/err"; then
  echo "FAIL: empty digest error did not say empty" >&2
  exit 1
fi
echo "PASS empty digest exits 1"

echo "All read_pushed_digest stub tests passed"
