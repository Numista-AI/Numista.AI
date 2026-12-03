#!/usr/bin/env bash
# Stubbed gh/gcloud tests for scripts/resolve_expected_digest.sh.
# Proves the weekly check uses the last deploy artifact, then :latest,
# and never the schedule event's GITHUB_SHA.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/resolve_expected_digest.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HEX_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
HEX_B="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
IMAGE="us-central1-docker.pkg.dev/studio-9101802118-8c9a8/cloud-run-source-deploy/numista-backend:latest"
SCHEDULE_SHA="cccccccccccccccccccccccccccccccccccccccc"

cat > "${TMP}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
printf '%s\n' "$joined" >> "${STUB_GH_LOG:?}"
if [[ "$1" == "run" && "$2" == "list" ]]; then
  printf '%s\n' "4242"
  exit 0
fi
if [[ "$1" == "run" && "$2" == "view" ]]; then
  printf '%s\n' "${STUB_JOB_CONCLUSION:-success}"
  exit 0
fi
if [[ "$1" == "run" && "$2" == "download" ]]; then
  if [[ "${STUB_DOWNLOAD_FAIL:-}" == "1" ]]; then
    echo "artifact missing" >&2
    exit 1
  fi
  dir=""
  prev=""
  for arg in "$@"; do
    if [[ "$prev" == "--dir" ]]; then
      dir="$arg"
    fi
    prev="$arg"
  done
  mkdir -p "$dir"
  printf '%s\n' "${STUB_ARTIFACT_DIGEST:?}" > "${dir}/digest.txt"
  exit 0
fi
echo "unexpected gh invocation: $joined" >&2
exit 1
EOF
cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
printf '%s\n' "$joined" >> "${STUB_GCLOUD_LOG:?}"
if [[ "${STUB_GCLOUD_FAIL:-}" == "1" ]]; then
  exit 1
fi
printf '%s\n' "${STUB_GCLOUD_DIGEST-}"
EOF
cat > "${TMP}/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker should not be called" >&2
exit 99
EOF
chmod +x "${TMP}/gh" "${TMP}/gcloud" "${TMP}/docker"

export PATH="${TMP}:${PATH}"
export STUB_GH_LOG="${TMP}/gh.log"
export STUB_GCLOUD_LOG="${TMP}/gcloud.log"
export READ_DIGEST_ATTEMPTS=1
export READ_DIGEST_SLEEP=0
export GITHUB_SHA="$SCHEDULE_SHA"

if grep -q 'GITHUB_SHA' "$SCRIPT"; then
  echo "FAIL: resolve_expected_digest.sh references GITHUB_SHA" >&2
  exit 1
fi

run_expect() {
  local expected="$1"
  shift
  : > "${STUB_GH_LOG}"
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
  if grep -q "$SCHEDULE_SHA" "${TMP}/out" "${TMP}/err" "${STUB_GCLOUD_LOG}"; then
    echo "FAIL: schedule GITHUB_SHA was used" >&2
    exit 1
  fi
}

export STUB_DOWNLOAD_FAIL=0
export STUB_JOB_CONCLUSION=success
export STUB_ARTIFACT_DIGEST="sha256:${HEX_A}"
export STUB_GCLOUD_FAIL=1
run_expect 0 bash "$SCRIPT" \
  --workflow deploy-production.yml \
  --job-name "Build & Deploy Backend (Cloud Run)" \
  --artifact backend-image-digest \
  --image "$IMAGE"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "sha256:${HEX_A}" ]]; then
  echo "FAIL: artifact digest was not selected" >&2
  exit 1
fi
if [[ -s "${STUB_GCLOUD_LOG}" ]]; then
  echo "FAIL: gcloud was called even though the artifact existed" >&2
  exit 1
fi
echo "PASS artifact digest preferred over :latest and GITHUB_SHA"

export STUB_DOWNLOAD_FAIL=1
export STUB_GCLOUD_FAIL=0
export STUB_GCLOUD_DIGEST="us-central1-docker.pkg.dev/p/r/numista-backend@sha256:${HEX_B}"
run_expect 0 bash "$SCRIPT" \
  --workflow deploy-production.yml \
  --job-name "Build & Deploy Backend (Cloud Run)" \
  --artifact backend-image-digest \
  --image "$IMAGE"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "sha256:${HEX_B}" ]]; then
  echo "FAIL: :latest fallback digest was not normalized" >&2
  exit 1
fi
if ! grep -q -- ":latest" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: fallback did not describe the :latest tag" >&2
  echo "log: $(cat "${STUB_GCLOUD_LOG}")" >&2
  exit 1
fi
echo "PASS fallback to :latest"

export STUB_GCLOUD_FAIL=1
run_expect 1 bash "$SCRIPT" \
  --workflow deploy-production.yml \
  --job-name "Build & Deploy Backend (Cloud Run)" \
  --artifact backend-image-digest \
  --image "$IMAGE"
echo "PASS no artifact and no :latest exits 1"

echo "All resolve_expected_digest stub tests passed"
