# Backend deploy runbook

Workflow: "Deploy to numista.ai" (`.github/workflows/deploy-production.yml`).
Services: `numista-backend` and `numista-scan-service` in `us-central1`, project `studio-9101802118-8c9a8`.

This runbook is the guard rule for hands-off Cloud Run deploys. It does not change `passport_pdf_generator.py`, the BigQuery loader job, `tier_gatekeeper.py`, or `numista_backend/allowlist.txt`. That allowlist file is the Morgan document list. The auth allowlist is `_PUBLIC_PATHS` in `numista_backend/main.py`.

## Rule for manual revisions

A one-off or test revision on the live service must use `--no-traffic --tag <name>`.

Do not deploy a named template (`--revision` / a revision name with no `--revision-suffix`) onto the service that is serving traffic. A named template is what made later CI deploys reuse an old revision.

Do not promote with `--to-revisions`. Promotion is only:

```bash
gcloud run services update-traffic numista-backend \
  --to-latest \
  --remove-tags candidate \
  --region us-central1 \
  --project studio-9101802118-8c9a8
```

`--to-revisions` pins a named revision. The next verify step treats that pin as a failure.

Use `--update-env-vars` when changing one variable. Do not use `--set-env-vars`. It replaces the whole environment. Do not print Cloud Run environment values. Moving plaintext secrets into Secret Manager is a separate plan and is not part of this deploy.

## What CI does

`deploy-backend` and `deploy-scan-service` do not run on the weekly schedule. The schedule is a read-only drift check.

Each deploy job:

1. Warns if `spec.template.metadata.name` is set, or if traffic has a percent entry that is not `latestRevision`. It does not fail for that. `--revision-suffix` overrides the name. `--to-latest` on promote resets traffic. A leftover `candidate` tag is removed first. Removing a tag does not change percent traffic.
2. Builds the image, tags `:latest` and `:<git sha>`, and reads the digest. The stored value is `sha256:<hex>` (`${digest##*@}`).
3. Deploys that digest with `--no-traffic --tag candidate` and a unique `--revision-suffix` `g<sha7>-r<run>-a<attempt>`. Live traffic stays on the previous revision until promote.
4. Smokes the candidate tag URL. `scripts/resolve_candidate_url.sh` reads `gcloud run services describe --format=json` and selects the traffic entry whose tag is `candidate` (the `value()` filter does not). It retries, then falls back to the deploy log line `reached directly at https://candidate---...`. Backend smoke is `GET /api/version` (new git sha) and `GET /` (200). The backend has no `/health`. Scan service smoke is unauthenticated `GET /health` (200). There is no scan-service `/api/version` and no `GIT_SHA` env on that service.
5. Promotes with `--to-latest --remove-tags candidate` only.
6. Verifies the revision at 100% traffic. Digests are normalized with `${x##*@}`. Serving may equal the pushed digest or any child of that manifest list (Cloud Run reports the linux/amd64 image, Artifact Registry often reports the index). Any other digest fails. The image deployed is the linux/amd64 child when the push is a manifest list. Traffic must be a single 100% `latestRevision` target. Backend also checks `GET <status.url>/api/version`. That URL is the `*.run.app` URL, not `https://numista.ai/api/version`. If this post-promote check fails, traffic is set back to 100% on the revision recorded before deploy, and the job still fails.

`GET /api/version` is public, returns only `git_sha` and `service`, and sets `Cache-Control: no-store`.

Two backend deploys cannot run at once (`concurrency` group `deploy-backend`, `cancel-in-progress: false`). The scan service uses its own group, `deploy-scan-service`.

## Weekly drift check

Cron: Monday 15:17 UTC (`17 15 * * 1`). The job only runs on `schedule`. It does not deploy.

It compares the serving revision's normalized digest to, in order:

1. The digest artifact from the latest successful `deploy-backend` job (`backend-image-digest`).
2. The Artifact Registry `:latest` tag, also normalized with `${x##*@}`.

It does not compare against `GITHUB_SHA`. A schedule checkout of `main` can be a frontend or docs commit that never pushed a backend image.

The same verifier fails the check when traffic is split or pinned to a revision that is not latest. It does not call `/api/version` on the schedule.

## Rollback

Traffic only:

```bash
gcloud run services update-traffic numista-backend \
  --to-revisions numista-backend-00548-k54=100 \
  --region us-central1 \
  --project studio-9101802118-8c9a8
```

Use whichever revision is known good. A failed candidate never takes traffic, because the new revision is deployed with `--no-traffic` and traffic moves only at promote.

Code rollback is a revert of the merge commit. The service keeps serving the last promoted revision.

## Approval

Do not run this workflow from a throwaway branch. After the draft PR is scored, the merge approval is exactly:

```text
YES DEPLOY DEPLOY-HANDSOFF <sha8>
```

`<sha8>` is the first 8 characters of the scored head SHA.
