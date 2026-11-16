# SAG FULL-PLAN REVIEW — MICROSCOPE-P0 v1.0.1

**Reviewer:** Stand Alone Grok (SAG)
**Artifact Evaluated:** A1, `PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md`
**SHA-256 Confirmed:** `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432`
**Evaluation Scope:** Full plan review (not just the v1.0.1 diff).

## 1. Score and Disposition
**Score:** 88 / 100
**Disposition:** **REVISE**

*Note: A PASS requires ≥95 and zero CRITICAL findings. This plan contains one CRITICAL defect regarding HTTP timeouts blocking the core feature.*

## 2. Findings by Severity

### CRITICAL (-10)
*   **L214-L215:** "Switch `HardwareService.startScan`, `confirmFlip` and `addToCollection` to the existing local HTTPS routes... with the same 2s/3s timeouts."
*   **L204-L208 / L215-L217 / L290:** The capture path now calls the backend `POST /api/identify_coin_photo` endpoint (which the plan acknowledges has an "existing 28s cap" at L290) and the plan disables the Firestore watcher fallback for production clean builds (L215-L217). 
*   **Why it is material:** The plan shifts the long-running Gemini API calls into the Desktop Agent's local request handlers (`/start-scan`, `/confirm-flip`), but simultaneously mandates keeping the existing 2- to 3-second Flutter HTTP timeouts. If the Firestore watcher is disabled in production and the UI relies on the synchronous HTTP response from the agent, the Flutter HTTP client will abort the request after 3 seconds—long before the 15–28 second Gemini process finishes. This guarantees a 100% failure rate for all scans in production.
*   **Minimal Fix:** Instruct the developer to increase the timeouts in `HardwareService.startScan`, `confirmFlip`, and `addToCollection` (e.g., to 35-45 seconds) to accommodate the new synchronous Gemini AI network budget wrapping the local HTTPS routes. 

### MODERATE (-2)
*   **L270-L272:** `T-P0-24` asserts that `getIdToken(forceRefresh: true)` is used after a 401, referencing `HttpAuthClient.tokenProviderOverride` at `http_auth_client.dart:15`. 
*   **Why it is material:** As noted in the A2 CoS supplement (which I am independently validating), the existing `tokenProviderOverride` seam is typed as `Future<String?> Function()` and does not accept a boolean parameter. The test cannot be written as designed without changing the test seam, which the plan does not explicitly authorize.
*   **Minimal Fix:** Explicitly authorize widening the test seam signature in `http_auth_client.dart` to `Future<String?> Function({bool forceRefresh})` so the mock can intercept and verify the refresh flag.

### MINOR (Non-Scoring / Cosmetic)
*   **L241:** The runbook states "Do not uninstall it on Monday without that YES." While safe, keeping the old agent (with bundled secrets and no autostart) running alongside the new web preview creates potential cross-contamination if the ports collide or if the old agent intercepts the new web UI requests. Since it's a controlled laptop preview, this is just an operational advisory.
*   **L254 / L282:** The `devices[]` index constraint is handled well (T-P0-26), but the plan relies heavily on standard string matching ("jiusion", "tomlov") which is fragile if OEMs change their descriptor strings. Relying on this without VID/PID fallback is acceptable for a P0 hotfix, but should be tracked for future robustness.

## 3. Review Confirmation
I confirm I have read and evaluated the entirety of artifact A1 (386 lines, 59765 bytes), independently of the previous v1.0 score and v1.0.1 diff. The fixed product decisions and context from the 14 Nov test were strictly honored. No execution, build, or deploy permission is granted by this review.