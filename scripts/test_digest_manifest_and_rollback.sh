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
SECRET_MARKER="super-secret-value-do-not-print"

cat > "${TMP}/gcloud" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
joined="$*"
printf '%s\n' "$joined" >> "${STUB_GCLOUD_LOG:?}"
if [[ "$joined" == *"update-traffic"* ]]; then
  printf '1\n' > "${STUB_UPDATED_FLAG:?}"
  if [[ "${STUB_UPDATE_FAIL:-}" == "1" ]]; then
    echo "update-traffic failed" >&2
    exit 1
  fi
  exit 0
fi
if [[ "$joined" == *"revisions describe"* ]]; then
  printf '%s\n' "${STUB_IMAGE_DIGEST-}"
  exit 0
fi
if [[ "$joined" == *"services describe"* && "$joined" == *"json(status.traffic)"* ]]; then
  if [[ -f "${STUB_UPDATED_FLAG}" && -n "${STUB_CONFIRM_JSON:-}" ]]; then
    printf '%s\n' "$STUB_CONFIRM_JSON"
  else
    printf '%s\n' "${STUB_TRAFFIC_JSON-}"
  fi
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
export STUB_UPDATED_FLAG="${TMP}/updated"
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
  rm -f "${STUB_UPDATED_FLAG}"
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

cat > "${TMP}/rollback-map.json" <<'EOF'
{"status":{"traffic":[
  {"revisionName":"numista-backend-00554-hws","percent":100,"tag":"","latestRevision":false},
  {"revisionName":"numista-backend-00472-roc","percent":0,"tag":"greysheet","latestRevision":false},
  {"revisionName":"numista-backend-00498-kek","percent":0,"tag":"p7gate","latestRevision":false},
  {"revisionName":"numista-backend-00516-4l5","percent":0,"tag":"canary","latestRevision":false},
  {"revisionName":"numista-backend-00562-xob","percent":0,"tag":"mf-preview","latestRevision":false}
]}}
EOF
export STUB_CONFIRM_JSON='{"status":{"traffic":[{"revisionName":"numista-backend-00554-hws","percent":100,"tag":""},{"revisionName":"numista-backend-00472-roc","percent":0,"tag":"greysheet"},{"revisionName":"numista-backend-00498-kek","percent":0,"tag":"p7gate"},{"revisionName":"numista-backend-00516-4l5","percent":0,"tag":"canary"},{"revisionName":"numista-backend-00562-xob","percent":0,"tag":"mf-preview"}]}}'
export STUB_IMAGE_DIGEST="$OTHER"
export STUB_UPDATE_FAIL=0
run_expect 1 bash "$WRAPPER" \
  --rollback-revision numista-backend-00554-hws \
  --traffic-map "${TMP}/rollback-map.json" \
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
if ! grep -q -- "--set-tags" "${STUB_GCLOUD_LOG}" || ! grep -q "greysheet=" "${STUB_GCLOUD_LOG}" || ! grep -q "canary=" "${STUB_GCLOUD_LOG}" || ! grep -q "p7gate=" "${STUB_GCLOUD_LOG}" || ! grep -q "mf-preview=" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: rollback did not keep the recorded tags" >&2
  echo "gcloud: $(cat "${STUB_GCLOUD_LOG}")" >&2
  exit 1
fi
if ! grep -q "rollback confirmed" "${TMP}/err"; then
  echo "FAIL: rollback did not confirm the target and tags" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS rollback path is invoked"
echo "PASS tag survival"

export STUB_CONFIRM_JSON='{"status":{"traffic":[{"revisionName":"numista-backend-00554-hws","percent":100,"tag":""},{"revisionName":"numista-backend-00516-4l5","percent":0,"tag":"canary"}]}}'
run_expect 1 bash "${ROOT}/scripts/rollback_traffic.sh" \
  --service numista-backend \
  --revision numista-backend-00554-hws \
  --traffic-map "${TMP}/rollback-map.json" \
  --region us-central1 \
  --project studio-9101802118-8c9a8
if ! grep -q "tag greysheet is missing" "${TMP}/err"; then
  echo "FAIL: missing tag was not reported" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS missing tag fails the rollback confirm"

export STUB_UPDATE_FAIL=1
run_expect 1 bash "${ROOT}/scripts/rollback_traffic.sh" \
  --service numista-backend \
  --revision numista-backend-00554-hws \
  --traffic-map "${TMP}/rollback-map.json" \
  --region us-central1 \
  --project studio-9101802118-8c9a8
if ! grep -q "update-traffic" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: failing update-traffic was not attempted" >&2
  exit 1
fi
if grep -q "rollback confirmed" "${TMP}/err"; then
  echo "FAIL: a failed update-traffic was treated as confirmed" >&2
  exit 1
fi
echo "PASS update-traffic failure during rollback"
export STUB_UPDATE_FAIL=0

