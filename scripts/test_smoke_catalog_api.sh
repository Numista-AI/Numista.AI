#!/usr/bin/env bash
# Offline stub-curl tests for scripts/smoke_catalog_api.sh.
# Does not call production or gcloud.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT}/scripts/smoke_catalog_api.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

MORGAN="NAC1.CN.US.1D.MORGANDOLL.1896.P.BASE.A"
SHA="abc123def456"
BASE="http://catalog.test"

cat > "${TMP}/curl" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
out=""
url=""
prev=""
for arg in "$@"; do
  if [[ "${prev}" == "-o" ]]; then
    out="${arg}"
  elif [[ "${arg}" == http://* || "${arg}" == https://* ]]; then
    url="${arg}"
  fi
  prev="${arg}"
done
if [[ -z "${out}" || -z "${url}" ]]; then
  echo "stub curl missing -o or url: $*" >&2
  exit 97
fi

code="200"
body="{}"
kind="other"
case "${url}" in
  */api/version) kind="version" ;;
  */resolve*) kind="resolve" ;;
esac
if [[ "${url}" == *'/api/v1/catalog?limit=5' ]]; then
  kind="list"
elif [[ "${url}" == *'/api/v1/catalog?q=morgan&limit=5' ]]; then
  kind="search"
elif [[ "${url}" == *'/api/v1/catalog/NAC1.'* ]]; then
  kind="detail"
fi

version_body="$(printf '{"git_sha":"%s"}' "${STUB_SHA}")"
list_body='{"count":5339,"limit":5,"offset":0,"items":[{},{},{},{},{}]}'
search_body='{"count":142,"limit":5,"offset":0,"items":[{},{},{},{},{}]}'
detail_body="$(printf '{"canonical_nac_code":"%s","canonical_slug":"1896-p-morgan-dollar","item":{"nac_code":"%s","seo_slug":"1896-p-morgan-dollar"}}' "${STUB_NAC}" "${STUB_NAC}")"
resolve_body="$(printf '{"canonical_nac_code":"%s","item":{"seo_slug":"1896-p-morgan-dollar"}}' "${STUB_NAC}")"

case "${SMOKE_CASE}" in
  pass)
    case "${kind}" in
      version) body="${version_body}" ;;
      list) body="${list_body}" ;;
      search) body="${search_body}" ;;
      detail) body="${detail_body}" ;;
      resolve) body="${resolve_body}" ;;
      *) body="${detail_body}" ;;
    esac
    ;;
  count0)
    if [[ "${kind}" == "version" ]]; then
      body="${version_body}"
    else
      body='{"count":0,"limit":5,"offset":0,"items":[]}'
    fi
    ;;
  wrongsha)
    body='{"git_sha":"not-the-sha"}'
    ;;
  stalesha)
    case "${kind}" in
      version)
        hits="${STUB_HITS_FILE}"
        n=0
        if [[ -f "${hits}" ]]; then
          n="$(tr -cd '0-9' < "${hits}")"
          n="${n:-0}"
        fi
        n=$((n + 1))
        printf '%s' "${n}" > "${hits}"
        if [[ "${n}" -lt 3 ]]; then
          body='{"git_sha":"stale-revision"}'
        else
          body="${version_body}"
        fi
        ;;
      list) body="${list_body}" ;;
      search) body="${search_body}" ;;
      detail) body="${detail_body}" ;;
      resolve) body="${resolve_body}" ;;
      *) body="${detail_body}" ;;
    esac
    ;;
  morgan404)
    case "${kind}" in
      version) body="${version_body}" ;;
      list) body="${list_body}" ;;
      search) body="${search_body}" ;;
      *)
        code="404"
        body='{"detail":"CATALOG_ITEM_NOT_FOUND"}'
        ;;
    esac
    ;;
  resolve404)
    case "${kind}" in
      resolve)
        code="404"
        body='{"detail":"CATALOG_ITEM_NOT_FOUND"}'
        ;;
      version) body="${version_body}" ;;
      list) body="${list_body}" ;;
      search) body="${search_body}" ;;
      *) body="${detail_body}" ;;
    esac
    ;;
  greysheet)
    case "${kind}" in
      version) body="$(printf '{"git_sha":"%s","note":"greysheet"}' "${STUB_SHA}")" ;;
      list) body="${list_body}" ;;
      search) body="${search_body}" ;;
      detail) body="${detail_body}" ;;
      resolve) body="${resolve_body}" ;;
      *) body="${detail_body}" ;;
    esac
    ;;
  *)
    echo "unknown SMOKE_CASE" >&2
    exit 98
    ;;
esac

printf '%s' "${body}" > "${out}"
printf '%s' "${code}"
EOF
chmod +x "${TMP}/curl"

export PATH="${TMP}:${PATH}"
export SMOKE_RETRY_SLEEP=0
export STUB_SHA="${SHA}"
export STUB_NAC="${MORGAN}"

run_expect() {
  local expected="$1"
  shift
  set +e
  "$@" >"${TMP}/out" 2>"${TMP}/err"
  local rc=$?
  set -e
  if [[ "${rc}" != "${expected}" ]]; then
    echo "FAIL: expected exit ${expected} got ${rc} for: $*" >&2
    echo "stdout: $(cat "${TMP}/out")" >&2
    echo "stderr: $(cat "${TMP}/err")" >&2
    exit 1
  fi
}

export SMOKE_CASE=pass
run_expect 0 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
echo "PASS catalog smoke"

export SMOKE_CASE=count0
run_expect 1 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "count" "${TMP}/err"; then
  echo "FAIL: count 0 did not report a count error" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS count 0"

export SMOKE_CASE=wrongsha
run_expect 1 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "git_sha" "${TMP}/err"; then
  echo "FAIL: wrong sha did not report git_sha" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS wrong sha"

export SMOKE_CASE=stalesha
export STUB_HITS_FILE="${TMP}/version-hits"
rm -f "${STUB_HITS_FILE}"
run_expect 0 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "git_sha mismatch" "${TMP}/err"; then
  echo "FAIL: stale sha was not retried" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS stale sha retries"

export SMOKE_CASE=morgan404
run_expect 1 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "404" "${TMP}/err"; then
  echo "FAIL: missing Morgan did not report 404" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS missing Morgan"

export SMOKE_CASE=resolve404
run_expect 1 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "resolve" "${TMP}/err"; then
  echo "FAIL: resolve 404 did not report resolve" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS resolve 404"

export SMOKE_CASE=greysheet
run_expect 1 bash "${SCRIPT}" --base-url "${BASE}" --expect-sha "${SHA}"
if ! grep -q "greysheet" "${TMP}/err"; then
  echo "FAIL: greysheet body was not rejected" >&2
  echo "stderr: $(cat "${TMP}/err")" >&2
  exit 1
fi
echo "PASS greysheet in body"
