#!/usr/bin/env bash
# Read-only smoke for the bundled public catalog API.
# Retries each GET 3 times. SMOKE_RETRY_SLEEP overrides the 5s pause (tests use 0).
# No secrets are read or printed.
#
# Usage:
#   smoke_catalog_api.sh --base-url URL --expect-sha SHA [--expect-count-min N]
set -euo pipefail

BASE_URL=""
EXPECT_SHA=""
EXPECT_COUNT_MIN="5000"
MORGAN_NAC="NAC1.CN.US.1D.MORGANDOLL.1896.P.BASE.A"
EXPECTED_SLUG="1896-p-morgan-dollar"
RETRY_SLEEP="${SMOKE_RETRY_SLEEP:-5}"

usage() {
  echo "usage: smoke_catalog_api.sh --base-url URL --expect-sha SHA [--expect-count-min N]" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url)
      BASE_URL="${2:-}"
      shift 2
      ;;
    --expect-sha)
      EXPECT_SHA="${2:-}"
      shift 2
      ;;
    --expect-count-min)
      EXPECT_COUNT_MIN="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "${BASE_URL}" || -z "${EXPECT_SHA}" || -z "${EXPECT_COUNT_MIN}" ]]; then
  usage
fi

BASE_URL="${BASE_URL%/}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
BODY_DIR="${TMP}/bodies"
mkdir -p "${BODY_DIR}"
body_n=0

fail() {
  echo "error: $*" >&2
  exit 1
}

# Writes the HTTP 200 body to LAST_BODY. Runs in the current shell so every
# response file survives for the greysheet scan. Non-200 is retried 3 times.
fetch() {
  local url="$1"
  local attempt code
  body_n=$((body_n + 1))
  LAST_BODY="${BODY_DIR}/${body_n}.json"
  for attempt in 1 2 3; do
    code="$(curl -sS --max-time 20 -o "${LAST_BODY}" -w '%{http_code}' "${url}" || true)"
    if [[ "${code}" == "200" ]]; then
      return 0
    fi
    if [[ "${attempt}" -lt 3 ]]; then
      sleep "${RETRY_SLEEP}"
    fi
  done
  echo "error: GET ${url} returned ${code:-curl-failed}" >&2
  return 1
}

# A 200 from the previous revision is retried the same way a non-200 is:
# 3 attempts, SMOKE_RETRY_SLEEP seconds apart (default 5).
version_matched=0
version_attempt=1
while [[ "${version_attempt}" -le 3 ]]; do
  fetch "${BASE_URL}/api/version" || fail "GET /api/version was not 200"
  version_body="${LAST_BODY}"
  if python3 - "${version_body}" "${EXPECT_SHA}" << 'PY'
import json
import sys

path, expect = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as handle:
    data = json.load(handle)
if data.get("git_sha") != expect:
    sys.stderr.write("error: git_sha mismatch\n")
    sys.exit(1)
PY
  then
    version_matched=1
    break
  fi
  if [[ "${version_attempt}" -lt 3 ]]; then
    sleep "${RETRY_SLEEP}"
  fi
  version_attempt=$((version_attempt + 1))
done
if [[ "${version_matched}" != "1" ]]; then
  fail "git_sha did not match --expect-sha"
fi

fetch "${BASE_URL}/api/v1/catalog?limit=5" || fail "GET /api/v1/catalog was not 200"
list_body="${LAST_BODY}"
if ! python3 - "${list_body}" "${EXPECT_COUNT_MIN}" << 'PY'
import json
import sys

path, minimum = sys.argv[1], int(sys.argv[2])
with open(path, encoding="utf-8") as handle:
    data = json.load(handle)
count = data.get("count")
items = data.get("items")
if not isinstance(count, int) or count < minimum:
    sys.stderr.write("error: catalog count below minimum\n")
    sys.exit(1)
if not isinstance(items, list) or len(items) != 5:
    sys.stderr.write("error: catalog page did not contain 5 items\n")
    sys.exit(1)
PY
then
  fail "catalog count or page length"
fi

fetch "${BASE_URL}/api/v1/catalog?q=morgan&limit=5" || fail "GET morgan search was not 200"
morgan_list="${LAST_BODY}"
if ! python3 - "${morgan_list}" << 'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)
count = data.get("count")
if not isinstance(count, int) or count < 100:
    sys.stderr.write("error: morgan search count below 100\n")
    sys.exit(1)
PY
then
  fail "morgan search count"
fi

fetch "${BASE_URL}/api/v1/catalog/${MORGAN_NAC}" || fail "GET Morgan detail was not 200"
detail_body="${LAST_BODY}"
slug=""
if ! slug="$(python3 - "${detail_body}" "${MORGAN_NAC}" "${EXPECTED_SLUG}" << 'PY'
import json
import sys

path, nac, expected_slug = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, encoding="utf-8") as handle:
    data = json.load(handle)
if data.get("canonical_nac_code") != nac:
    sys.stderr.write("error: Morgan canonical_nac_code mismatch\n")
    sys.exit(1)
item = data.get("item") if isinstance(data.get("item"), dict) else {}
got = item.get("seo_slug")
if got != expected_slug:
    sys.stderr.write("error: Morgan seo_slug mismatch\n")
    sys.exit(1)
sys.stdout.write(str(got))
PY
)"; then
  fail "Morgan detail did not return ${EXPECTED_SLUG}"
fi

fetch "${BASE_URL}/api/v1/catalog/resolve?slug=${slug}" || fail "GET resolve was not 200"
resolve_body="${LAST_BODY}"
if ! python3 - "${resolve_body}" "${MORGAN_NAC}" << 'PY'
import json
import sys

path, nac = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as handle:
    data = json.load(handle)
if data.get("canonical_nac_code") != nac:
    sys.stderr.write("error: resolve canonical_nac_code mismatch\n")
    sys.exit(1)
PY
then
  fail "resolve canonical NAC"
fi

if ! python3 - "${BODY_DIR}" << 'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
for path in sorted(root.glob("*.json")):
    text = path.read_text(encoding="utf-8", errors="replace").lower()
    if "greysheet" in text:
        sys.stderr.write("error: response body contains greysheet\n")
        sys.exit(1)
PY
then
  fail "response body contains greysheet"
fi

echo "catalog smoke passed"
