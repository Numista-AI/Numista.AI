#!/usr/bin/env bash
# Print child digests of an OCI index or Docker manifest list.
# A single-platform image manifest has no children; this prints nothing and exits 0.
#
# Usage:
#   manifest_list_digests.sh --json-file FILE
#   manifest_list_digests.sh [--platform linux/amd64] IMAGE_REF
#
# --platform prints only the linux/amd64 image child (attestation manifests skipped).
# Without it, every child digest is printed, one per line.
# IMAGE_REF is registry/repo@sha256:<hex> or registry/repo:tag.
# Discovery order: docker buildx imagetools inspect --raw, docker manifest inspect,
# then the Artifact Registry HTTP manifest endpoint using gcloud's access token.
# The token is not printed.
set -euo pipefail

JSON_FILE=""
PLATFORM=""
REF=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json-file)
      JSON_FILE="${2:-}"
      shift 2
      ;;
    --platform)
      PLATFORM="${2:-}"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--platform linux/amd64] (--json-file FILE | IMAGE_REF)" >&2
      exit 2
      ;;
    *)
      REF="$1"
      shift
      ;;
  esac
done

parse_manifest() {
  PLATFORM_FILTER="$PLATFORM" python3 -c 'import json, os, sys
wanted = os.environ.get("PLATFORM_FILTER", "")
raw = sys.stdin.read()
if not raw.strip():
    sys.exit(0)
try:
    doc = json.loads(raw)
except Exception:
    sys.stderr.write("error: manifest document was not JSON\n")
    sys.exit(1)
manifests = doc.get("manifests") if isinstance(doc, dict) else None
if not isinstance(manifests, list):
    sys.exit(0)
found = []
for item in manifests:
    if not isinstance(item, dict):
        continue
    digest = str(item.get("digest") or "").strip()
    if len(digest) != 71 or not digest.startswith("sha256:"):
        continue
    annotations = item.get("annotations") or {}
    if not isinstance(annotations, dict):
        annotations = {}
    if annotations.get("vnd.docker.reference.type") == "attestation-manifest":
        continue
    platform = item.get("platform") or {}
    if not isinstance(platform, dict):
        platform = {}
    os_name = str(platform.get("os") or "")
    arch = str(platform.get("architecture") or "")
    if os_name == "unknown" or arch == "unknown":
        continue
    found.append((digest, os_name, arch))
if wanted:
    os_want, _, arch_want = wanted.partition("/")
    chosen = ""
    for digest, os_name, arch in found:
        if os_name == os_want and arch == arch_want:
            chosen = digest
            break
    if not chosen and found:
        chosen = found[0][0]
    if chosen:
        sys.stdout.write(chosen + "\n")
    sys.exit(0)
for digest, _os_name, _arch in found:
    sys.stdout.write(digest + "\n")
'
}

if [[ -n "$JSON_FILE" ]]; then
  if [[ ! -f "$JSON_FILE" ]]; then
    echo "error: manifest json file not found" >&2
    exit 1
  fi
  parse_manifest < "$JSON_FILE"
  exit 0
fi

if [[ -z "$REF" ]]; then
  echo "error: image ref or --json-file is required" >&2
  exit 2
fi

raw=""
if raw="$(docker buildx imagetools inspect --raw "$REF" 2>/dev/null)"; then
  :
fi
if [[ -z "$raw" ]]; then
  raw="$(docker manifest inspect "$REF" 2>/dev/null || true)"
fi
if [[ -z "$raw" ]]; then
  ref_no_digest="${REF%@*}"
  digest_part="${REF##*@}"
  host="${ref_no_digest%%/*}"
  repo_path="${ref_no_digest#*/}"
  if [[ "$digest_part" == "$REF" || "$host" == "$ref_no_digest" || -z "$repo_path" ]]; then
    exit 0
  fi
  token="$(gcloud auth print-access-token 2>/dev/null || true)"
  if [[ -n "$token" ]]; then
    raw="$(curl -fsS \
      -H "Authorization: Bearer ${token}" \
      -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json" \
      "https://${host}/v2/${repo_path}/manifests/${digest_part}" 2>/dev/null || true)"
  fi
fi

if [[ -z "$raw" ]]; then
  exit 0
fi
printf '%s' "$raw" | parse_manifest
