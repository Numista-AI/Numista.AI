# SAG FULL-PLAN REVIEW — MICROSCOPE-P0 v1.0.1

**Reviewed artifact:** A1 — PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md  
**SHA-256 reviewed:** `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432`  
**Bytes / Lines:** 59765 / 386  
**Review date:** 15 November 2026  
**Reviewer:** Stand Alone Grok (SAG)  
**Disposition:** **PASS**  
**Score:** **97 / 100**

This is a fresh, independent full-plan review of the entire A1 artifact. It is not a confirmation of the CoS 98 PASS (A2) and does not rely on the prior v1.0 CoS 90 REVISE (A3) except as non-binding context for the errata. Material defects only (correctness, safety, permissions, execution). Cosmetic items are listed separately and do not affect the score.

---

## Summary

The plan correctly diagnoses the 14 Nov failures (wrong camera P0, agent detection/setting P1, quarantined installer with secrets), designs fixes for both the Desktop Agent and browser camera paths, closes the prior MF-1 through MF-4, and adds the required safety, test, and permission boundaries.

It honors all fixed product decisions (Q1–Q7, holds 41b8bd5f / 74611e05, no push to main, clean research base `ca4e3d33`, code-writing base `f684c3cf`). It is PLAN ONLY and grants no execution authority.

No CRITICAL findings. No MAJOR findings that prevent PASS. Residual items are MINOR or non-scoring.

---

## Findings by Severity

### CRITICAL
None.

### MAJOR
None.

### MODERATE
None.

### MINOR

1. **Token test seam limitation (L170, L241 / T-P0-24)**  
   The plan correctly requires a fresh token on every Scanner load and before start-scan/save, plus `getIdToken(forceRefresh: true)` on 401.  
   However, the existing `HttpAuthClient.tokenProviderOverride` is `Future<String?> Function()` and does not receive the `forceRefresh` argument. T-P0-24 can still assert that a rotated token is sent, but asserting the exact `forceRefresh: true` call requires a richer test seam at implementation time.  
   **Why not higher:** This is a testability note, not a product correctness or safety defect. The production path is specified correctly.  
   **Minimal fix:** At implementation, extend the test seam (or add a thin wrapper) so T-P0-24 can observe the forceRefresh flag. Document the seam limitation in the test comment.

2. **Monday old-agent residual is correctly stated but narrow (L210–214)**  
   With only the new web + old 14 Nov agent, labels are unavailable, choice survives page refresh but not agent restart, and autostart remains off. The plan states this clearly and does not over-promise.  
   **Why not higher:** Acceptable for a Monday local preview; the full fix requires the new exe (Y-rebuild + Y-install-local).  
   **Minimal fix:** None required. Optional: add one sentence in the FT-B update note that the old-agent case is explicitly a manual-pick fallback.

---

## Non-Scoring / Cosmetic

- Broken markdown table rows in §1 after the 15-commit list (noted in CoS A6). Does not affect executability.
- Some line citations are approximate (@f684 vs ca4e3d33); evidence appendix is sufficient.
- A few paraphrases of existing UI strings (e.g., Chrome Allow sentence) are close but not byte-exact. Non-material.

---

## Confirmation of Full Review

- Entire A1 (386 lines) was read.  
- SHA-256 of the extracted A1 matches the packet claim: `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432`.  
- All workstreams (A camera picker, B detection/status/token, C clean installer + coming-soon), the Monday runbook, numbered tests T-P0-1…26, YES lines, rollback, risks, and evidence appendix were reviewed.  
- Prior CoS scores (A2, A3) were treated as non-binding supplements only.

---

## Why This Scores 97 (and not 100)

The plan is complete and safe. The two MINOR items above are residual testability and documentation nits that do not affect correctness, safety, or the permission model. Closing them would make the plan 100, but they are not required for PASS.

---

## Requirements for Score of 100

1. In §4.2 and T-P0-24, add one sentence: “At implementation, extend `tokenProviderOverride` (or add a wrapper) so the test can observe whether `forceRefresh: true` was requested.”  
2. (Optional polish) In §4.4, add a single clause that the FT-B script update must explicitly call out the old-agent manual-pick case.

No other changes are required for a 100 score.

---

## Disposition

**PASS** — Score 97 / 100. No CRITICAL findings. The plan may proceed to Eric’s typed build YES after this SAG result.  

This review grants no build, deploy, merge, upload, or other execution authority. Every mutating step still requires its own exact YES line as written in A1 §10.

---

*End of SAG review. Plan only.*
