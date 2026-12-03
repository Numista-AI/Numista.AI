#!/usr/bin/env bash
# Stubbed tests: manifest-list child is accepted, an unrelated digest fails,
# and a failed post-promote verify rolls traffic back to the recorded revision.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFY="${ROOT}/scripts/verify_serving_digest.sh"
WRAPPER="${ROOT}/scripts/verify_or_rollback.sh"
RECORD="${ROOT}/scripts/record_serving_traffic.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

LIST="sha256:8063d6795cd3b7f8feb220fda0ab2dd76a99098e88fd5861624c08e102d2cb2e"
CHILD="sha256:9caf215115a13dcf34c56d49f7e1cd0b98b8b42c27e33c8e8c422488b78a34f0"
OTHER="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SCAN_CHILD="sha256:a68bade0aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
printf '%s\n' "$joined" >> "${STUB_GCLOUD_LOG:?}"
if [[ "$joined" == *"update-traffic"* ]]; then
  exit 0
fi
if [[ "$joined" == *"revisions describe"* ]]; then
  printf '%s\n' "${STUB_IMAGE_DIGEST-}"
  exit 0
fi
if [[ "$joined" == *"services describe"* && "$joined" == *"json(status.traffic)"* ]]; then
  printf '%s\n' "${STUB_TRAFFIC_JSON-}"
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
export STUB_SERVICE_JSON='{"status":{"url":"https://numista-backend-test-uc.a.run.app","traffic":[{"revisionName":"numista-backend-test","percent":100,"latestRevision":true}]}}'

cat > "${TMP}/manifest.json" <<EOF
{"manifests":[
  {"digest":"${CHILD}","mediaType":"application/vnd.oci.image.manifest.v1+json","platform":{"architecture":"amd64","os":"linux"}},
  {"digest":"sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","mediaType":"application/vnd.in-toto+json","platform":{"architecture":"unknown","os":"unknown"},"annotations":{"vnd.docker.reference.type":"attestation-manifest"}}
]}
EOF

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
    echo "gcloud: $(cat "${STUB_GCLOUD_LOG}")" >&2
    exit 1
  fi
}

export STUB_IMAGE_DIGEST="us-central1-docker.pkg.dev/studio-9101802118-8c9a8/cloud-run-source-deploy/numista-backend@${CHILD}"
run_expect 0 bash "$VERIFY" \
  --service numista-backend \
  --digest "$LIST" \
  --manifest-json "${TMP}/manifest.json" \
  --attempts 1
if ! grep -q "$CHILD" "${TMP}/out"; then
  echo "FAIL: child match did not report the serving digest" >&2
  exit 1
fi
echo "PASS manifest list vs child match"

platform="$(bash "${ROOT}/scripts/manifest_list_digests.sh" --platform linux/amd64 --json-file "${TMP}/manifest.json")"
if [[ "$platform" != "$CHILD" ]]; then
  echo "FAIL: linux/amd64 child was not selected (got ${platform})" >&2
  exit 1
fi
echo "PASS platform digest is the linux/amd64 child"

export STUB_IMAGE_DIGEST="$OTHER"
run_expect 1 bash "$VERIFY" \
  --service numista-backend \
  --digest "$LIST" \
  --child-digest "$CHILD" \
  --attempts 1
if ! grep -q "$OTHER" "${TMP}/err" || ! grep -q "$LIST" "${TMP}/err"; then
  echo "FAIL: unrelated digest error did not name both digests" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
if ! grep -q "not a manifest-list child" "${TMP}/err"; then
  echo "FAIL: unrelated digest was not rejected as a non-child" >&2
  exit 1
fi
echo "PASS unrelated digest fails"

export STUB_IMAGE_DIGEST="$OTHER"
run_expect 1 bash "$WRAPPER" \
  --rollback-revision numista-backend-00554-hws \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  -- \
  --service numista-backend \
  --digest "$LIST" \
  --child-digest "$CHILD" \
  --attempts 1
if ! grep -q "update-traffic" "${STUB_GCLOUD_LOG}" || ! grep -q -- "--to-revisions numista-backend-00554-hws=100" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: rollback was not invoked with the pre-promote revision" >&2
  echo "gcloud: $(cat "${STUB_GCLOUD_LOG}")" >&2
  exit 1
fi
if ! grep -q "Rolling back" "${TMP}/err"; then
  echo "FAIL: rollback was not reported" >&2
  exit 1
fi
echo "PASS rollback path is invoked"

export STUB_IMAGE_DIGEST="$CHILD"
run_expect 0 bash "$WRAPPER" \
  --rollback-revision numista-backend-00554-hws \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  -- \
  --service numista-backend \
  --digest "$LIST" \
  --child-digest "$CHILD" \
  --attempts 1
if grep -q "update-traffic" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: rollback ran after a matching digest" >&2
  exit 1
fi
echo "PASS matching digest does not roll back"

export STUB_TRAFFIC_JSON='{"status":{"traffic":[{"revisionName":"numista-backend-00554-hws","percent":100,"latestRevision":false},{"revisionName":"numista-backend-00472-roc","percent":0,"tag":"greysheet"}]}}'
run_expect 0 bash "$RECORD" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/traffic.json"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "numista-backend-00554-hws" ]]; then
  echo "FAIL: 100% revision was not recorded" >&2
  echo "stdout: $(cat "${TMP}/out")" >&2
  exit 1
fi
if ! grep -q "pre-promote traffic: numista-backend-00554-hws=100" "${TMP}/err"; then
  echo "FAIL: traffic map was not logged" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS pre-promote traffic map records numista-backend-00554-hws"

export STUB_TRAFFIC_JSON='{"status":{"traffic":[{"revisionName":"numista-scan-service-00375-ndv","percent":100,"latestRevision":false}]}}'
run_expect 0 bash "$RECORD" \
  --service numista-scan-service \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/scan-traffic.json"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "numista-scan-service-00375-ndv" ]]; then
  echo "FAIL: scan revision was not recorded" >&2
  exit 1
fi
if ! grep -q "numista-scan-service-00375-ndv=100" "${TMP}/err"; then
  echo "FAIL: scan traffic map was not logged" >&2
  exit 1
fi
echo "PASS pre-promote traffic map records numista-scan-service-00375-ndv"

# SCAN_CHILD is documented as the shape of a second service's platform digest.
if [[ ${#SCAN_CHILD} -ne 71 ]]; then
  echo "FAIL: fixture digest length" >&2
  exit 1
fi

echo "All digest manifest and rollback stub tests passed"
