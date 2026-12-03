#!/usr/bin/env bash
# Warn when a Cloud Run service has a named template or a non-latest traffic pin.
# Plan PLAN_DEPLOY_BACKEND_HANDSOFF v1.1 section 4.7.
#
# Does not fail the deploy for those conditions. The deploy's --revision-suffix
# overrides a named template, and promote --to-latest resets traffic.
# A leftover `candidate` tag is removed so this run can apply --tag candidate.
# Removing a tag does not change percent traffic.
#
# Never prints service env vars. The describe projection omits the container env,
# and the parser only emits the template name, revision name, and percent.
#
# Usage: predeploy_state_check.sh --service NAME [--region REGION] [--project PROJECT]
set -euo pipefail

usage() {
  echo "Usage: $0 --service NAME [--region REGION] [--project PROJECT]" >&2
  exit 2
}

SERVICE=""
REGION="us-central1"
PROJECT="studio-9101802118-8c9a8"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      SERVICE="${2:-}"
      shift 2
      ;;
    --region)
      REGION="${2:-}"
      shift 2
      ;;
    --project)
      PROJECT="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage
      ;;
  esac
done

if [[ -z "$SERVICE" || -z "$REGION" || -z "$PROJECT" ]]; then
  echo "error: --service, --region, and --project are required" >&2
  exit 2
fi

json="$(gcloud run services describe "$SERVICE" \
  --region "$REGION" \
  --project "$PROJECT" \
  --format='json(spec.template.metadata.name,spec.traffic,status.traffic)')"

records="$(printf '%s' "$json" | python3 -c '
import json, sys
try:
    doc = json.load(sys.stdin)
except Exception:
    sys.stderr.write("error: service describe was not JSON\n")
    sys.exit(1)

def clean(value):
    return str(value or "").replace("\n", "").replace("\t", "").strip()

spec = doc.get("spec") or {}
template = spec.get("template") or {}
meta = template.get("metadata") or {}
name = clean(meta.get("name"))
if name:
    sys.stdout.write(
        "WARN\tspec.template.metadata.name is set (%s); revision-suffix on deploy overrides it\n" % name
    )

saw_pin = False

def consider(entries):
    global saw_pin
    for entry in entries or []:
        if not isinstance(entry, dict):
            continue
        try:
            percent = int(entry.get("percent") or 0)
        except (TypeError, ValueError):
            percent = 0
        latest = bool(entry.get("latestRevision"))
        if percent > 0 and not latest and not saw_pin:
            rev = clean(entry.get("revisionName")) or "(unnamed)"
            sys.stdout.write(
                "WARN\tnon-latest traffic pin %s at %s%%; --to-latest on promote resets traffic\n" % (rev, percent)
            )
            saw_pin = True

consider(spec.get("traffic"))
status = doc.get("status") or {}
consider(status.get("traffic"))

has_tag = False
for entry in status.get("traffic") or []:
    if isinstance(entry, dict) and entry.get("tag") == "candidate":
        has_tag = True
        break
sys.stdout.write("CANDIDATE\t%s\n" % ("yes" if has_tag else "no"))
')"

candidate="no"
warned=0
while IFS=$'\t' read -r kind rest; do
  case "$kind" in
    WARN)
      printf '::warning::%s\n' "$rest"
      warned=1
      ;;
    CANDIDATE)
      candidate="$rest"
      ;;
    "")
      ;;
    *)
      echo "error: unexpected state-check record" >&2
      exit 1
      ;;
  esac
done <<< "$records"

if [[ "$warned" -eq 0 ]]; then
  echo "Pre-deploy state check: no named template and no non-latest traffic pin."
fi

if [[ "$candidate" == "yes" ]]; then
  echo "::warning::Removing leftover candidate tag; percent traffic is unchanged"
  gcloud run services update-traffic "$SERVICE" \
    --remove-tags candidate \
    --region "$REGION" \
    --project "$PROJECT"
fi