run_expect 1 bash "$WRAPPER" \
  --rollback-revision "" \
  --traffic-map "${TMP}/rollback-map.json" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  -- \
  --service numista-backend \
  --digest "$LIST" \
  --child-digest "$CHILD" \
  --attempts 1
if grep -q "update-traffic" "${STUB_GCLOUD_LOG}"; then
  echo "FAIL: empty rollback revision still changed traffic" >&2
  exit 1
fi
if ! grep -q "No pre-promote revision" "${TMP}/err"; then
  echo "FAIL: empty rollback revision was not reported" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS empty rollback revision"

export STUB_IMAGE_DIGEST="$CHILD"
run_expect 0 bash "$WRAPPER" \
  --rollback-revision numista-backend-00554-hws \
  --traffic-map "${TMP}/rollback-map.json" \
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

children="$(bash "${ROOT}/scripts/manifest_list_digests.sh" --json-file "${TMP}/manifest.json")"
if [[ "$children" != "$CHILD" ]]; then
  echo "FAIL: attestation manifest was not filtered (got ${children})" >&2
  exit 1
fi
echo "PASS attestation manifests are filtered without --platform"

cat > "${TMP}/single.json" <<EOF
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json","config":{"mediaType":"application/vnd.oci.image.config.v1+json","digest":"${OTHER}","size":1},"layers":[{"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","digest":"${CHILD}","size":1}]}
EOF
single_platform="$(bash "${ROOT}/scripts/manifest_list_digests.sh" --platform linux/amd64 --json-file "${TMP}/single.json" || true)"
if [[ -n "$single_platform" ]]; then
  echo "FAIL: single-platform manifest was treated as a list (${single_platform})" >&2
  exit 1
fi
fallback="${single_platform:-$LIST}"
if [[ "$fallback" != "$LIST" ]]; then
  echo "FAIL: single-platform fallback did not use the pushed digest" >&2
  exit 1
fi
echo "PASS single-platform manifest falls back to the pushed digest"

STUB_TRAFFIC_JSON="$(cat <<EOF
{"status":{"traffic":[{"revisionName":"numista-backend-a","percent":60,"tag":"","latestRevision":false},{"revisionName":"numista-backend-b","percent":40,"tag":"","latestRevision":false}]},"spec":{"template":{"spec":{"containers":[{"env":[{"name":"SMTP_PASSWORD","value":"${SECRET_MARKER}"}]}]}}}}
EOF
)"
export STUB_TRAFFIC_JSON
run_expect 0 bash "$RECORD" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/split.json"
if [[ "$(tr -d '[:space:]' < "${TMP}/out")" != "numista-backend-a" ]]; then
  echo "FAIL: split traffic did not pick the largest untagged share" >&2
  echo "stdout: $(cat "${TMP}/out")" >&2
  exit 1
fi
if grep -q "$SECRET_MARKER" "${TMP}/out" "${TMP}/err" "${TMP}/split.json"; then
  echo "FAIL: secret value appeared in record output" >&2
  exit 1
fi
echo "PASS split traffic picks the largest untagged revision"
echo "PASS record output has no secret values"

export STUB_TRAFFIC_JSON='{"status":{"traffic":[{"revisionName":"numista-backend-a","percent":50,"tag":""},{"revisionName":"numista-backend-b","percent":50,"tag":""}]}}'
run_expect 1 bash "$RECORD" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/tie.json"
if ! grep -q "ambiguous" "${TMP}/err"; then
  echo "FAIL: tied traffic was not a closed failure" >&2
  exit 1
fi
echo "PASS tied traffic fails closed"

export STUB_TRAFFIC_JSON='{"status":{"traffic":[{"revisionName":"numista-backend-00472-roc","percent":0,"tag":"greysheet"}]}}'
run_expect 1 bash "$RECORD" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/tags-only.json"
if ! grep -q "no untagged revision" "${TMP}/err"; then
  echo "FAIL: tags-only traffic was not a closed failure" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
if ! grep -q "greysheet" "${TMP}/tags-only.json"; then
  echo "FAIL: tags-only failure did not keep the full map" >&2
  exit 1
fi
echo "PASS tags-only traffic records the map and fails closed"

export STUB_TRAFFIC_JSON='not-json'
run_expect 1 bash "$RECORD" \
  --service numista-backend \
  --region us-central1 \
  --project studio-9101802118-8c9a8 \
  --out "${TMP}/bad.json"
if ! grep -q "not JSON" "${TMP}/err"; then
  echo "FAIL: invalid traffic JSON was not reported" >&2
  exit 1
fi
if [[ -f "${TMP}/bad.json" ]] && grep -q "not-json" "${TMP}/bad.json"; then
  echo "FAIL: invalid describe body was written to the artifact" >&2
  exit 1
fi
echo "PASS invalid traffic describe fails closed"

echo "All digest manifest and rollback stub tests passed"
