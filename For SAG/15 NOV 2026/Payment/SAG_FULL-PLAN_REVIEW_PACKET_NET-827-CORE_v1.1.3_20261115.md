# SAG MANUAL FULL-PLAN REVIEW PACKET — NET-827 CORE Webhook / Entitlement Plan v1.1.3

Prepared 2026-11-15 (America/New_York) by a documentation-only packet preparer. The preparer is not a plan writer, not a gate and not a scorer. This is a local file for manual upload by the owner into a fresh chat; nothing has been submitted anywhere.

## 1. Purpose and exact artifact under review
- **Purpose:** an independent full-plan SAG review of the NET-827 CORE webhook / entitlement plan v1.1.3.
- **Exact artifact under review:** A1, `PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1.3_CODE-WRITING_20261115.md`, SHA-256 `1dc3dfb00028194b56e5f508bdb52290a90e9b6578cd8ac837b8148fd9cacfa5`, 334673 bytes, 3349 lines. Line anchors (L#) refer to A1's own lines (line 1 = first line after A1's BEGIN marker).
- **Review type:** a fresh, independent FULL-PLAN review of A1 as a whole. It is not a review of only the v1.1.2→v1.1.3 diff, and not a confirmation of any earlier score. **There was no SAG on v1.1.2.** The last filed SAG pass in this line is v1.1.1 (SHA-256 `73d55380277a5328b3acde22280a37fd9c6421586a32549fd998c1832723c229`, 98/100 PASS, Eric paste t2767u, 12 Nov 2026). This SHA therefore also carries the unscored MF-1 errata written in v1.1.2, as well as C2-ESTATE. A v1.1.3-diff-only review would not cover MF-1.
- **Pass bar:** an explicit PASS requires a score ≥95 AND no CRITICAL finding. A score ≥95 is not automatically a PASS; a REVISE at any score is acceptable if you find a material defect. Any CRITICAL finding means REVISE, whatever the arithmetic says. No score or outcome is expected.
- **Material defects only** (correctness, safety, permissions, execution). Cosmetic or presentation points are non-scoring. List them separately if at all; they are not grounds for REVISE.

## 2. Fixed product decisions (binding context; do not reopen)
These are already decided by the founder, or by CoS in the scope Eric delegated (t2734u). Judge whether the plan under review honors them; do not propose changing them.
- **Lifetime Family Estate** is a one-time $500 purchase. It uses Stripe Checkout `mode=payment` and never expires. It is revoked only on a full refund or a lost dispute. Cancelling a subscription never drops Estate.
- Estate gets unlimited coins and at least Gold's allowance on every item.
- After a Lifetime purchase, the in-app notice is that the existing subscription stays active. Never auto-cancel or auto-refund a subscription because of a Lifetime purchase.
- In the app, Estate access goes only to accounts that bought the $500 Lifetime Family Estate (`is_lifetime_family_estate`). Copper, Silver, Platinum and Gold are denied.
- `@numista.ai` gets Estate only through an explicit staff allowlist, never a domain match.
- The Dart Estate gate must fail closed on error, timeout, null or missing profile, or unknown state.
- Guests must sign in before buying.
- Non-US buyers are not blocked.
- The clean base for new work is commit `ca4e3d33`. The Server Beta Allowance + Free 10 build tip is `d132da60`. Never use `a3d7dca2` (it contains held commits `c547b7a0`, `c294fd3c` and `76ffca1a`).
- Hold `41b8bd5f`: no go-live, main merge, live keys or backend deploy without Eric's scoped YES.
- Hold `74611e05`: never deploy `c547b7a0`.
- No push to `main`. `main` stays at `9f04550a`.
- **This packet is PLAN ONLY.** A SAG pass authorizes no build, deploy, merge, live keys, Stripe live, or other execution. Building still needs Eric's own typed, scoped YES after CoS and SAG pass on this same plan SHA.

## 2a. Required errata (non-scoring; to be stated in Eric's YES)
The CoS decision under t2734u is that the staff allowlist is **`eric@numista.ai` only**. A1 (E-allow / §9.5) leaves membership as an open Eric decision and says the constant "can start empty until Eric names the staff accounts." That is incomplete relative to the decision, but it is fail-closed (an empty list grants no staff access) and invents no client-writable field and no rules change. **It is a required errata line, not a scored defect.** Do not treat this incompleteness as a material defect and do not require a v1.1.4 for it. The errata is to be stated in Eric's typed YES: the allowlist is `eric@numista.ai` only; it does not start empty; membership is not an open decision. Tests still inject their own set and must not depend on the production name. CoS's recommended YES clause (A2; a SAG pass still authorizes no build) includes `staff allowlist eric@numista.ai only`.

## 3. Supplements (they do not bind you)
- **A2** is the Chief of Staff's v1.1.3 score: 100/100 PASS on this same A1 SHA (same attempt as v1.1 / v1.1.1 / v1.1.2; errata are not a new attempt). SHA-256 `fddff94059911b7c9906638f2c0a5800ec17bcc3b51385e517bd4f9aaba1e90c`. It is a CoS score only. It is NOT a SAG score, not a terminal dual pass, and it does not bind you.
- **A3** is the Code Reviewer MF-1 review of the already-landed C1+C2 delta at `64a7f110` (15 Nov 2026): MUST-FIX, 1 Major, 0 Blocker. SHA-256 `3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559`. v1.1.2 wrote the MF-1 errata in response; v1.1.3 accepts that text unchanged. There was no SAG on v1.1.2, so review MF-1 as part of this full-plan pass.
- **A4** is the v1.1.1→v1.1.3 change summary (including that there was no SAG on v1.1.2), for regression context only.
Score independently. Do not adopt or average the CoS score. Your review is not a new plan attempt and grants no execution, build, deploy or other permission.

## 4. Requested output (concise)
1. Integer score /100 and an explicit disposition: PASS or REVISE.
2. Findings by severity (CRITICAL / MAJOR / MODERATE / MINOR), each with A1 line numbers (L#), why it is material if it counts, and the minimal fix. Only material defects count toward the score. List any CRITICAL findings.
3. Confirmation that you reviewed the full A1, with the exact A1 SHA-256 you reviewed.

## 5. Byte-exact embedding and extraction rule
Each artifact appears between a line `<<<BEGIN ARTIFACT id=… sha256=… bytes=… lines=… path=…>>>` and a line `<<<END ARTIFACT id=…>>>`. The artifact's exact bytes begin immediately after the newline that ends the BEGIN line and run for exactly `bytes` bytes; the END line begins immediately after them. No escaping or transformation was applied (UTF-8, LF). `lines` counts newline characters. There are exactly 4 artifacts.

| ID | Role | Source path | SHA-256 | Bytes | Lines |
|---|---|---|---|---|---|
| A1 | Plan v1.1.3 — EXACT ARTIFACT UNDER REVIEW | `/workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1.3_CODE-WRITING_20261115.md` | `1dc3dfb00028194b56e5f508bdb52290a90e9b6578cd8ac837b8148fd9cacfa5` | 334673 | 3349 |
| A2 | CoS score v1.1.3 — 100/100 PASS (supplement; CoS only, NOT SAG; not binding) | `/workspace/net827-core/COS_SCORE_NET827-CORE_v1.1.3_100_PASS_20261115.md` | `fddff94059911b7c9906638f2c0a5800ec17bcc3b51385e517bd4f9aaba1e90c` | 13389 | 81 |
| A3 | Code Reviewer MF-1 review of C1+C2 at 64a7f110 — MUST-FIX, 1 Major (supplement; not under review) | `/workspace/net827-core/CODE_REVIEW_NET827-CORE_C1C2_64a7f110_20261115.md` | `3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559` | 10406 | 75 |
| A4 | Change summary v1.1.1 → v1.1.3, including that there was no SAG on v1.1.2 (supplement; not under review) | `/workspace/net827-core/CHANGE_SUMMARY_NET827-CORE_v1.1.1_to_v1.1.3_20261115.md` | `83acda0ef2caf566e46db20d04bf7abcabb46ab4ac985a1e6533cee83ee0720f` | 11261 | 82 |


## A1 — Plan v1.1.3 — EXACT ARTIFACT UNDER REVIEW

<<<BEGIN ARTIFACT id=A1 sha256=1dc3dfb00028194b56e5f508bdb52290a90e9b6578cd8ac837b8148fd9cacfa5 bytes=334673 lines=3349 path=/workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1.3_CODE-WRITING_20261115.md>>>
# PLAN — NET-827 CORE: Stripe webhook grant/revoke + `revoke_paid_tier` + `enforce_entitlement` — v1.1.3 (Code Writing, 15 Nov 2026) — errata on v1.1.2 (2eb8bec6…3162) per CoS Estate-access decision

PLAN ONLY. No code written, no branch created, no app tests run, no deploy, no Stripe, Firebase, Firestore, gcloud or Cloud Run call. Only read-only `git show / grep / ls-tree / rev-parse / merge-base` on base `ca4e3d33` were used. I also did one read-only `pip download` of the three pinned SDK wheels into `/tmp/wheels`, plus an offline probe of the Stripe SDK with a dummy secret (Appendix E-SDK). Holds `41b8bd5f` and `74611e05` stay in force. main stays `9f04550a`. A score from CoS or SAG authorizes nothing. Building needs Eric's own typed, scoped YES.

Split piece: NET-827 CORE (webhook / entitlement). Attempt 2 of 10, writer try 2 of 4 (v1.1 revises v1.0 after CoS 93 REVISE). The exhausted NET-827 monolith (v1.9.4 / v1.10 / v1.11) is used **only as reference** and is not revised.

**v1.1 inputs (all verified this turn, Appendix V1):**
- v1.0 plan `ccf7d1ed29e475053a70fee280ab9554a20bc92d4b57978947f3e7787e76bf24` (1,691 lines).
- CoS score v1.0, 93 REVISE: `/workspace/net827-core/COS_SCORE_NET827-CORE_v1.0_93_REVISE_20261112.md`, SHA-256 `3bfd144ebb0e92259eaf799eeb7aa89cf85e1c492aa329889d9fb9d233d98311`. Required fixes F1–F4 and item 5 (its §6) are applied.
- Argon verify review `/workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md`, SHA-256 `5ee0896751bb8c33b9ff9c4134d2934cc86bd6074d69993d8e1fc1259206d648` (matches 5ee08967…6d648). Its M1 (L160) is cross-checked in §16.2; CoS addendum items A-a, A-b, A-c are applied.
- **Code Review of the Server Allowance build (PASS) at tip `d132da60`** (branch `server-beta/allowance-free10-ca4e3d33`, box worktree `/workspace/server-beta/wt-allowance-free10-ca4e3d33`): `/workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md`, SHA-256 `826b066cdd46a8661ac66554d576edd61a6ddc5918b316a0fc49f156793a9c5e` (matches 826b066c…9c5e; Appendix C, C0). Its carry-forward conditions C-1..C-3 (review L110-114) are folded in as go-live conditions (§15.1, tests T81-T91).
- **Eric's own decision E-1** (message `t2747u`, 11:20 AM ET, 12 Nov 2026), quoted exactly: **"Make 'Lifetime Family Estate' a one time $500 purchase"**. This **replaces** the CoS ruling on §14 Q2 ("sell only Copper, Silver, Platinum and Gold"). It is Eric's decision, not a CoS ruling. Applied in §5.3, §5.8, §8, §9.2 and §15.

**Decisions recorded in this header (CoS score §4 and §5, 12 Nov 2026; Eric E-1 above):**
- **§14 answers, decided by CoS under Eric's 12 Nov delegation:** Q1 Yes (Auth outage → 503 / retry); **Q2 Yes, then REPLACED by Eric E-1 (t2747u)**: Lifetime Family Estate is sold as a one-time $500.00 USD purchase; Q3 Yes (unmatched renewal → keep tier, flag for review); Q4 Yes, interim (portal plan switches ignored and flagged; portal plan-switching stays disabled in Stripe settings, which is Eric's change); Q5 Yes (mixed-case coin folders uncounted, accepted minor).
- **Q6 and Q7 answers (CoS, 12 Nov 2026), recorded here:**
  - **Q6 — UNLIMITED coins for the $500 Lifetime Family Estate.** Basis: Eric's own decision, 29 Oct 2026, 6:50 PM ET (NET-646): "Estate and family_estate holders are treated as Gold"; Gold is unlimited per Eric on 10 Nov. So `family_estate` is at least Gold on every item (bigger wins): coins `None` (replaces 2,500), dailies 1,500 / 750 (already ≥ Gold's 500 / 250). Applied in §4 ladder note, §5.8.3, §9.2 (T40, T66, T71), §9.3 (SA P8 rows).
  - **Q7 — decided by CoS under the t2734u delegation:** after a Lifetime purchase, if the account has an active subscription, the app shows: "You now have Lifetime access. Your [Gold] subscription is still active; you can cancel it in Manage Subscription." — `[Gold]` is the actual active tier's display name — with a link to the portal cancel. **Never auto-cancel or refund.** Planned as a server flag (§7, §5.8.1) plus the named Dart dependency DART-LIFETIME-NOTICE (§15), tests T78-T80.
- **M rulings (CoS):** M1 GRANTED (core is the single definer of `load_entitlement_profile`, `enforce_entitlement`, `_validate_relock_uid`; P1 STOPs if `def` count ≠ 1 or text differs from P1 L250-332). M2 GRANTED (`RevokeResult`; core passes `res.revoked_owner_keys` to `_relock_hook`; any P1 call unpacks it and treats `RevokeEmailUnresolved` as retry). M3 NOTED (rules deny-all `:334-337`, `_serverOnlyKeys` `:85` at ca4e3d33; RX re-anchors, now GL-RX). M4 GRANTED (P1 replaces `_relock_hook` body; STOP if `def _relock_hook` ≠ 1 or default body not verbatim). M5 NOTED. M6 CONFIRMED (SA v1.2 absent at ca4e3d33; B1 stands). M7 ACCEPTED. M8 ACCEPTED (exactly 3 SA rows). **M9 ACCEPTED with condition**: `PURCHASABLE_TIERS` is the single source and the checkout-create sibling asserts `set(PURCHASABLE) == set(PURCHASABLE_TIERS)`; under E-1 the set now has five names (§5.3, T74). M10 ACCEPTED, binding on all siblings (no `.get` on raw SDK objects; `.to_dict()` at entry, now also `Subscription.retrieve`). M11 SOUND with conditions (F1, F3, U3, TIER-KEY-AUDIT), all carried into §15.

**v1.1.1 = errata only on v1.1** (`58a50e1ad8f55ee35b3d0e50570f2182c8c230c91fc716dbbfa894a2c6d5a2c1`, 267,558 B, 2,910 lines) per CoS score 96 PASS `/workspace/net827-core/COS_SCORE_NET827-CORE_v1.1_96_PASS_20261112.md`, SHA-256 `344a418b4112819699b661944f69046e4928acbc519aa2fc23d6de0cfd0b3616` (§4 BC-1..BC-3 and observations O1-O7; its §6 step 1). Both SHAs verified this turn (Appendix E, E0). Nothing else changed: every line not named in the table below is byte-identical to v1.1 (unified diff: `/workspace/net827-core/DIFF_v1.1_to_v1.1.1.patch`). Read-only `git show` / `git grep` / `rev-parse` only; no code, branch, tests, Stripe, Firebase or gcloud.

### v1.1 → v1.1.1 diff table (errata)
| # | CoS item | Section | Old text (v1.1) | New text (v1.1.1) |
|---|---|---|---|---|
| E-0 | header | title, this block | "— v1.1 (Code Writing, 12 Nov 2026)" | "— v1.1.1 (Code Writing, 12 Nov 2026) — errata on v1.1 (58a50e1a…a2c1) per CoS score 344a418b…", plus this block and table |
| E-1 | **BC-1** (N1, MAJOR) | §10 N3 GL-RX list | "… **plus `family_group_id` (…) = 21 keys**: `tier`, … **`family_group_id`**." | "… plus `family_group_id` (…) **plus the three daily-usage counter keys (v1.1.1 BC-1) = 24 keys**: …, **`family_group_id`**, **`deepdive_count`**, **`invoice_scan_count`**, **`last_usage_date`**." |
| E-2 | BC-1 | §10 N3, new bullet after the "email-doc dual-write" bullet | (none) | "(v1.1.1, BC-1) The C-3 transaction reads and writes `deepdive_count`, `invoice_scan_count` and `last_usage_date` on `users/{user_identifier}` …; until RX ships a signed-in user can reset the daily allowance (T92). No app code writes these keys (Appendix E, E1)…" |
| E-3 | BC-1 | §15 GL-RX row | "gains the full v1.11 20-key list **plus `family_group_id`** (21 keys, §10 N3, C-3) … `test.each` over the keys) must include `power_user` and `family_group_id` … and `creation_timestamp`" | "gains the full v1.11 20-key list **plus `family_group_id`** (C-3) **and `deepdive_count`, `invoice_scan_count`, `last_usage_date`** (v1.1.1 BC-1) (**24 keys**, §10 N3) … must include all 24 keys, in particular `power_user`, `family_group_id`, `deepdive_count`, `invoice_scan_count` and `last_usage_date` … and `creation_timestamp`, and the client reset of the daily counters (BC-1, T92)" |
| E-4 | BC-1 | §15.1 C-3 "Is `family_group_id` …" bullet | "GL-RX now has 21 keys (§10 N3, §15)." | "GL-RX now has 21 keys (§10 N3, §15); v1.1.1 BC-1 adds `deepdive_count`, `invoice_scan_count` and `last_usage_date`, for **24 keys**." |
| E-5 | BC-1 + BC-3 | §15.1 C-3 "Tests:" line | "**T89** (old body overshoots on the same fake; strict xfail), … RX side: the GL-RX rules test includes `power_user` and `family_group_id`." | "**T89** (labelled verbatim copy of d132da60 `:367-420` overshoots on the same fake; plain passing negative control, no xfail; BC-3), …, **T92** (client counter reset, RX-dependent; BC-1). RX side: the GL-RX rules test includes all 24 keys, in particular `power_user`, `family_group_id`, `deepdive_count`, `invoice_scan_count` and `last_usage_date`." |
| E-6 | BC-1 | §9.2, new row **T92** after T91 | (none) | T92 "BC-1: daily counters are RX-dependent", written like T55 (see row) |
| E-7 | BC-1 | §9.4 C4 | "tests T78-T84, T87-T91" | "tests T78-T84, T87-T92" |
| E-8 | BC-1 | new Appendix E (E1) | (none) | grep of the three field names at ca4e3d33 and d132da60 with file:line; 0 hits in `numista_mobile/lib` and both rules files |
| E-9 | **BC-2** (N2) | §8 `_create_lifetime_checkout` code block | `for key in (user_uid, user_email):                  # one lifetime per account` / `snap = db.collection("users").document(key).get()` / `if snap.exists and (snap.to_dict() or {}).get("is_lifetime_family_estate") is True:` / `raise HTTPException(status_code=409, …)` | `if has_lifetime_flag(db, user_uid, user_email):     # one lifetime per account; v1.1.1 BC-2: the key is read in tier_gatekeeper only` / `raise HTTPException(status_code=409, detail={"error": "already_lifetime"})` |
| E-10 | BC-2 | §8, new bullet after the code block | (none) | "(v1.1.1, BC-2) The 409 check is `tier_gatekeeper.has_lifetime_flag` … `payment_routes.py` never names `is_lifetime_family_estate`, so T72's grep stays 0 … imports …". The fallback (narrow the grep to write patterns) is **not used**: the helper is a 10-line read-only function with no new dependency, so it is feasible |
| E-11 | BC-2 | §6.2 code block (interface list) | (none) | `lifetime_flag_set(profile) -> bool` and `has_lifetime_flag(db, uid, email) -> bool` with docstrings, after `LifetimeGrantRefused` |
| E-12 | BC-2 | §7 response keys | "`lifetime_family_estate` (bool, from the merged profile flag)" | "`lifetime_family_estate` (bool, `lifetime_flag_set(profile)` on the merged profile; v1.1.1 BC-2, so the route never names the key)" |
| E-13 | BC-2 | §9.2 T65 | "409 `already_lifetime`; `Session.create` not called" | adds: the 409 comes from `tier_gatekeeper.has_lifetime_flag` (spy called once with `(fdb, "uid_P", "p@x.com")`); unit cases for the helper |
| E-14 | BC-2 | §9.2 T72 grep gate | "… = 0 and in `tier_gatekeeper.py` the write sites are only inside the lifetime grant helper and `revoke_lifetime_purchase`" | adds "(v1.1.1 BC-2: holds because the §8 409 check calls `has_lifetime_flag`); the read-only helpers `lifetime_flag_set` / `has_lifetime_flag` are reads, not write sites" |
| E-15 | BC-2 | §9.4 C1 v1.1 placement | "`_fresh_email`, the `create_upgrade_checkout_session` guard" | "`_fresh_email`, (v1.1.1 BC-2) `lifetime_flag_set`, `has_lifetime_flag`, the `create_upgrade_checkout_session` guard" |
| E-16 | **BC-3** (N3) | §9.1 contention model | "A hook `after_read` (a `threading.Barrier(n)` in T88/T89) holds all threads after their first read so they read the same version before any commit — deterministic contention, no sleeps." | same sentence without "after their first read", plus "**(v1.1.1 BC-3) Where the barrier fires:** T88 — on each thread's first **transactional** read of the counter doc …; T89 — on each thread's first **non-transactional** read, the profile read …" |
| E-17 | BC-3 | §9.2 T88 | "with a barrier after the read" | "with the barrier on each thread's first transactional read of the counter doc (§9.1)" |
| E-18 | BC-3 | §9.2 T89 | "run the d132da60 body (read `:411`, `Increment` `:416`) … marked `xfail(strict=True)` so it fails loudly if the old body ever comes back as the implementation" | plain, passing negative control on a labelled verbatim copy of `git show d132da60:numista_backend/tier_gatekeeper.py` `:367-420` (quoted in Appendix E, E3; SHA-256 of the 54 lines `a81cf759…2e44`); asserts the overshoot; **no xfail** |
| E-19 | O2 | §7 T62 text and §9.2 T62 | "… called from a non-event-loop thread (`threading.current_thread() is not threading.main_thread()`)" / "all observed off the main thread" | **Choice: compare thread ids.** Each callee records `threading.get_ident()`; the route body's id is recorded by a spy on `routes.payment_routes.get_user_tier` (runs on the event loop after the `await`); every callee id ≠ the route body's id. The main-thread assertion is dropped (it passes without `run_in_threadpool` under `TestClient`'s portal thread) |
| E-20 | O3 | §11.1 I-16 | "(P1 already handles `[]` for uid-only beta refunds, L168)" | "(P1's signature accepts it: `customer_ids: Optional[Iterable[str]]`, P1 L524-530 — `def relock_after_revoke(` L524, `customer_ids` L528; Appendix E, E5)" |
| E-21 | O4 | §15.1 C-3 code block | `except ValueError as e: … raise UsageUnavailable() from e` only | **Choice: wrap.** adds `except google_api_exceptions.GoogleAPIError as e: raise UsageUnavailable() from e` (api_core 2.30.2 `exceptions.py:63`), so the existing docstring ("… or Firestore failed; caller answers 503") is now true |
| E-22 | O4 | §6.2 imports | "… and `from typing import Any, Dict, List, NamedTuple, Optional, Tuple`." | adds "(v1.1.1 O4) `from google.api_core import exceptions as google_api_exceptions` (`GoogleAPIError` at `exceptions.py:63`, google-api-core 2.30.2, Appendix E, E4)" |
| E-23 | O4 | §9.2 T90 | "→ `UsageUnavailable`; route maps to 503; counter unchanged" | "→ `UsageUnavailable`; also a non-`Aborted` `google.api_core.exceptions.ServiceUnavailable` on the transactional read → `UsageUnavailable` (O4); counter unchanged. The route-level 503 is the sibling gate GL-503-CALLERS (§15); no route in this piece calls the function" |
| E-24 | O4 | §15 go-live table, new row **GL-503-CALLERS** | (none) | every production caller of `check_and_enforce_coin_limit` / `check_and_increment_daily_usage` maps `UsageUnavailable` and `AuthFactsUnavailable` to 503 "try again"; callers by grep at d132da60: **none in production** (Appendix E, E4) |
| E-25 | O5 | §5.8.1 step 2 | "`tier = md.target_tier.lower()`" | "`tier = (md.get("target_tier") or "").lower()` (as §5.4; malformed metadata → `failed tier_not_purchasable`, not a 500 retry loop)" |
| E-26 | O6 | §9.0 and §9.2 T50 | (none) | legacy `numista_backend/test_tier_gatekeeper.py` is **excluded**: not run (it deletes real docs, SA plan §6.3 L846), text-only edits (SA B-2/B-3); C-1 makes its email-keyed calls raise `ValueError` |
| E-27 | O7 | §4A.5 scope, §15 TIER-KEY-AUDIT row | "… backfill plan if non-zero" | adds the count of user docs still carrying the Aug backfill's `stripe_tier: 'family_estate'` (`upgrade_beta_testers_to_estate.py:134,145,156,168`, Appendix E, E6) |
| E-28 | — | §16, new last line | (none) | pointer to this table |
| E-29 | — | new Appendix E | (none) | errata evidence: script and verbatim output |

**Not changed (noted for CoS):** §0 L50's plain-English "can no longer be fooled" wording and §15.1's "Two simultaneous requests can't both …" paragraph are left as in v1.1 (CoS N1 says the claim holds for concurrency only); BC-1 lists three fix items and none of them edits those lines. The P1 plan `4530e3f6…2133` is at `/workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md` (not in `/workspace/net827-p1/`, which holds the P1 SAG review and CoS readiness only); SHA verified there.

**v1.1.2 = errata only on v1.1.1** (`73d55380277a5328b3acde22280a37fd9c6421586a32549fd998c1832723c229`, 308,497 B, 3,224 lines) per CoS instruction to write a DIFF-ONLY patch after the C3 stop (build record `/workspace/net827-core/BUILD_RECORD_NET827-CORE_v1.1.1_d132da60_20261112.md`, SHA-256 `711ecc5416c8bbf625ad3b53e33fa64d578899fabf9f6ce4d294b1046470bec5`) **and** Code Reviewer MUST-FIX MF-1 (`/workspace/net827-core/CODE_REVIEW_NET827-CORE_C1C2_64a7f110_20261115.md`, SHA-256 `3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559`, verified this turn). v1.1.1 CoS score 100 PASS `/workspace/net827-core/COS_SCORE_NET827-CORE_v1.1.1_100_PASS_20261112.md`, SHA-256 `ed4acda059aa4bd6930995abb7a9c402591b8ccbd20753964fda7115460498bc` (OBS-1: record the L5 fix on this header touch). SHAs verified this turn. Nothing else changed: every line not named in the table below is byte-identical to v1.1.1 (unified diff: `/workspace/net827-core/DIFF_v1.1.1_to_v1.1.2.patch`). Plan only. The worktree `/workspace/net827-core/wt-core-d132da60` stays at `64a7f110`, read-only, clean. No code, commit, push, deploy, Stripe, Firebase or gcloud. Two throwaway `/tmp` runs, both deleted: (1) the SA test file for the new R7; (2) T21 + T21b only, red-first against 64a7f110.

### v1.1.1 → v1.1.2 diff table (errata)
| # | CoS item | Section | Old text (v1.1.1) | New text (v1.1.2) |
|---|---|---|---|---|
| E-0 | header | title, this block | "— v1.1.1 (Code Writing, 12 Nov 2026) — errata on v1.1 (58a50e1a…a2c1) per CoS score 344a418b…" | "— v1.1.2 (Code Writing, 15 Nov 2026) — errata on v1.1.1 (73d55380…c229) per CoS C3-stop instruction and Code Reviewer MF-1 (3f0da996…7559)", plus this block and table |
| E-OBS-1 | **OBS-1** (v1.1.1 CoS 100 PASS, clerical) | header L5 | (v1.1) "Attempt 1 of 10, writer try 2 of 4 (v1.1 revises v1.0 after CoS 93 REVISE)." | Already applied in v1.1.1 as "Attempt 2 of 10, writer try 2 of 4 (v1.1 revises v1.0 after CoS 93 REVISE)." The v1.1.1 E-table had no row for this O1 edit (E-0 named only the title). Unchanged in v1.1.2; recorded here because the header is touched. Same attempt: errata are not a new attempt. |
| E-a | C3 stop (a) | §9.3 `fake_db` fixture | "Exact edits in `tests/test_server_beta_allowance.py`; nothing else changes:"; fixture at `:28-37` patches only `tier_gatekeeper.db` | The SA `fake_db` fixture also patches `routes.payment_routes.db`. Quoted from 64a7f110 `tests/test_server_beta_allowance.py:28-37` (identical at d132da60). Applied in **C3** with the §7 own lookup, not in the already-landed C1 P1/P8/P9/R12 edits. |
| E-b | C3 stop (b) | §9.3 R7 | `test_R7_loader_raises_503` (`:417-420` at 64a7f110) patches `routes.payment_routes.get_user_profile` with `side_effect=AuthFactsUnavailable('x')` and expects 503 | Fault is injected on the new §7 path: `patch('routes.payment_routes._own_status', side_effect=AuthFactsUnavailable('x'))`; still expects 503. `_own_status` is the plan §7 helper (not in 64a7f110 until C3). Applied in **C3** with §7, because the patch target must exist. |
| E-ev | evidence | this block | (none) | C3 throwaway (fixture unchanged): 7 failed / 46 passed, R1/R2/R4/R5/R10/R12/R13 return `family_estate` (`C3_CONFLICT_pytest_SA.log`, SHA-256 `0dafda0166b73a25c01ac24bb725375bffa34be60b5c30603b6231c02a3c42a8`). Same code with dual-patch fixture: 53 passed (`C3_CONFLICT_pytest_SA_dualpatch.log`, SHA-256 `ef2bb23bca04999341c8b9470dabb8e0778ec92ed6a688785d7d937355d3eed5`). v1.1.2 R7 proof (throwaway `/tmp` copy of 64a7f110 + §7 route + dual-patch + new R7, then deleted): new R7 passes (503 from `_own_status`); old `get_user_profile` patch with healthy Auth returns 200, not 503; 54 passed in that one run (53 SA + the throwaway negative control). Log: `/workspace/net827-core/R7_PROOF_v1.1.2_pytest_SA.log`, SHA-256 `6d6bf91e3a3663dc6b8efa31b99b7ccda54afab4d8967cf6c984d4904ccd8a93`. Worktree left at 64a7f110, clean. |
| E-e | **MF-1** (Code Reviewer MUST-FIX, Major; 3f0da996…7559) | §6.2 `revoke_paid_tier` rule 2 | "Inside the transaction, read every `users/{D}` and `entitlements/{D}` … **Guard:** skip `users/{D}` … iff `entitlements/{D}` exists with a non-empty `stripe_subscription_id` that is ≠ `revoked_subscription_id`." | Guard runs **once per account**, not per doc. When `uid` is valid, read `entitlements/{uid}` once (entitlements are keyed by uid only). If it holds a non-empty `stripe_subscription_id` ≠ `revoked_subscription_id`, skip **every** rule-1a doc of that uid (`users/{uid}`, `users/{email_lc}`, `users/{raw}`) and any rule-1c sweep hit whose id is one of those emails; log `revoke_skip_other_sub`; `guard_skipped=True`. |
| E-e2 | MF-1 | §9.2 new row **T21b** after T21 | (none) | T21b: both the uid and email docs present; `entitlements/{uid}.stripe_subscription_id="sub_2"`; cancel / revoke sub_1 → neither doc changes; event `done` with `review_required` and `review_reasons` containing `revoke_skip_other_sub`. Red-first against 64a7f110. |
| E-e3 | MF-1 | §5.6 step 7 | "`done`, plus `review_required` / `review_reasons` from `rel` when true (P1 L144)." | Also, if `res.guard_skipped`: `review_required=True` and append `revoke_skip_other_sub` to `review_reasons` (same on the full-refund / lost-dispute paths that call `revoke_paid_tier`). |
| E-e4 | MF-1 | §9.4 new **C2-MF1** | (none) | A follow-up commit on 64a7f110, before C3: the rule-2 guard, the §5.6 review flag, and T21b (unit + webhook). Already-landed C1/C2 are not rewritten. |
| E-e-ev | MF-1 evidence | this block | (none) | Guard at `tier_gatekeeper.py:790-800`, caller `payment_routes.py:569`, at 64a7f110. Red-first throwaway (copy of 64a7f110 + T21b only, then deleted): existing T21 unit and webhook **passed**; T21b unit failed `assert res.revoked_owner_keys == []` with `['x@x.com']`; T21b webhook failed `assert fdb.doc("users/x@x.com")["stripe_tier"] == "estate"` with `None` (event still 200 / `done`). Log: `/workspace/net827-core/T21b_RED_FIRST_64a7f110_pytest.log`, SHA-256 `325ced77d9ccfdf3fb7cd968bf71343d8cdb8bdd2b0c41974b38759c9380edf1`. Worktree left at 64a7f110, clean. |

**Non-gating notes (not fixed in v1.1.2).** From the same Code Review (G1, C-3 / G3, G5). They do not change any other section of this plan and they are not build work in C2-MF1 or C3/C4:

- **G1, pricing:** at tip, and under C3 as already planned, checkout create still charges $4.99/mo for any subscription tier, or $29/yr for estate and family_estate (`payment_routes.py:50-51` at d132da60 and 64a7f110). Do not deploy C1–C4 until the checkout-create sibling uses per-tier server-side Stripe Price IDs. The webhook (or `decide_grant`) should also check that the session's price ID maps to `target_tier`, so a wrong price can never grant a higher tier.
- **C-3 / GL-RX:** `power_user` and `family_group_id` are still client-writable on users docs. Closing that needs Eric's rules YES (GL-RX, already in §15; v1.1.1 BC-1 also adds the daily counters). Not done in this errata.
- **Dart Estate gate (G5):** `estate_planning_screen.dart` `onError` still sets `family_estate`, so the gate fails open (A-a, Dart sibling DART-ESTATE-GATE). Separately, `_hasEstateAccess` also grants access for `pro` (Copper) and any `@numista.ai` email. Eric should confirm whether Copper is meant to get Estate access.

**v1.1.3 = errata only on v1.1.2** (`2eb8bec6b1c20ca29ee5eb20ca468dcda223e552869b7182c70c6ed999a13162`, 321,640 B, 3,283 lines) per a CoS decision in the scope Eric delegated: in the app, Estate access goes only to accounts that bought the $500 Lifetime Family Estate; Copper, Silver, Platinum and Gold do not get it; `@numista.ai` staff may keep it only via an explicit staff allowlist, never a domain match; the Dart Estate gate must fail closed on error or unknown state. The MF-1 approach is accepted. G1 per-tier price IDs remain a deploy gate. Plan only. The worktree `/workspace/net827-core/wt-core-d132da60` stays at `64a7f110`, read-only, clean. No code, commit, push, deploy, Stripe, Firebase or gcloud. Flutter and Dart SDKs are not installed on the box, so the new tests were not run here. Nothing else changed: every line not named in the table below is byte-identical to v1.1.2 (unified diff: `/workspace/net827-core/DIFF_v1.1.2_to_v1.1.3.patch`). L5 (Attempt 2 of 10, writer try 2 of 4) is unchanged; errata are not a new attempt.

### v1.1.2 → v1.1.3 diff table (errata)
| # | CoS item | Section | Old text (v1.1.2) | New text (v1.1.3) |
|---|---|---|---|---|
| E-0 | header | title, this block | "— v1.1.2 (Code Writing, 15 Nov 2026) — errata on v1.1.1 (73d55380…c229) per CoS C3-stop instruction and Code Reviewer MF-1 (3f0da996…7559)" | "— v1.1.3 (Code Writing, 15 Nov 2026) — errata on v1.1.2 (2eb8bec6…3162) per CoS Estate-access decision", plus this block and table |
| E-CoS | **CoS decision** (Eric's delegation) | this block, §9.5 | v1.1.2 G5 note asked Eric whether Copper is meant to get Estate; DART-ESTATE-GATE was a Dart sibling | Estate access in the app is only for accounts that bought the $500 Lifetime Family Estate (`is_lifetime_family_estate`). Copper (`pro`), Silver (`numismatist`), Platinum (`dealer`) and Gold (`estate`) do not get it. `@numista.ai` staff may keep it only via an explicit staff allowlist, never a domain match. The Dart gate must fail closed on error, timeout, null profile or unknown state. MF-1 is accepted as written in v1.1.2. G1 per-tier price IDs remain a deploy gate. |
| E-scope | CoS decision | §2 | DART-ESTATE-GATE listed under OUT (Dart sibling) | C2-ESTATE is IN this piece: the Dart Estate gate and its tests. `refreshEntitlement`, DART-LIFETIME-NOTICE and the `stripe_service.dart:11` comment stay OUT. |
| E-gate | CoS decision | §9.5, §15 DART-ESTATE-GATE | `_hasEstateAccess` (`estate_planning_screen.dart:141-148` at 64a7f110, identical at ca4e3d33) grants `family_estate`, `estate` (Gold), `pro` (Copper), `_isLifetime`, `_isAiQc`, `_isBetaTester`, or `_uid.endsWith('@numista.ai')`. `onError` (`:181-182`) sets `_subscriptionTier = 'family_estate'` (fail open). | Access is true only for `is_lifetime_family_estate == true` or an exact hit on the staff allowlist. Fail closed on error / timeout / null or missing profile. Domain match, Gold, Copper, beta and AI-QC no longer grant. |
| E-allow | staff allowlist (open decision) | §9.5 | (none) | No existing Estate staff field. Do not invent a client-writable users-doc key. Do not reuse `AuthService.isAdmin` (`auth_service.dart:43`, still a domain match). Proposed default: a code constant of exact lower-cased emails and/or Firebase uids, injected in tests; no rules YES. Who is on the list is an open decision for Eric. Alternatives (custom claim, or a server-only config doc) also need a decision; a config doc that denies client reads would need Eric's own rules YES. |
| E-tests | CoS decision | §9.5 T-ESTATE-1..8 | (none) | Red-first tests: Copper, Silver, Platinum and Gold denied; $500 Lifetime granted; staff allowlist hit granted; `@numista.ai` email not on the allowlist denied; error, timeout or null profile denied. |
| E-commit | CoS decision | §9.4 | C2-MF1 then C3 | **C2-ESTATE** after C2-MF1 and before C3. |
| E-g1 | G1 (unchanged policy) | notes | G1 is a non-gating note in v1.1.2 | Restated: G1 per-tier Price IDs, plus a webhook check that the price ID matches the tier, remain a deploy gate. Not implemented in C2-ESTATE. |
| E-mf1 | MF-1 accepted | §6.2 rule 2, T21b, C2-MF1 | already in v1.1.2 | No change to the MF-1 text. CoS accepts the approach. |

**Non-gating / open (v1.1.3).** G1 remains a deploy gate (see E-g1). C-3 / GL-RX is unchanged from v1.1.2. The staff-allowlist membership list is an open decision (E-allow). SUBACCOUNT-TIER-READER stays a sibling: the server family-subaccount limit (`subaccount_routes.py:46-85`) still reads `stripe_tier or tier` and treats anything other than `free`/`pro` as unlimited; it is cited, not rewritten, in C2-ESTATE.

---

## 0. Plain-English summary for Eric

**What this piece does.** It is the "engine room" behind payments. When Stripe tells our server someone paid, renewed, missed a payment, cancelled, got a refund or filed a dispute, this piece decides what that account gets. It also adds the one function that checks an account's coin count against its allowance. That function hides extra coins in a locked store, never deleting them, and gives them back on upgrade.

**What I found in today's code that matters (all cited below):**
1. **Today's webhook would crash on every real Stripe event.** The Stripe library we pin (15.2.1) hands back an object that has no `.get(...)`. Our code calls `event.get("id")` right after checking the signature, so every signed event would fail with an error and nobody would get their tier. I proved this offline with the pinned library (Appendix E-SDK). It has not hurt anyone because Stripe live is OFF.
2. **Anyone could buy "sovereign" (unlimited) for $4.99.** Checkout accepts any tier name the app sends and charges $4.99 for everything except estate. The webhook then grants whatever name was sent.
3. **Renewals would downgrade people to Copper.** A monthly renewal carries no tier, and the code defaults it to `"pro"`. An Estate renewal would become Pro.
4. **Cancellation locks to the Free limit even for Founding Beta members.** That is the `:238` line P1 already targets.
5. There is no refund or dispute handling at all, no record of who paid for what (ledger), and the duplicate-event check is "has this id been seen?", with no retry safety.

**What the plan changes (backend only, `payment_routes.py` and `tier_gatekeeper.py`):**
- The webhook converts Stripe's object to a plain dictionary first (fixes 1). It claims each event with a 60-second lease so two deliveries can't both run, and records `done` / `retry` / `failed`.
- A purchase is granted only for one of the four subscription tiers (Copper, Silver, Platinum, Gold) or the one-time Lifetime Family Estate ($500, v1.1 E-1), only when Stripe says "paid", and only to the signed-in account that started checkout. No tier is ever guessed (fixes 2 and 3).
- Every paid invoice writes a ledger row, so a later refund knows exactly what to take back.
- Cancel, full refund and lost dispute call the new `revoke_paid_tier`. It removes only the paid tier and never touches Founding Beta, `beta_tester` or lifetime flags. Re-locking coins after that is P1's job and plugs in at one marked spot.
- `enforce_entitlement` (new, in `tier_gatekeeper.py`) is the one place that counts coins and locks or unlocks them. It always asks Firebase for the real sign-up date first (your N5 gate), so a Founding Beta member is never locked at 10.
- Checkout refuses guests before talking to Stripe ("Please sign in to buy"). It also refuses tier names that aren't for sale, and sells Lifetime Family Estate only as a one-time payment.
- **Paid tier lands where the app looks.** Today the payment code writes the tier on the account's ID doc while the app's Estate Planning screen reads the email doc, so a buyer wouldn't see their plan. The plan writes the tier to both docs of the same account. Old accounts whose two docs already disagree go to a separate check-and-fix ticket (TIER-KEY-AUDIT), not this piece.
- **Nothing blocks, refunds or cancels a non-US buyer.** No country check is added anywhere.
- Gold becomes unlimited and Silver 249 in the coin table, per your ladder.

**New in v1.1 (plain English):**
- **Lifetime Family Estate is now a one-time $500 purchase (your decision, E-1).** Checkout sells it as a single $500.00 payment, not a subscription. Once paid, the account keeps Lifetime Family Estate for good; no renewal, cancellation or missed payment ever touches it. Only a full refund or a dispute we lose takes it away. Lifetime gets **unlimited coins** and 1,500 deep dives / 750 scans a day, i.e. at least Gold on everything (CoS Q6, from your 29 Oct NET-646 rule "treated as Gold"). Someone who has Lifetime **and** a Gold subscription keeps all of that when they cancel Gold. If they still have a subscription after buying Lifetime, the app tells them it's still active and where to cancel it; we never cancel or refund for them (CoS Q7). The old bug that would have sold it as a $29-a-year subscription is removed. The $500 price itself must be created in Stripe later, under your own Stripe YES; this plan makes no Stripe calls.
- **A refund or cancellation can no longer be undone by a stray Stripe message** (CoS F2). Before giving a tier back, the server asks Stripe directly whether the subscription is really still live and paid.
- **Later updates follow the account's current email** (CoS F3), not the email it had at purchase.
- **The plan-status check no longer slows the server** (CoS F4).
- **Three conditions from the code review of the allowance build** (C-1..C-3, §15.1): the old limit checks must look up the real sign-up date (or Founding Beta reads as Free), the old cancel line that locked everyone to 10 coins is removed, and the daily-usage counter becomes one atomic step and can no longer be fooled by a self-set "family group" or by two requests at once.
- **Go-live checklist in one place** (§15), including the Firestore rules fix that stops users giving themselves "power user" (CoS F1), and the app fix so the Estate screen locks, instead of unlocking, when it can't read the account (Argon / A-a).

**What it does NOT do:** no subscription prices, promo codes or Christmas discount (that's the checkout sibling); no Stripe Price creation (Eric's Stripe YES, §15); no Beta Special purchase (unchanged); no add-path limits; no app screens; no Firestore rules; no guest FIFO delete (separate GUEST-FIFO-10 track).

**Blockers before anyone can build this:** Server Allowance v1.2 must be committed first on `ca4e3d33` / `9f04550a`. Its earlier build was stopped on `a3d7dca2` because of the held commits, so it needs a new YES on the right base. P1 must also be built on the same branch right after this piece, because the cancel re-lock lives there.

---

## 1. Header, sources and hashes (all verified this turn; Appendix E-DOC D1)

| Item | Path | SHA-256 |
|---|---|---|
| Base commit | repo `/workspace/net816-intake-20261110/repo` | `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307` (E-GIT E1) |
| NET-827-P1 plan (Argon) | `/workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md` (91,778 B) | `4530e3f687d9b6974e29ac3ac630362de9b1f177a4f8f86877dc6c33ad7e2133`, verified (matches 4530e3f6…2133) |
| Server Allowance v1.2 plan | `/workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md` (94,246 B) | `2a4ed531fd6c887043db2f1581553dd4dd2ebe372022664d43282ad6ddc20a07`, verified (matches 2a4ed531…0a07) |
| CoS score SA v1.2 (N1–N5 at L63-67) | `/workspace/beta-cutoff/COS_SCORE_SERVER-BETA-ALLOWANCE-FREE10_v1.2_100_PASS_20261111.md` | `a2c9bb9045e36a1b162a1a699f51c9c3cdb563a368b9212eadfd82398e859fb3` |
| SAG review of P1 | `/workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md` | `064e41e39df74ab21b6fa2ac57f085f15d1537877754cbc3233697962f49a6fa` |
| SAG result (Eric paste) | `/workspace/net827-p1/sag/SAG_RESULT_NET-827-P1_v1.0_95_PASS_ERIC-PASTE_20261112.md` | `02c8937bc106fea5843fcc7d74388505c3512616b4e9b661a83299fd771bff04` |
| CoS build-readiness P1 (F1-F3) | `/workspace/net827-p1/COS_BUILD-READINESS_NET-827-P1_20261112.md` | `c76a39a4c9035059bdb631f6c488e6254283f094f855eedb4fe4e52dc0f5cc55` |
| CoS YES-PREP SA v1.2 (§7 core list) | `/workspace/net827-p1/COS_YES-PREP_SERVER-ALLOWANCE-v1.2_20261112.md` | `ea5d2dae57a85058517bf5081cf1444d3714d2ab16d6dd468d60d56de8fcb4bc` |
| NET-827 v1.10 (US-only lines, reference) | `/workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md` | `504f053895edb48b5d27dd70d3d7a9e1da71bdbd941084468d14baa8dcaaf612` |
| NET-827 v1.11 (design reference, exhausted) | `/workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md` | `86f204f6f2e2840f7b603a1ddf469a7ff874c80daa566c401e3736aa5f313733` |
| **v1.1:** core plan v1.0 (revised here) | `/workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.0_CODE-WRITING_20261112.md` | `ccf7d1ed29e475053a70fee280ab9554a20bc92d4b57978947f3e7787e76bf24` (Appendix V1) |
| **v1.1:** CoS score v1.0 (93 REVISE, F1–F4) | `/workspace/net827-core/COS_SCORE_NET827-CORE_v1.0_93_REVISE_20261112.md` | `3bfd144ebb0e92259eaf799eeb7aa89cf85e1c492aa329889d9fb9d233d98311` (Appendix V1) |
| **v1.1:** Argon verify review (M1 at L160) | `/workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md` | `5ee0896751bb8c33b9ff9c4134d2934cc86bd6074d69993d8e1fc1259206d648`, verified (matches 5ee08967…6d648) |
| **v1.1:** Eric decision E-1 | chat message `t2747u`, 11:20 AM ET, 12 Nov 2026: "Make 'Lifetime Family Estate' a one time $500 purchase" | — |

**Base sanity (E-GIT E2, E8).**
- Holds `c547b7a0`, `c294fd3c` and `76ffca1a` are **not** ancestors of `ca4e3d33`: all three `merge-base --is-ancestor` calls exit 1.
- `payment_routes.py` blob `6a232261…` and `tier_gatekeeper.py` blob `63f5c581…` are identical at `ca4e3d33`, `9f04550a` and `a3d7dca2`. So the P1 and v1.11 line numbers for these two files hold at `ca4e3d33`.
- `numista_mobile/firestore.rules` is **not** identical: blob `5863bd79…` at ca4e3d33 vs `edce8a54…` at a3d7dca2 (E-GIT E17). The deny-all is `:334-337` at ca4e3d33 (E-GIT E11/E17), while v1.11 cites `:345-348`. This only affects rules cites (RX), not this piece's code.

**Pinned SDKs (E-GIT E12):** `stripe==15.2.1` (`requirements.txt:128`), `google-cloud-firestore==2.26.0` (`:48`), `firebase_admin==7.3.0` (`:33`), `fastapi==0.141.1` (`:31`), `starlette==1.3.1` (`:126`), `pytest==9.1.1` (`:107`).

---

## 2. Scope

**IN (this piece):**
1. `numista_backend/tier_gatekeeper.py`:
   - the NET-827 §4.5 ladder edit (`numismatist` 249, `estate` None);
   - `PURCHASABLE_TIERS`, `_run_txn`, `to_epoch`, `effective_limit`, `entitlement_ok`, `_owner_keys`, `count_unique_coins`, `load_entitlement_profile`, `_validate_relock_uid`;
   - new-signature `lock_overflow_coins` / `unlock_user_coins`;
   - `enforce_entitlement`, `RevokeResult`, `RevokeEmailUnresolved`, `revoke_paid_tier`.
2. `numista_backend/routes/payment_routes.py`:
   - the webhook (`:166-241`) rewritten: dict normalisation, claim/lease, grant, renewal, payment-failed, cancellation, refund, dispute, ledger, P1 seam `_relock_hook`;
   - `/subscription-status` own lookup → `enforce_entitlement` (on top of SA A5);
   - `/create-checkout-session`: guest refusal, non-sellable-tier refusal, server-set metadata (incl. `subscription_data.metadata.user_email`, A-c), and the **one-time Lifetime Family Estate branch** (`mode="payment"`, Price from `STRIPE_PRICE_FAMILY_ESTATE`, E-1). No subscription price, promo or country logic changes.
   - webhook (v1.1): lifetime grant on `checkout.session.completed` (`mode=payment`, `payment_status=paid`), lifetime revoke on full refund / lost dispute (§5.8); F2 re-affirm proof; F3 fresh email.
   - `/subscription-status` own lookup inside one `run_in_threadpool` helper `_own_status` (F4).
3. Tier fields dual-written to `users/{uid}` and `users/{email}` (§4A); no reader change and no data migration.
4. Tests: a new `numista_backend/tests/test_net827_core.py`, plus a 3-row expectation update in SA's `tests/test_server_beta_allowance.py` (§9.3).
5. (v1.1, E-1) `tier_gatekeeper.py`: `PURCHASE_MODE`, `LIFETIME_PRICE_CENTS`, `revoke_lifetime_purchase`; the unwired helper `create_upgrade_checkout_session` (`:174-204`) stops listing `family_estate` (`:185`) and refuses any non-subscription tier.
6. (v1.1.3, CoS Estate-access decision) **C2-ESTATE**: the Dart Estate gate. New helper `numista_mobile/lib/services/estate_access.dart` (`hasEstateAccess`, exact staff allowlist) and the corresponding edits to `numista_mobile/lib/screens/estate_planning_screen.dart` plus tests in `numista_mobile/test/estate_access_test.dart` (§9.5). Fail closed. Copper, Silver, Platinum and Gold do not get Estate. `$500` Lifetime does. Staff only via the explicit allowlist.

**OUT (siblings / other tracks):**
- prices, `PURCHASABLE` cents, interval, promo/F&F/Christmas, `decide_grant` amount checks, `checkout_pending`, idempotency key (checkout-create sibling);
- Beta Special purchase (unchanged; "stays as it is");
- add paths, by-id routes, `/api/collection/count` (`main.py:8722`);
- billing-portal trust fix (v1.11 L451; risk R6);
- app/Dart still OUT except C2-ESTATE (§9.5): `refreshEntitlement`, N4 UI; the `stripe_service.dart:11` "$29/yr" comment; **DART-LIFETIME-NOTICE**. (v1.1.3) **DART-ESTATE-GATE** is no longer a sibling-only go-live item; it is built in C2-ESTATE.
- creating the Stripe Price object for Lifetime Family Estate ($500.00 one-time) and setting `STRIPE_PRICE_FAMILY_ESTATE` in the deploy config (Eric's Stripe YES and deploy YES, §15);
- `subaccount_routes._get_parent_tier` reading the lifetime flag (SUBACCOUNT-TIER-READER, §15);
- Firestore rules RX (N3);
- GUEST-FIFO-10 (N2);
- P1's `resolve_relock_accounts` / `relock_after_revoke` / `_auth_email_and_facts`;
- go-live steps.

---

## 3. Absence proof at `ca4e3d33` (E-GIT E3–E5, E15)

| Claim | Command | Output |
|---|---|---|
| `revoke_paid_tier` and `enforce_entitlement` are not defined | `git grep -n -E 'def revoke_paid_tier\|def enforce_entitlement' ca4e3d33 -- numista_backend` | empty, exit 1 |
| …and not referenced anywhere in the repo | `git grep -n -E 'revoke_paid_tier\|enforce_entitlement' ca4e3d33` | empty, exit 1 |
| No other core helper exists | `git grep … 'load_entitlement_profile\|count_unique_coins\|effective_limit\|entitlement_ok\|def to_epoch\|claim_event\|LEASE_SECONDS\|PURCHASABLE'` | empty, exit 1 |
| No new collection exists | `git grep … 'stripe_payments\|stripe_customers\|locked_coins\|collection\("entitlements"\)'` over backend + `numista_mobile/lib` | empty, exit 1 |
| Server Allowance v1.2 is not built at base | `git grep … 'BETA_SIGNUP_CUTOFF_MS\|def get_user_allowance\|AuthFactsUnavailable\|def auth_beta_facts\|_AUTH_KEYS'` | empty, exit 1 |
| No Beta Special code | `git grep -n -i -E 'beta_special\|BETA_SPECIAL'` | empty, exit 1 |

---

## 4. Today's real code, cited at `ca4e3d33` (anchors are unique, E-GIT E9)

`numista_backend/routes/payment_routes.py` (241 lines):
- `:16-24` imports `get_user_profile, get_user_tier, get_coin_count, TIER_COIN_LIMITS, TIER_DAILY_ALLOWANCES, unlock_user_coins, lock_overflow_coins`.
- `:26` `router = APIRouter(prefix="/api/stripe", …)`, mounted at `main.py:99` / `:123`.
- `:28-30` sets the stripe key.
- **Checkout session creation lives at `:32-80`** (`@router.post("/create-checkout-session")`, the only route-level `stripe.checkout.Session.create`, `:53`). The other create site is the unwired helper `tier_gatekeeper.py:191` (E-GIT E6). Details:
  - `:47` `user_uid = _user.get("uid") or _user.get("user_id") or ""`;
  - `:48` `user_email = (_user.get("email") or "").strip().lower()`;
  - `:49` `tier = req.tier.lower()` takes **any** string (schema `schemas/payment_schemas.py:8-10`, `tier: str`);
  - `:50-51` hard-coded 2900 / 499 cents: `unit_amount = 2900 if tier in ["estate", "family_estate"] else 499` and `interval = "year" if tier in ["estate", "family_estate"] else "month"`. **This is the "$29/yr Estate" bug for Lifetime Family Estate** (v1.1 E-1): `family_estate` is sold as a $29/year subscription (Appendix V4);
  - `:58` `allow_promotion_codes=True`;
  - `:73` `metadata={"user_uid": user_uid, "target_tier": tier}`, with no `subscription_data`;
  - there is no guest check and no country logic.
- `:82-128` customer portal: reads the client-writable `users/{id}.stripe_customer_id` at `:102-105`.
- `:130-164` `/subscription-status`: the ownership 403 at `:141-143`, profile/tier/count at `:145-147`, 500 on any error at `:162-164`.
- `:166-241` the webhook:
  - `:172-194` signature: if the secret is set, a missing header gives 400 (`:179-180`) and `construct_event` fails to 400 (`:182-185`). With no secret in prod (`K_SERVICE` or `ENVIRONMENT=="production"`, `:175`) it returns 400 (`:187-189`). In dev it parses unverified JSON (`:190-194`). The route is public via `main.py:161-162` and the middleware at `main.py:204-216`.
  - `:196` `event_id = event.get("id", str(uuid.uuid4()))`. **This crashes on a verified event: `stripe.Event` 15.2.1 has no `.get`** (E-SDK: `ev.get('id') -> AttributeError get`; `stripe/_stripe_object.py:88` `class StripeObject:`, `def get(` count 0).
  - `:198-202` idempotency by existence only.
  - `:206` uid from `client_reference_id` / `metadata.user_uid`; `:207`, `:210` email fallback (`target_id = user_uid or customer_email`).
  - `:220-226` grants on `checkout.session.completed`, `customer.subscription.updated` (any status) and `invoice.paid`, with `target_tier` defaulting to `"pro"` (`:221`), then `unlock_user_coins(target_id)` (`:226`).
  - `:227-232` `invoice.payment_failed`: `past_due`, 3-day grace.
  - `:233-238` `customer.subscription.deleted`: `stripe_tier "free"` and `lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])` (`:238`).
  - `:240` `event_ref.set({"processed_at", "type"})`.
  - There is no refund or dispute branch.

`numista_backend/tier_gatekeeper.py` (351 lines):
- `:29` `db = firestore.client()`;
- `:41-50` `TIER_COIN_LIMITS` (free 20, pro 100, numismatist 250, dealer 500, estate 1000, family_estate 2500, sovereign/power_user `float("inf")`; E-GIT E16). At SA tip `d132da60` it is `:43-53` with free 10 (`:44`), family_estate 2500 (`:49`), founding_beta/sovereign/power_user `None` (Appendix C, Q6). (v1.1 Q6) core's ladder edit sets **`"family_estate": None`** as well as `numismatist` 249 and `estate` None;
- `:52-61` dailies;
- `:132-157` `get_user_tier` returns `stripe_tier or tier` verbatim (`:154-156`), so `stripe_tier="sovereign"` gives unlimited; `:140-141` `is_lifetime_family_estate` (or `is_ai_qc_account`) → `family_estate` first (Appendix V4);
- `:174-204` `create_upgrade_checkout_session` (unwired: only caller `:254` inside `check_and_enforce_coin_limit`, which has no production caller, SA A6; plus `test_tier_gatekeeper.py:157`): `price_map` at `:180-187` sells **`family_estate` as a subscription** via `os.getenv("STRIPE_PRICE_FAMILY_ESTATE", "price_1FamilyEstateMockID")` (`:185`), `mode="subscription"` (`:196`), and `price_map.get(..., price_map["pro"])` (`:189`). `STRIPE_PRICE_FAMILY_ESTATE` is therefore an **existing env-var name in code**; no deploy config sets it (Appendix V4: no `STRIPE_PRICE_` in `.github`);
- `:160-168` `get_coin_count` fails open (`return 0`, `:168`);
- `:238` power_user bypass;
- `:325-337` `lock_overflow_coins(user_id, limit)`, one folder, flag only, prints errors;
- `:340-351` `unlock_user_coins(user_id)`.
- The only callers of lock/unlock/count in runtime code are `payment_routes.py:147,226,238` and `tier_gatekeeper.py:241` (E-GIT E7).

Identity facts:
- `routes/deps.py:69-79` `get_current_user` returns the decoded Firebase token (`verify_id_token`, `:63`), or a cached `request.state.user` (`main.py:234`).
- The sign-in provider is read as `firebase.sign_in_provider` (`main.py:3097`, `:6695`, `:6826`).

Existing tests that must stay green (E-GIT E13):
- `tests/test_stripe_auth.py:42-69`: token user `{'uid','email'}`, tier `pro`, asserts `customer_email` / `client_reference_id`.
- `tests/test_auth_security.py:87-114`: 502 on a Stripe error. `:117-128`: webhook 400 with no secret in prod.
- `tests/test_idor_fixes.py:465-482`: 403 for another uid. It patches `routes.payment_routes.get_user_profile`, `get_user_tier` and `get_coin_count`, so **these three names must stay importable from `payment_routes`**.
- `tests/test_default_deny_auth.py:203`.

---

## 4A. Tier doc key: who writes the paid tier, who reads it (CoS addendum, binding)

### 4A.1 Writers of `stripe_tier` at `ca4e3d33` (E-GIT E18)
| Writer | Doc written | Key actually used | Cite |
|---|---|---|---|
| Stripe webhook (all grant / payment-failed / cancel branches) | `users/{target_id}` | **uid**. `target_id = user_uid or customer_email` (`payment_routes.py:210`, `:213`). `user_uid` comes from `client_reference_id`, which create sets to the token uid (`:47`, `:57`, `:73`). The email doc is written only when the event carries no uid (`:207`, `:210`), e.g. invoice and subscription events, whose objects have no `client_reference_id`. | `payment_routes.py:206-213`, `:222`, `:234` |
| Customer portal (`stripe_customer_id` only) | `users/{uid}` (email only if uid is empty) | uid | `payment_routes.py:96-102`, `:114` |
| Beta-tester backfill script | `users/{doc.id}` (whatever key the doc already has) | existing key | `upgrade_beta_testers_to_estate.py:119`, `:182` |
| Bot account script | `users/{BOT_EMAIL}` and `users/{uid}` | both | `create_grokbot_account.py:83`, `:137` |

### 4A.2 Readers
| Reader | Doc read | Key | Cite |
|---|---|---|---|
| **Flutter app**: Estate Planning screen tier gate (the only `stripe_tier` reader in `numista_mobile/lib`, E-GIT E19) | `users/{_uid}`, where `_uid => FirebaseAuth.instance.currentUser?.email ?? ''` | **email** (raw case, not lower-cased; contrast `auth_service.dart:84,93,102,111`, which lower-cases) | `estate_planning_screen.dart:130-131`, `:162-169` |
| Firestore rules' own model | flags "live on the users/{email} doc itself" | email | `numista_mobile/firestore.rules:69-73` |
| Backend subaccount limit | `users/{req.parent_email}` | email (from the body) | `subaccount_routes.py:46-53`, `:71` |
| `tier_gatekeeper.get_user_profile(user_identifier)` | one doc, `users/{user_identifier}` | whatever key the caller passes | `tier_gatekeeper.py:112-121` |
| `/subscription-status` (only live caller of `get_user_profile`, E-GIT E19) | `users/{uid query value}` | uid **or** email (`:142` accepts either) | `payment_routes.py:142-147` |
| `check_and_enforce_coin_limit` / `check_and_increment_daily_usage` | `users/{user_identifier}` | caller's key (no production caller, SA A6) | `tier_gatekeeper.py:235`, `:270` |
| Server Allowance v1.2 `get_user_profile(user_identifier, uid_for_auth, sign_in_provider)` | one doc, `users/{user_identifier}`; Auth facts by uid | caller's key | SA plan L337-358 |
| `load_entitlement_profile` (P1 L250-284, adopted by core) | **both** `users/{uid}` and `users/{email}`, merged; uid doc wins per key (L276-277); comp flags OR'd across both (L278-279) | uid + email | P1 L265-279 |
| planned `enforce_entitlement` | via `load_entitlement_profile` → both | uid + email | P1 L302-305 |

### 4A.3 Do writer and readers disagree today? **Yes.**
- A checkout purchase lands on **`users/{uid}`** (§4A.1 row 1).
- The only app reader is the Estate Planning screen. It, the subaccount route and the rules model all use **`users/{email}`**.
- So today a Gold buyer would still see "free" (or their old email-doc tier) on the Estate Planning screen and in subaccount limits.
- Renewal / payment-failed / cancel events carry no `client_reference_id`, so today's code writes those to `users/{customer_email}`. The cancel `"free"` and the grant then sit on **different docs** of the same person.
- The status route reports whichever doc the caller names.
- There is no impact yet: Stripe live is OFF, and the app has no checkout caller (E-GIT E14).

### 4A.4 Key decision for this piece (planned writer and readers)
- **Identity key = uid.** Every server decision is keyed by the token / `client_reference_id` uid and resolved through `stripe_customers/{cid}.uid`. **Email is never an identity source** (no email fallback, §5.4 step 1).
- **Tier fields are written to both docs of that one account:** `users/{uid}` **and** `users/{email_lc}`, in the same transaction, with the same payload. `email_lc` is the server-set `metadata.user_email`, which comes from the verified token (`payment_routes.py:48`). Later events use `entitlements/{uid}.email`, which is stored at grant.
  - Rationale: the existing readers (app `estate_planning_screen.dart:162-169`, `subaccount_routes.py:48-52`) read the email doc and are **not changed** in this piece. The server reader reads both. Dual-writing makes every reader see the same tier with no reader change and no migration.
  - Applies to: the grant (§5.4 step 6), the renewal re-affirm and `invoice.payment_failed` (§5.5), and revoke. `revoke_paid_tier` already nulls `users/{uid}`, `users/{email_lc}` and any raw-case doc (§6.2 rule 1a).
  - At grant the email doc may be created by the merge, because it is that account's own key. Revoke never creates docs.
  - If `email_lc` is unavailable at grant → write `users/{uid}` only and finish `done` with `review_required=True`, `reason="grant_email_missing"`.
- **Server readers:** `enforce_entitlement` and the status own lookup use `load_entitlement_profile` (both docs). The status admin path keeps SA's single-doc read (read-only).
- **App readers:** unchanged in this piece. Follow-up for the Dart sibling: `estate_planning_screen.dart:131` should use the lower-cased email, as `auth_service.dart:84` does. A mixed-case Auth email would otherwise read `users/{Raw@Case}`, which only revoke writes (U3).

### 4A.5 Not in this piece: existing data (separate dependency)
**Ticket TIER-KEY-AUDIT** (separate, under its own YES; flagged, not planned here):
- **Scope:**
  1. A read-only Admin-SDK count of accounts where `users/{uid}` and `users/{email}` both exist and disagree on `stripe_tier` / `tier` / `subscription_status` / `stripe_customer_id`, or where a paid `stripe_tier` exists on only one of the two.
  2. If the count is non-zero, a separate backfill plan (CoS/SAG scored, Eric YES) that copies the tier fields to the other doc. Coins and subcollections are not touched.
  3. (v1.1.1 O7) Also count user docs still carrying the Aug backfill's `stripe_tier: 'family_estate'` (and `tier: 'family_estate'`), written by `upgrade_beta_testers_to_estate.py:134,145,156,168` (Appendix E, E6). Harmless (those docs also carry `beta_tester: True`, `:137`, `:148`, `:159`, `:170`; a Gold purchase overwrites the value and a cancel nulls it), but counted.
- **Why it's needed:**
  - Pre-existing paid / comp tiers written by today's webhook (`users/{uid}`, `:213`) or by scripts (`upgrade_beta_testers_to_estate.py:182`, `create_grokbot_account.py:137`) can live on one doc only.
  - The dual-write fixes only events processed after this piece ships.
  - Until the audit runs, the app (email doc) and the server (merged, uid wins) can show different tiers for such a pre-existing account.
- **Blocking?** Not for building this piece. It is a go-live dependency to be cleared before Stripe live, because legacy `estate` subscribers exist (v1.11 Q3).

---

## 5. Webhook design (from the real code above)

### 5.1 Signature and parsing (keep `:172-194`, add two lines)
- Keep every existing branch byte-for-byte (prod fails closed; dev unverified JSON stays dev-only).
- **New, immediately after `:182`:** `event = event.to_dict()`. `StripeObject.to_dict` exists at `_stripe_object.py:532`, and the probe shows nested objects become plain dicts. From here on every handler works on plain dicts, the same shape the dev path gives at `:192`.
- **Replace `:196`:** `event_id = event.get("id")`. If it is missing or not a string starting `evt_` → 400 `"Invalid event"`. No uuid fallback, because a random id would defeat idempotency on every redelivery.
- `event_type = event.get("type") or ""`; `obj = (event.get("data") or {}).get("object") or {}`.

### 5.2 Claim / lease (replaces `:198-202` and `:240`) — v1.11 §4.2 L344-372, plus one legacy rule
```python
LEASE_SECONDS = 60

def claim_event(snap_dict, now):
    """Pure decision: 'claim', 'skip_done' or 'lease_active'."""
    if snap_dict is None:
        return "claim"
    status = snap_dict.get("status")
    if status is None and snap_dict.get("processed_at"):   # NEW: doc written by today's :240
        return "skip_done"
    if status == "done":
        return "skip_done"
    if status == "processing" and now - float(snap_dict.get("ts", 0)) < LEASE_SECONDS:
        return "lease_active"
    return "claim"          # stale lease, retry or failed
```
- `claim_event_txn(transaction, ref, now)` is v1.11 L363-369, run through `_run_txn` (§6.2). On `claim` it writes `{"status": "processing", "ts": now, "type": event_type}` with merge.
- Results: `skip_done` → 200 `{"status":"skipped_duplicate","event_id":…}` (the same body as today's `:202`); `lease_active` → 500.
- **Why the legacy rule:** docs written by today's `:240` have `processed_at` and no `status`. Without the rule a redelivery of an already-handled legacy event would run twice.
- **Finish:** `_finish(ref, status, **fields)` writes `{"status": status, "ts": now, "processed_at": iso_now, "type": event_type, **fields}` with merge, where fields may be `reason`, `review_required` or `review_reasons`.

| Status | HTTP | When |
|---|---|---|
| `done` | 200 | all writes committed (`review_required=True` may be attached, P1 L144) |
| `failed` | 200 | permanent: bad metadata, non-sellable tier, unknown renewal uid, no ledger, nothing to revoke. Always `review_required=True`, `reason=<code>` |
| `retry` | 500 | any Firestore / Stripe-read error, `AuthFactsUnavailable`, `RevokeEmailUnresolved` |
| (no write) | 200 | `skip_done` |
| (no write) | 500 | `lease_active` |

- The dispatch body sits in `try: … except Exception: _finish(ref, "retry"); raise HTTPException(500)`. A failure to write `retry` is logged and still returns 500.
- **Event types handled** (names verified in pinned `stripe/_event.py:115,116,124,129,154,160,190,193`; E-SDK): `checkout.session.completed`, `invoice.paid`, `invoice.payment_failed`, `customer.subscription.updated`, `customer.subscription.deleted`, `charge.refunded`, `charge.dispute.created`, `charge.dispute.closed`. Any other type → `done`, 200, log `ignored_event_type`.
  - `checkout.session.async_payment_*` and `checkout.session.expired` are left to the checkout-create sibling, which owns async/Beta Special/`checkout_pending`.

### 5.3 Server constant (new, `tier_gatekeeper.py`, after the SA A2 block)
```python
PURCHASABLE_TIERS = ("pro", "numismatist", "dealer", "estate", "family_estate")
# Copper, Silver, Platinum, Gold (v1.11 L265-270) + Lifetime Family Estate (Eric E-1, t2747u)
PURCHASE_MODE = {"pro": "subscription", "numismatist": "subscription", "dealer": "subscription",
                 "estate": "subscription", "family_estate": "payment"}
LIFETIME_PRICE_CENTS = {"family_estate": 50000}   # $500.00 USD one-time (Eric E-1)
assert set(PURCHASE_MODE) == set(PURCHASABLE_TIERS)
```
- `PURCHASABLE_TIERS` is the single source (M9, CoS ruling). The checkout-create sibling derives `PURCHASABLE` from it for the four `subscription` tiers and asserts `set(PURCHASABLE) == set(PURCHASABLE_TIERS)`; under E-1 its `PURCHASABLE` must therefore also carry a `family_estate` row (`mode: "payment"`, 50000 cents, no interval). T74 is core's own copy of that check on `PURCHASE_MODE`.
- Tier name stays `family_estate`, the name every reader already uses (`tier_gatekeeper.py:47`, `:58`, `:140-141`; `estate_planning_screen.dart:142`, `:170`). Customer-facing name: "Lifetime Family Estate".
- `founding_beta`, `sovereign` and `power_user` are never sellable.

### 5.4 Grant — `checkout.session.completed` (replaces `:206-226` for this type)
Steps, in order (any Firestore/Stripe/Auth exception → `retry`/500):
1. `uid = obj.get("client_reference_id") or (obj.get("metadata") or {}).get("user_uid")`. If it is empty or contains `@` → `failed`, `reason="grant_uid_missing"`. **There is no email fallback** (today's `:207`/`:210` are removed).
2. `md = obj.get("metadata") or {}`. **If `md.get("purchase_kind") == "lifetime"` → the lifetime grant (§5.8.1) instead of the rest of this list (v1.1 E-1).** Otherwise check, in order:
   - `md.get("purchase_kind") == "subscription"`, else `failed` `purchase_kind_unsupported`. `"beta"` lands here on purpose: the Beta Special grant is not in core and is unchanged.
   - `obj.get("mode") == "subscription"`, else `failed` `mode_mismatch`.
   - `obj.get("payment_status") == "paid"`, else `failed` `not_paid`. This fails closed on 100%-off promo sessions until the promo sibling's `decide_grant` lands. Field literals: `stripe/checkout/_session.py:2443,2487`.
   - `tier = (md.get("target_tier") or "").lower()` must be in `PURCHASABLE_TIERS`, else `failed` `tier_not_purchasable`. Nothing is defaulted.
   - (v1.1) `PURCHASE_MODE[tier] == "subscription"`, else `failed` `tier_mode_mismatch`. So `family_estate` can never be granted as a subscription tier.
3. `sub_id = obj.get("subscription")` must be a str starting `sub_`; `cid = obj.get("customer")` must be a str starting `cus_`. Otherwise `failed` `grant_ids_missing`.
4. **Guest / uid proof (before any write):** `facts = auth_beta_facts(uid, None)` (SA A2; it raises `AuthFactsUnavailable` → `retry`). If `facts["_auth_is_anonymous"]` is true → `failed` `grant_anonymous_uid`, with no grant. Checkout already refuses guests (§8), so this is the backstop.
5. `email = (md.get("user_email") or obj.get("customer_email") or "").strip().lower() or None`. Email is never used as a key; it is stored for P1's resolution.
6. **Grant transaction** (`_run_txn`): first read `stripe_customers/{cid}`. If it exists with a different `uid` → abort, `failed` `customer_uid_conflict`. Then write, with merge:
   - `users/{uid}`: `{"stripe_tier": tier, "subscription_status": "active", "grace_period_until": None, "stripe_customer_id": cid, "updated_at": iso_now}`. These are the same field names as today's `:214-224`, plus `stripe_customer_id` as at `:218`.
   - **The same payload on `users/{email}`** (email from step 5) — the doc the app and `subaccount_routes.py` read (§4A.4). If `email` is None: uid doc only, and finish `done` with `review_required=True`, `reason="grant_email_missing"`.
   - `entitlements/{uid}`: `{"stripe_subscription_id": sub_id, "stripe_customer_id": cid, "email": email, "updated_at": iso_now}`.
   - `stripe_customers/{cid}`: `{"uid": uid}`.
   - Ledger, only when `obj.get("payment_intent")` is a str starting `pi_`: `stripe_payments/{pi}` = §5.7 row. In subscription mode this is normally null, and the invoice carries the PI.
7. `enforce_entitlement(db, uid, email, now)` (the unlock on upgrade, which replaces `:226`). `AuthFactsUnavailable` → `retry`/500; a redelivery re-runs step 6 (idempotent merges) and then step 7.
8. `done`.

### 5.5 Later subscription events (v1.1: F2, F3, A-b)
**uid resolution** for invoice and subscription events (unchanged from v1.0; **this is the A-b answer**):
1. `stripe_customers/{customer}.uid` (the map the grant writes, §5.4 step 6; the lifetime grant writes it too, §5.8.1).
2. Else `metadata.user_uid`, from the subscription object's own `metadata` (set at create by `subscription_data.metadata`, §8, A-c), or for an invoice from `parent.subscription_details.metadata` (`stripe/_invoice.py:711-717`).
3. Else unknown.

**A-b (CoS addendum) confirmed:** `customer.subscription.updated` / `.deleted` objects carry no `client_reference_id`, no `customer_email` and (today) no `metadata.user_uid`, so today's `target_id = user_uid or customer_email` (`payment_routes.py:206-210`) is `None` and the branches at `:220` / `:233-238` write nothing (Argon L70-71, L97; Appendix V2/V4). v1.1 resolves them **by customer id**: step 1 above; and the cancellation sweep `users.where(stripe_customer_id == customer)` (§5.6 step 2, §6.2 rule 1c) when the map is missing. Tests: T19, T20 (v1.0) plus **T59** (updated/deleted carrying only `customer` → map → uid) and **T60** (no map, no metadata → `handler_uid None`, customer sweep).

**F3: email for every post-grant write.** `email = _fresh_email(db, uid)`:
- `rec = firebase_auth.get_user(uid)`; any Auth exception → raise → `retry`/500 (no write in that event).
- `e = (rec.email or "").strip().lower() or None`. If `e` is None (Auth record has no email): fall back to `entitlements/{uid}.email`.
- If `e` differs from `entitlements/{uid}.email`: write `entitlements/{uid}.email = e` in the same transaction as the event's writes, log `email_changed`, and finish with `review_required=True`, `review_reasons += ["email_changed"]`. The old email doc is **not** written again (it may now belong to another Auth account, because `isOwner` uses the token email, rules `:13-15`).
- Used by `invoice.paid`, `invoice.payment_failed`, `customer.subscription.updated`, the cancellation / refund / dispute handlers (passed as `revoke_paid_tier(..., email=e)`, so rule 1a uses it before `entitlements.email`), and the lifetime revoke (§5.8.2). The grant itself keeps §5.4 step 5 (the server-set `metadata.user_email`, which came from the verified token).
- Relies on **U4** (one Firebase account per email).

**F2: re-affirm must prove a live, paid subscription.** "Re-affirm" = writing `stripe_tier` from subscription metadata when the account has none. Rules:
- **Condition is evaluated on the merged view:** `profile, ent = load_entitlement_profile(db, uid, email, with_auth_facts=False)`; re-affirm is considered only when `profile.get("stripe_tier")` is null/absent. When it is written, it is written to **both** `users/{uid}` and `users/{email}` (§4A.4).
- **Handler-written revoke marker:** every cancellation, full refund and lost dispute handled by core writes, with merge, `entitlements/{uid}.last_revoke.<kind> = {"subscription_id": …, "payment_intent": … or None, "at": now (epoch s), "reason": "canceled"|"refunded"|"dispute_lost"}` for `kind ∈ {"subscription", "lifetime"}` (one nested map per kind, so a lifetime revoke never overwrites the subscription marker), and on refund / lost dispute also `stripe_payments/{pi}.revoked = {"at": now, "reason": …}`. `revoke_paid_tier` itself still never writes `entitlements` (v1.11 L447 intact). Written only when a uid is resolved; a uid-less legacy sweep writes no marker (its docs have no `entitlements` doc to re-affirm from).
- **`invoice.paid`:**
  - The subscription id is `obj.get("subscription")` (legacy API shape) or `obj["parent"]["subscription_details"]["subscription"]` (shape of the pinned SDK's API version `2026-05-27.dahlia`: `_invoice.py` has no top-level `subscription:` field, count 0; `parent` at `:1520`).
  - If the uid is unknown → `failed` `renewal_uid_unknown`, nothing written (Q3).
  - If `entitlements/{uid}.stripe_subscription_id` is non-empty and ≠ this subscription → `done`, log `renewal_other_sub`, nothing written.
  - Ledger rows (§5.7) first; a row that already has `revoked` keeps it (merge never removes it).
  - Status fields on both docs (`{"subscription_status": "active", "grace_period_until": None, "updated_at"}`) **only if** the account is not revoked for this subscription: no `last_revoke.subscription` with this `subscription_id`, or `obj["created"]` (`_invoice.py:1375`) `>` `last_revoke.subscription.at`.
  - **Re-affirm `stripe_tier`** only if all hold: (i) merged `stripe_tier` null/absent; (ii) `sub = stripe.Subscription.retrieve(sub_id).to_dict()` (`_subscription.py:1561`) has `status in ("active","trialing")` (`:866`) — a Stripe error → `retry`/500; (iii) none of this invoice's PIs has a `stripe_payments/{pi}.revoked`; (iv) if `last_revoke.subscription.subscription_id == sub_id`, then `obj["created"] > last_revoke.subscription.at`; (v) `tier = (sub["metadata"].get("target_tier") or "").lower()` with `PURCHASE_MODE.get(tier) == "subscription"`. Tier is read from the **retrieved** subscription, not the event. Any failed check → status fields as above only (if allowed), log `reaffirm_refused:<check>`, `done` with `review_required=True`.
  - Then `enforce_entitlement`.
  - O3 (CoS): if `invoice.paid` arrives before `checkout.session.completed`, there is no `entitlements` doc and no map; the uid comes from metadata (step 2), `_fresh_email` gives the Auth email, and re-affirm writes both docs; the later session event re-runs the grant idempotently.
- **`invoice.payment_failed`** (keeps today's `:227-232` behaviour, keyed by uid only):
  - known uid → on `users/{uid}` and `users/{_fresh_email}` (§4A.4, F3): `{"subscription_status": "past_due", "grace_period_until": now+3 days ISO}`, `done`;
  - unknown uid → `failed` `renewal_uid_unknown`.
- **`customer.subscription.updated` (F2 ii: never re-grants):**
  - `status` in (`active`, `trialing`) → **status fields only** (`subscription_status`, `grace_period_until: None`) on both docs, and only if `last_revoke.subscription.subscription_id ≠ obj["id"]`; otherwise log `stale_after_revoke`, `done`, nothing written. **`stripe_tier` is never written from this event.**
  - `canceled` / `unpaid` → Cancellation (§5.6);
  - `past_due` → log, `done`;
  - any other status → log, `done`. Today it grants on *any* status at `:220`.
  - Plan switches made in the Stripe portal are not interpreted (Q4).
- **`customer.subscription.deleted`** → Cancellation (§5.6). This **replaces `:233-238`, including `:238`**.
- **No subscription event reads or writes `is_lifetime_family_estate` or `entitlements/{uid}.lifetime`** (E-1; T72).

### 5.6 Revoke paths (core side) and the P1 seam
**Cancellation** (`customer.subscription.deleted`, or `.updated` to `canceled`/`unpaid`). v1.11 L445-450, steps 1-3 and 5; step 4 is P1:
1. Resolve `handler_uid` as in §5.5. Unknown → `None`, which is not an error. If `metadata.purchase_kind` is present and ≠ `"subscription"` → `failed` `purchase_kind_unsupported`.
2. `res = revoke_paid_tier(db, handler_uid, None, customer_id=obj.get("customer"), revoked_subscription_id=obj.get("id"))`.
3. `swept_customer_ids = [obj["customer"]]` if it is a str starting `cus_`, else `[]`. This is exactly CoS F2.1 (`COS_BUILD-READINESS…:89-94`).
4. If `not res.revoked_owner_keys and not res.guard_skipped` → `failed` `nothing_to_revoke` (P1 L142).
5. `rel = _relock_hook(db, handler_uid, res.revoked_owner_keys, swept_customer_ids, now)`. This is **the P1 seam**, defined in `payment_routes.py`:
```python
def _relock_hook(db, handler_uid, revoked_owner_keys, swept_customer_ids, now):
    """P1 seam (NET-827-P1 §4.2 step 4). Core body: no lock (fail-safe under-lock).
    P1 replaces this body with: return relock_after_revoke(db, handler_uid,
    revoked_owner_keys, swept_customer_ids, now)."""
    return {"accounts_reconciled": [], "review_required": False, "review_reasons": []}
```
6. (v1.1, F2) if `handler_uid` is set: `entitlements/{handler_uid}.last_revoke.subscription = {"subscription_id": obj["id"], "payment_intent": None, "at": now, "reason": "canceled"}` (merge).
7. `done`, plus `review_required` / `review_reasons` from `rel` when true (P1 L144). (v1.1.2, MF-1) If `res.guard_skipped`: also set `review_required=True` and append `revoke_skip_other_sub` to `review_reasons` (a skipped cancel must be flagged for review, not a silent `done`). The same flag is added on the full-refund and lost-dispute paths that call `revoke_paid_tier`. Exceptions → `retry`/500.
- **Lifetime holders (E-1):** cancellation never touches `is_lifetime_family_estate` (`revoke_paid_tier` rule 3) or `entitlements.lifetime`. After it, the merged profile still has the lifetime flag, so SA's item-by-item `get_user_allowance` keeps the `family_estate` row (v1.1 Q6: coins `None`, 1,500 / 750 dailies; `tier_gatekeeper.py:47`, `:58` at ca4e3d33, `:49`, `:61` at d132da60) and the P1 re-lock via `enforce_entitlement` locks only above that. The `:238` lock-to-Free line is gone (T20, T71).

**Full refund** — `charge.refunded` where `obj.get("refunded") is True` (`stripe/_charge.py:2394`). A partial refund (`refunded` false) → log `partial_refund`, `done`, no change (v1.11 L459).
- Ledger lookup: `stripe_payments/{obj["payment_intent"]}` (`_charge.py:2365`).
- **No ledger row → flag-only:** `failed` `no_ledger_entry`, and *no* `revoke_paid_tier`, *no* sweep, *no* lock (Eric decision 5, 11 Nov; P1 L171).
- `granted` false → `done`, no change.
- `kind == "subscription"` → `revoke_paid_tier(db, row["uid"], None, customer_id=obj.get("customer"), revoked_subscription_id=row["subscription_id"])`, then steps 3-6 above with `swept_customer_ids` = `[charge.customer]` (valid `cus_` only).
- `kind == "beta"` → set `entitlements/{uid}.beta_special_until = now` (merge; `beta_special_purchased` and `stripe_tier` untouched), then `_relock_hook(db, uid, [uid], [charge.customer] if valid else [], now)` (P1 L168). This is dead until the Beta sibling writes beta ledger rows.
- (v1.1) `kind == "subscription"` also writes the F2 markers: `stripe_payments/{pi}.revoked = {at, reason: "refunded"}` and `entitlements/{uid}.last_revoke.subscription = {subscription_id: row.subscription_id, payment_intent: pi, at, reason: "refunded"}`.
- (v1.1, E-1) **`kind == "lifetime"`** → `revoke_lifetime_purchase(db, row["uid"], pi, reason="refunded")` (§5.8.2). No `revoke_paid_tier` call, no customer sweep; a subscription the same person holds is not touched.

**Disputes:**
- `charge.dispute.created`: ledger via `obj["payment_intent"]` (`stripe/_dispute.py:466`) → `entitlements/{row.uid}.dispute_review = True` (merge), `done`. No ledger → `failed` `no_ledger_entry`. No revoke.
- `charge.dispute.closed`:
  - `obj["status"] == "lost"` → if the ledger row (via `obj["payment_intent"]`) has `kind == "lifetime"` → `revoke_lifetime_purchase(db, row["uid"], pi, reason="dispute_lost")` and stop. Otherwise the customer comes from the charge: `charge_id = obj["charge"]` (`_dispute.py:422`, a str or an expanded dict). If it is a str, use `stripe.Charge.retrieve(charge_id).to_dict()["customer"]`, because `.get` does not exist on SDK objects (E-SDK). Then proceed exactly as a full refund with this customer. A Stripe error → `retry`.
  - `won` or any other status → `done`.

### 5.7 Ledger `stripe_payments/{payment_intent_id}`
- Row: `{"uid": uid, "kind": "subscription", "tier": <users/{uid}.stripe_tier after the write>, "subscription_id": sub_id, "invoice_id": <invoice id or None>, "granted": True, "created_at": iso_now}`. (v1.1) Lifetime rows: `{"uid", "kind": "lifetime", "tier": "family_estate", "subscription_id": None, "invoice_id": None, "amount_total": 50000, "currency": "usd", "granted": True, "created_at"}` (§5.8.1). Full refund / lost dispute adds `revoked: {at, reason}` (F2). These are the field names P1 reads at L159/L170 (`uid`, `kind`, `subscription_id`, `granted`) plus `tier` (v1.11 L423); `invoice_id` and `created_at` are additive.
- Payment-intent ids on `invoice.paid`:
  1. legacy `obj.get("payment_intent")` (string);
  2. else each `obj["payments"]["data"][i]["payment"]["payment_intent"]` (`_invoice.py:1525`, `_invoice_payment.py:42`);
  3. else `stripe.InvoicePayment.list(invoice=obj["id"], limit=10)` (param at `params/_invoice_payment_list_params.py:21`), `.to_dict()` and the same path.
  4. A Stripe error → `retry`.
  5. No PI found → log `ledger_pi_missing`, `done`. A later refund is then flag-only, which is fail-safe.
- Writes are merge, so they are idempotent. Which payload shape the live webhook endpoint's API version sends is **unverified** (U1).

### 5.8 Lifetime Family Estate, one-time $500 (v1.1, Eric E-1, t2747u)
**What E-1 changes.** `family_estate` becomes purchasable as a Stripe **one-time payment** (`mode="payment"`, $500.00 USD, no subscription). It is granted by the flag the readers already honour, `is_lifetime_family_estate: true` (`tier_gatekeeper.py:140-141`; `estate_planning_screen.dart:145`, `:170`; server-only in rules `:86`), on both docs. It never expires. It is revoked only by a full refund or a lost dispute. No subscription event ever touches it.

#### 5.8.1 Grant — `checkout.session.completed` with `metadata.purchase_kind == "lifetime"`
Steps, in order (any Firestore / Stripe / Auth exception → `retry`/500):
1. `uid` as §5.4 step 1 (no email fallback).
2. Checks, in order, each a `failed` with `review_required=True` and no write:
   - `obj["mode"] == "payment"` (`_session.py:2443`), else `mode_mismatch`;
   - `obj["payment_status"] == "paid"` (`:2487`), else `not_paid`;
   - `tier = (md.get("target_tier") or "").lower()` (v1.1.1 O5, as §5.4; malformed metadata → `failed tier_not_purchasable`, not a 500 retry loop) with `PURCHASE_MODE.get(tier) == "payment"`, else `tier_not_purchasable`;
   - `obj["amount_total"] == LIFETIME_PRICE_CENTS[tier]` (`:2269`) and `(obj["currency"] or "").lower() == "usd"` (`:2310`), else `amount_mismatch` (a paid buyer with a wrong amount is routed to manual review, never auto-granted or auto-refunded);
   - `pi = obj["payment_intent"]` (`:2460`) is a str starting `pi_`, else `grant_ids_missing`. `cid = obj["customer"]` (`:2323`): a str starting `cus_` (checkout sets `customer_creation="always"`, §8) or None.
3. Guest backstop: `auth_beta_facts(uid, None)`; anonymous → `failed` `grant_anonymous_uid`.
4. `email` as §5.4 step 5 (server-set `metadata.user_email`); None → uid doc only, `review_required`, `reason="grant_email_missing"`.
5. **Transaction** in the new `tier_gatekeeper.grant_lifetime_purchase(db, uid, email, pi, cid, tier, now) -> str` (returns `"granted"`, `"duplicate"`, `"already"` or raises `LifetimeGrantRefused(reason)`), so every write of `is_lifetime_family_estate` lives in `tier_gatekeeper.py` (T72 grep gate). `_run_txn`, all reads first: read `stripe_payments/{pi}`, `entitlements/{uid}`, `users/{uid}`, `users/{email}`, and `stripe_customers/{cid}` if cid.
   - `stripe_payments/{pi}` exists with `revoked` → abort, `failed` `revoked_payment` (a redelivered completion after a refund never re-grants; T73).
   - `stripe_payments/{pi}` exists with `granted` and no `revoked` → `done` (idempotent).
   - `stripe_customers/{cid}` exists with another uid → `failed` `customer_uid_conflict`.
   - Writes (merge): `users/{uid}` and `users/{email}`: `{"is_lifetime_family_estate": True, "updated_at"}` — **no** `stripe_tier`, `subscription_status`, `grace_period_until` or `stripe_customer_id` (those stay subscription-only, so the billing portal and the cancellation sweep never see the lifetime customer). `entitlements/{uid}.lifetime = {"tier": "family_estate", "payment_intent": pi, "customer_id": cid, "granted_at": now, "amount_total": 50000, "currency": "usd", "flag_preexisting": {<doc id>: bool for uid doc and email doc}}` — only when `entitlements.lifetime` is absent or revoked; if a different live lifetime PI is already recorded, append `pi` to `entitlements.lifetime.extra_payment_intents` and finish `review_required=True`, `reason="lifetime_duplicate_purchase"` (Eric decides any refund; core never refunds). `entitlements/{uid}.email = email`. `stripe_customers/{cid} = {"uid": uid}` if cid. Ledger `stripe_payments/{pi}` = lifetime row (§5.7).
   - `flag_preexisting` records whether each doc already had `is_lifetime_family_estate == True` (comp / admin / script grants: `scripts/set_owner_entitlements.py:59`, `upgrade_beta_testers_to_estate.py:136,147`), so a refund never removes a grant the purchase didn't create.
6. `enforce_entitlement(db, uid, email, now)` (unlock up to the new allowance).
7. (v1.1 Q7) If the merged profile then has `subscription_status in ("active","trialing")` and `stripe_tier` with `PURCHASE_MODE.get(stripe_tier) == "subscription"`: write `entitlements/{uid}.lifetime.overlap_subscription = {"tier": stripe_tier, "subscription_id": entitlements.stripe_subscription_id, "at": now}` (audit only) and add `review_reasons += ["lifetime_with_active_subscription"]` (informational, `review_required` unchanged). **No Stripe call** (no `Subscription.cancel/modify/delete`, no `Refund.create`).
8. `done`.

#### 5.8.2 Revoke — `revoke_lifetime_purchase(db, uid, payment_intent, reason, now)` (new, `tier_gatekeeper.py`)
Called only from the full-refund branch (`charge.refunded` with `refunded is True`, `_charge.py:2394`) and the lost-dispute branch (`charge.dispute.closed`, `status == "lost"`, `_dispute.py:475`) when the ledger row has `kind == "lifetime"`. A partial refund → `done`, no change (as v1.0). A dispute **created** → `dispute_review True` only (as v1.0).
1. `email = _fresh_email(db, uid)` (F3); also the `entitlements.email` recorded at grant, if different (both docs got the flag at grant).
2. Transaction (reads first): `entitlements/{uid}`, `stripe_payments/{pi}`, the user docs.
   - `stripe_payments/{pi}.revoked` already set → `done` (idempotent).
   - Write `stripe_payments/{pi}.revoked = {at, reason}` and `entitlements/{uid}.last_revoke.lifetime = {"subscription_id": None, "payment_intent": pi, "at": now, "reason": reason}` (the F2 marker).
   - Clear the flag (`is_lifetime_family_estate: False`, merge, existing docs only, never created) **only if** `entitlements.lifetime.payment_intent == pi` (or `pi` is in `extra_payment_intents`), **no other unrevoked lifetime PI remains**, and `flag_preexisting[<doc>]` is false for that doc. Otherwise log `lifetime_flag_kept:<why>`.
   - Mark `entitlements/{uid}.lifetime.revoked = {at, reason}` when no live lifetime PI remains.
3. Never writes `stripe_tier`, `subscription_status`, `beta_tester`, `tier`, `power_user`, Auth facts.
4. Then `_relock_hook(db, uid, [<docs whose flag was cleared>], [], now)` (P1 re-locks down to the remaining allowance via `enforce_entitlement`; empty list → P1's no-op). Returns `RevokeResult(cleared_doc_ids, False)`.
5. Exceptions propagate → `retry`/500.

#### 5.8.3 Lifetime holder who also subscribes: the bigger entitlement wins
- Subscription cancel / refund / payment-failed paths call `revoke_paid_tier` or write status fields only; none of them writes the lifetime flag (§6.2 rule 3; §5.5 last bullet). The cancel path that used to lock to Free (`payment_routes.py:238`) is replaced (§5.6).
- **Merge:** `load_entitlement_profile` ORs comp flags (incl. `is_lifetime_family_estate`) across both docs (P1 L278-279), and SA's `get_user_allowance` takes the bigger value item by item over `_tier_candidates` (paid, comp/lifetime → `family_estate`, beta; SA plan L423-440). So:
  - Lifetime + Gold (`estate`): coins `None` (Gold, unlimited), dailies 1,500 / 750 (`family_estate`).
  - Lifetime + Gold, then Gold cancelled: coins `None` (unlimited), dailies 1,500 / 750 (`family_estate`, Q6) — never below Gold on any item.
  - Lifetime alone: coins `None`, dailies 1,500 / 750 (Q6: "treated as Gold", Eric NET-646, 29 Oct 6:50 PM ET).
  - Lifetime + Founding Beta: coins `None`, dailies 1,500 / 750.
- App: the Estate screen grants access on `_isLifetime` (`estate_planning_screen.dart:145`, `:170`) read from the email doc, which the grant writes. The subaccount limit reader ignores the flag (`subaccount_routes.py:52`), named SUBACCOUNT-TIER-READER in §15.

#### 5.8.4 The $29/yr Estate bug (killed)
- `payment_routes.py:50-51` sells `family_estate` as `unit_amount 2900`, `interval "year"`, `mode='subscription'` (`:53`, `:55`); `tier_gatekeeper.py:185` maps it to a subscription Price with a mock default. v1.1 removes `"family_estate"` from both `:50-51` lists (Gold `estate` keeps today's sibling-owned price until the checkout-create sibling) and routes `family_estate` to the one-time branch (§8). The helper at `:174-204` drops the `:185` entry and raises `ValueError("not a subscription tier")` for any tier where `PURCHASE_MODE.get(tier) != "subscription"` (its only caller, `:254`, already catches `Exception` → `upgrade_url None`). Gate: T76.
- The app comment `stripe_service.dart:11` ("Estate ($29/yr)") is Dart; fixed in the DART-ENTITLEMENT dependency (§15).

---

## 6. `revoke_paid_tier` and `enforce_entitlement` — exact specs and ownership

### 6.1 Owner
**Core owns `enforce_entitlement`.** It lives in module `numista_backend/tier_gatekeeper.py` as function `enforce_entitlement(db, uid, email, now, sign_in_provider=None) -> dict`.
- **Responsibility:** the single reconcile point for one resolved Firebase uid. It loads the merged profile **with Firebase Auth facts** (N5), computes the coin limit item by item through `effective_limit` → `get_user_allowance`, then locks the newest overflow or unlocks oldest-first. It never deletes and never runs on an email-only key.
- **Call sites in this piece** (all with a resolved uid):
  1. the webhook after a grant (§5.4 step 7);
  2. the webhook after a renewal re-affirm (§5.5);
  3. `/subscription-status` own lookup (§7).
- **Call sites owned elsewhere:**
  - P1 `relock_after_revoke` (P1 L547-549, reached via `_relock_hook`);
  - later sibling pieces: add paths, by-id routes, `/api/collection/count` (`main.py:8722`), checkout create (v1.11 L628).
- It is **not** called by admin lookups (read-only), and **not** at checkout create in this piece. A Firebase Auth lookup before Stripe would turn an Auth outage into checkout failure, and it would break `tests/test_stripe_auth.py:42-69`, whose fake token has no Auth record.
- **Body: byte-identical to P1 §4.4 L287-323**, together with P1's `load_entitlement_profile` L250-284 and `_validate_relock_uid` L326-332. They are reproduced verbatim in §6.3. Core is the single definer; P1 must not paste them again (M1).

### 6.2 New code in `tier_gatekeeper.py`
New imports, beside SA A1's: `from google.cloud.firestore_v1.base_query import FieldFilter` (`base_query.py:187` in 2.26.0) and `from typing import Any, Dict, List, NamedTuple, Optional, Tuple`; (v1.1.1 O4) `from google.api_core import exceptions as google_api_exceptions` (`class GoogleAPIError` at `exceptions.py:63` in the pinned google-api-core 2.30.2; Appendix E, E4). `firebase_auth` comes from SA A1.
```python
def _run_txn(db, fn):
    """Single transaction seam: firestore.transactional(fn)(db.transaction())
    (google-cloud-firestore 2.26.0 transaction.py:335). Tests patch this name."""
    return firestore.transactional(fn)(db.transaction())

def _owner_keys(uid, email):
    """Coin-folder keys, de-duplicated, None skipped. Email lower-cased, as the token
    routes key it (main.py:3088-3102 per CoS readiness D2 note)."""
    keys = []
    for k in (uid, (email or "").strip().lower() or None):
        if k and k not in keys:
            keys.append(k)
    return keys

def count_unique_coins(db, uid, email, include_locked=False) -> int:
    """len(union of doc ids in users/{k}/coins for k in _owner_keys); with include_locked,
    plus ids in locked_coins/{k}/coins not already visible. Any read error RAISES (never 0;
    today's fail-open at :166-168 is not reused)."""

def lock_overflow_coins(db, uid, email, limit, reason, now) -> int:
    """_validate_relock_uid(uid, 'lock_overflow_coins') first (P1 L328). limit None -> 0.
    v1.11 L616-621 steps 1-5: group copies by id; sort time = to_epoch(created_at), else
    to_epoch(added_at), else 0; ties by id; a coin's time = its earliest copy; keep the first
    `limit`, move the rest: per <=200-copy chunk, one _run_txn that re-reads each source;
    if gone, skip; else set locked_coins/{owner_key}/coins/{coin_id} =
    {coin_id, source_path, data, locked_at: now, lock_reason: reason, sort_epoch}
    and delete the source. Returns copies moved. Errors raise."""

def unlock_user_coins(db, uid, email, limit) -> int:
    """v1.11 L622-627 steps 1-5: room = unlimited if limit is None else limit - visible;
    restore whole coins oldest-first by sort_epoch; <=200-copy chunks; if the target path
    exists -> set restore_conflict: True on the locked copy and count it; else set source =
    data and delete the locked copy; then clear legacy locked_pending_upgrade == True flags
    on visible coins in <=400 chunks. Returns restore_conflicts. Errors raise."""

class RevokeResult(NamedTuple):
    revoked_owner_keys: List[str]   # users/{D} doc ids actually nulled, unique, write order
    guard_skipped: bool             # True iff >=1 doc skipped by the other-subscription guard

class RevokeEmailUnresolved(Exception):
    """uid given but email unknowable (no entitlements.email, Auth get_user failed). Raised
    AFTER the uid doc and the sweep are committed; caller sets retry/500 (v1.11 ADV5)."""

_REVOKE_PAYLOAD = {"stripe_tier": None, "subscription_status": "canceled", "grace_period_until": None}

def revoke_paid_tier(db, uid, email, customer_id=None, revoked_subscription_id=None) -> RevokeResult:
    """Rules below. Never locks coins (P1 does, via _relock_hook)."""

# v1.1 (E-1)
def revoke_lifetime_purchase(db, uid, payment_intent, reason, now) -> RevokeResult:
    """§5.8.2. Clears is_lifetime_family_estate only for the PI that bought it, only on docs
    where flag_preexisting is False, only when no other live lifetime PI remains. Writes the
    F2 marker entitlements/{uid}.last_revoke.lifetime and stripe_payments/{pi}.revoked.
    Never writes stripe_tier / subscription_status / beta_tester / tier / power_user."""

def grant_lifetime_purchase(db, uid, email, payment_intent, customer_id, tier, now) -> str:
    """§5.8.1 step 5. The only writer (with revoke_lifetime_purchase) of is_lifetime_family_estate
    and entitlements/{uid}.lifetime. Raises LifetimeGrantRefused(reason) for revoked_payment /
    customer_uid_conflict; the handler maps it to failed + review_required."""

class LifetimeGrantRefused(Exception):
    pass

# v1.1.1 (BC-2): the only readers of is_lifetime_family_estate that payment_routes.py uses
def lifetime_flag_set(profile) -> bool:
    """True iff (profile or {}).get("is_lifetime_family_estate") is True. Pure; used by the
    status route for the `lifetime_family_estate` response key (§7)."""

def has_lifetime_flag(db, uid, email) -> bool:
    """§8 409 already_lifetime check. Read-only: for key in (uid, email), skipping empty keys and
    a repeat: snap = db.collection("users").document(key).get(); True on the first
    snap.exists and lifetime_flag_set(snap.to_dict() or {}). Firestore errors propagate
    (checkout maps them to today's 502). Writes nothing."""

def _fresh_email(db, uid) -> Optional[str]:
    """F3 (§5.5). firebase_auth.get_user(uid).email lower-cased; Auth error RAISES (caller ->
    retry); no Auth email -> entitlements/{uid}.email. Caller writes entitlements.email and
    logs email_changed when it differs."""
```

**`revoke_paid_tier` rules** (v1.11 L435-444, plus the CoS F2 return):
1. **Targets.**
   - (a) If `uid` is valid (non-empty str, no `@`): `users/{uid}`.
     - Email = the argument lower-cased, else `entitlements/{uid}.email`, else `firebase_auth.get_user(uid).email`. Lower-case it, and keep the raw form when it differs.
     - Add `users/{email_lc}` and, if different, `users/{raw}`.
     - If no email can be found, set the flag `email_unresolved`; an Auth error does not abort the revoke.
   - (b) If `uid` is None: `users/{email_lc}` if an email was given.
   - (c) **Sweep:** for `customer_id` (str starting `cus_`), `db.collection("users").where(filter=FieldFilter("stripe_customer_id", "==", customer_id)).stream()`, with no limit. More than 2 matches → log `revoke_sweep_many`.
   - Targets are de-duplicated by full path.
2. **Chunks of ≤400 targets, one `_run_txn` each.** (v1.1.2, MF-1) **Guard is per account, not per doc.** When `uid` is valid, read `entitlements/{uid}` once (entitlements are keyed by uid only; do not look up `entitlements/{D}` for an email key). If that doc exists with a non-empty `stripe_subscription_id` that is ≠ `revoked_subscription_id`: skip **every** rule-1a target for that uid (`users/{uid}`, `users/{email_lc}`, and `users/{raw}` if present) **and** any rule-1c sweep hit whose id is one of those emails; log `revoke_skip_other_sub`; set `guard_skipped=True`; do not null any of them. The handler flags the event for review (§5.6 step 7). Inside the transaction, read every remaining `users/{D}` (all reads before writes). For targets not skipped by the account-level guard:
   - Skip a doc that doesn't exist; it is never created.
   - Otherwise `transaction.set(ref, _REVOKE_PAYLOAD, merge=True)` (present nulls), and append D to `revoked_owner_keys`.
   - When `uid` is not valid (rule 1b / sweep-only), there is no `entitlements/{uid}` to read. Email keys are not entitlement keys, so a per-doc `entitlements/{D}` check is not used for them (T22 still nulls a legacy email doc with no entitlements). Sweep hits that are not this account's email docs are still revoked.
3. **Never writes** `beta_tester`, `is_lifetime_family_estate`, `is_ai_qc_account`, `tier`, `power_user`, Auth facts or anything in `entitlements` (v1.11 L447).
4. Any exception propagates. Committed chunks stay, because they only remove access, so a re-run is idempotent.
5. After all chunks: if `email_unresolved`, raise `RevokeEmailUnresolved`; otherwise return `RevokeResult(keys, guard_skipped)`.

### 6.3 Bodies adopted verbatim (builder copies by line number and diffs them; any difference = STOP)
From NET-827-P1 v1.0 (SHA 4530e3f6…2133), lines 250-332, **exactly**:
```python
def load_entitlement_profile(
    db,
    uid: Optional[str],
    email: Optional[str],
    sign_in_provider: Optional[str] = None,
    with_auth_facts: bool = True,
) -> Tuple[ dict, dict ]:
    """Merged view of users/{uid} and users/{email} plus server-derived Firebase Auth facts;
    raises on any read error. AuthFactsUnavailable (tier_gatekeeper, server plan v1.2 A2)
    propagates: callers answer 503 (routes) or retry/500 (webhook), never grant a tier
    and never lock.

    Closes CoS A2: entitlements.document(uid) is only read when uid is a non-empty non-email id.
    """
    has_valid_uid = bool(uid and isinstance(uid, str) and "@" not in uid)
    uid_doc = (db.collection("users").document(uid).get().to_dict() or {}) if uid else {}
    email_doc = (
        (db.collection("users").document(email).get().to_dict() or {})
        if (email and email != uid)
        else {}
    )
    ent = (
        (db.collection("entitlements").document(uid).get().to_dict() or {})
        if has_valid_uid
        else {}
    )
    profile = dict(email_doc)
    profile.update(uid_doc)                   # webhook writes stripe_tier to users/{uid}
    for k in ("is_lifetime_family_estate", "is_ai_qc_account", "beta_tester", "power_user"):
        profile[k] = bool(uid_doc.get(k) or email_doc.get(k))   # comp flags may live on either doc
    for k in _AUTH_KEYS:                      # never trust a stored copy of a server-only key (server plan A3)
        profile.pop(k, None)
    if with_auth_facts and has_valid_uid:     # never pass an email key (server plan A5)
        profile.update(auth_beta_facts(uid, sign_in_provider))   # raises AuthFactsUnavailable
    return profile, ent


def enforce_entitlement(
    db,
    uid: str,
    email: Optional[str],
    now: float,
    sign_in_provider: Optional[str] = None,
) -> Dict[str, Any]:
    """Reconcile visible and locked coins for one account.
    P1 contract: uid MUST be a resolved Firebase uid (non-empty string without '@').
    Never reconciles or locks on an email-only key or without Firebase Auth facts.
    Raises ValueError if uid is missing/email-like; raises AuthFactsUnavailable if
    Firebase Auth lookup fails or lacks creation_timestamp.
    """
    if not uid or not isinstance(uid, str) or "@" in uid:
        raise ValueError("enforce_entitlement requires a resolved Firebase uid (never an email-only key)")
    profile, ent = load_entitlement_profile(
        db, uid, email, sign_in_provider=sign_in_provider, with_auth_facts=True
    )
    limit = effective_limit(profile, ent, now, item="coins")
    visible = count_unique_coins(db, uid, email, include_locked=False)
    locked_moved = 0
    if limit is not None and visible > limit:
        locked_moved = lock_overflow_coins(db, uid, email, limit, reason="entitlement_reconcile", now=now)
        visible = count_unique_coins(db, uid, email, include_locked=False)
    restore_conflicts = 0
    if limit is None or visible < limit:
        restore_conflicts = unlock_user_coins(db, uid, email, limit)
        visible = count_unique_coins(db, uid, email, include_locked=False)
    total_with_locked = count_unique_coins(db, uid, email, include_locked=True)
    locked_count = max(0, total_with_locked - visible)
    return {
        "limit": limit,
        "visible": visible,
        "locked": locked_count,
        "locked_moved": locked_moved,
        "restore_conflicts": restore_conflicts,
    }


def _validate_relock_uid(uid: str, caller: str) -> None:
    """Hard guard required on both enforce_entitlement and lock_overflow_coins (P1 / CoS D1):
    lock_overflow_coins(db, uid, email, limit, reason, now) calls _validate_relock_uid(uid, 'lock_overflow_coins')
    before step 1 (if limit is None: return 0), so no lock call is ever reachable with uid=None or an email key.
    """
    if not uid or not isinstance(uid, str) or "@" in uid:
        raise ValueError(f"{caller} requires a resolved Firebase uid (never an email-only key)")
```
From NET-827 v1.11 (SHA 86f204f6…3733): `to_epoch` L554-571, `effective_limit` L592-603, `entitlement_ok` L606-607, **exactly** (`from datetime import datetime` is already imported at `tier_gatekeeper.py:5`):
```python
def to_epoch(val):
    """None if missing; 0.0 if present but unparseable (fails closed: treated as expired / oldest)."""
    if val is None:
        return None
    if hasattr(val, "timestamp"):            # Firestore Timestamp / DatetimeWithNanoseconds / datetime
        try:
            return float(val.timestamp())
        except Exception:
            return 0.0
    if isinstance(val, (int, float)):
        v = float(val)
        return v / 1000.0 if v > 1e11 else v  # millisecond epochs (as in creation_timestamp) → seconds
    if isinstance(val, str):
        try:
            return datetime.fromisoformat(val.replace("Z", "+00:00")).timestamp()
        except ValueError:
            return 0.0
    return 0.0


def effective_limit(profile, ent, now_ts, item="coins"):
    """None = unlimited. item is 'coins', 'deepdive' or 'invoice_scan'. The value is
    get_user_allowance(profile)[item] (server plan v1.2 A4): item by item, the bigger allowance
    wins, None beats any number. Never TIER_DAILY_ALLOWANCES[get_user_tier(...)] and never
    limits.get(get_user_tier(...))."""
    if profile.get("power_user") is True:     # today's bypass, tier_gatekeeper.py:238 (open risk 15)
        return None
    if item == "coins":
        until = to_epoch(ent.get("beta_special_until"))   # stored as Firestore Timestamp (A4)
        if until is not None and until > now_ts:  # unexpired Beta Special: unlimited coins on any tier
            return None
    return get_user_allowance(profile)[item]


def entitlement_ok(limit, count):
    return limit is None or count <= limit
```

---

## 7. `/subscription-status` own lookup (on top of SA A5 text, SA plan L508-560; v1.1 F4)
- The before-block is SA A5's proposed text (SA plan L510-518 and L555-559), **not** base `:144-149`. If SA's text is not present the build STOPs (GL-C1, §15).
- **Own lookup** (`is_own`, SA L511), **v1.1: the whole block runs in one worker thread** (F4):
```python
def _own_status(db, uid, email, now, provider):
    """Blocking work only (Firestore reads, Firebase Auth get_user, coin moves)."""
    rec = enforce_entitlement(db, uid, email, now, provider)
    profile, ent = load_entitlement_profile(db, uid, email, sign_in_provider=provider)
    return profile, ent, rec

# in the async route (from starlette.concurrency import run_in_threadpool):
profile, ent, rec = await run_in_threadpool(_own_status, db, caller_uid, caller_email, now,
                                            (_user.get("firebase") or {}).get("sign_in_provider"))
tier = get_user_tier(profile)
coin_limit = effective_limit(profile, ent, now)
daily_ai_allowance = {"deepdive": effective_limit(profile, ent, now, "deepdive"),
                      "invoice_scan": effective_limit(profile, ent, now, "invoice_scan")}
coin_count = rec["visible"]
```
  - `get_user_tier` and `effective_limit` are pure (no I/O) on the loaded `profile`/`ent`, so they run on the event loop safely. The second `load_entitlement_profile` is a cheap re-read after any lock/unlock; SA's lru_cache serves the Auth facts (N1 d).
  - The response keeps every current key (`:151-161`) plus SA's `unlimited`, and adds `locked`, `restore_conflicts`, `beta_special_active` (bool) and `beta_special_until` (ISO or null) from `ent` (v1.11 L630). (v1.1) It also adds `lifetime_family_estate` (bool, `lifetime_flag_set(profile)` on the merged profile; v1.1.1 BC-2, so the route never names the key) and **`lifetime_subscription_notice`** (Q7), computed live, not stored:
```python
TIER_DISPLAY_NAMES = {"pro": "Copper", "numismatist": "Silver", "dealer": "Platinum", "estate": "Gold"}  # tier_gatekeeper.py, v1.11 L265-270

def lifetime_subscription_notice(profile) -> Optional[dict]:
    paid = (profile.get("stripe_tier") or "").lower()
    if (profile.get("is_lifetime_family_estate") is True
            and profile.get("subscription_status") in ("active", "trialing")
            and PURCHASE_MODE.get(paid) == "subscription"):
        name = TIER_DISPLAY_NAMES[paid]
        return {"tier": paid, "tier_name": name, "action": "manage_subscription",
                "message": f"You now have Lifetime access. Your {name} subscription is still active; "
                           "you can cancel it in Manage Subscription."}
    return None
```
  It disappears by itself when the subscription is cancelled (`subscription_status "canceled"`, `stripe_tier None`). "Manage Subscription" is the existing portal route `POST /api/stripe/create-customer-portal` (`payment_routes.py:82` at ca4e3d33, `:84` at d132da60). A direct cancel screen is Stripe's `flow_data.type=subscription_cancel` (`billing_portal/_session_create_params.py:25`, `:98-102`), added by the GL-PORTAL sibling; core changes no portal code.
- `AuthFactsUnavailable` (raised inside the thread, re-raised by `run_in_threadpool`) → 503 `"Account check unavailable, try again"`; `except HTTPException: raise` is kept (SA L528-529).
- If `caller_uid` is empty or contains `@` (only the dev guest, `deps.py:77`), skip `_own_status` and use SA A5's path.
- **Admin / other value:** SA A5's read-only path unchanged; there is no reconcile for another user.
- Imports `get_user_profile`, `get_user_tier` and `get_coin_count` stay in `payment_routes.py` (patch targets at `tests/test_idor_fixes.py:478-480`).
- Test T62: `_own_status` is the only callee of `run_in_threadpool` in the route, and spies show `load_entitlement_profile`, `enforce_entitlement` and `firebase_auth.get_user` run in a different thread from the route body: each records `threading.get_ident()`, the route body's id is recorded by a spy on `routes.payment_routes.get_user_tier` (which runs on the event loop after the `await`), and every callee id ≠ the route body's id. (v1.1.1 O2: thread ids are compared; the main-thread assertion is dropped, because Starlette's `TestClient` runs the event loop in a portal thread, so it would pass without `run_in_threadpool`.)

---

## 8. Checkout create: guests must sign in, no unsellable tier, Lifetime one-time (inside `:46-80`, before `Session.create` at `:53`)
Insert after `:48`, before `:49`:
```python
        provider = (_user.get("firebase") or {}).get("sign_in_provider")
        if provider == "anonymous" or not user_email or not user_uid:
            raise HTTPException(status_code=403, detail={"error": "sign_in_required",
                                "message": "Please sign in or create an account to buy a plan."})
```
Replace `:49-51` with (v1.1: the `family_estate` entries leave `:50-51`; this kills the $29/yr bug, E-1):
```python
        tier = (req.tier or "").strip().lower()
        if tier not in PURCHASABLE_TIERS:
            raise HTTPException(status_code=400, detail={"error": "tier_not_purchasable"})
        if PURCHASE_MODE[tier] == "payment":
            return _create_lifetime_checkout(user_uid, user_email, tier)   # E-1, below
        unit_amount = 2900 if tier == "estate" else 499        # subscription prices: checkout-create sibling
        interval = "year" if tier == "estate" else "month"
```
Replace `:73` with (v1.1 A-c: `user_email` added to `subscription_data.metadata`):
```python
            metadata={"user_uid": user_uid, "user_email": user_email, "target_tier": tier,
                      "purchase_kind": "subscription"},
            subscription_data={"metadata": {"user_uid": user_uid, "user_email": user_email,
                                            "target_tier": tier, "purchase_kind": "subscription"}},
```
- **A-c (CoS addendum):** every subscription object Stripe creates from this session carries `metadata.user_uid` and `metadata.user_email` (`SessionCreateParamsSubscriptionData.metadata`, `_session_create_params.py:2941`, `:2972`). The webhook uses `user_uid` only as uid-resolution step 2 (§5.5); `user_email` is informational (F3: the write target email always comes from Auth). Test T48 (updated).

**New helper (E-1), in `payment_routes.py`:**
```python
def _create_lifetime_checkout(user_uid, user_email, tier):
    price_id = (os.getenv("STRIPE_PRICE_FAMILY_ESTATE") or "").strip()   # name already in code: tier_gatekeeper.py:185
    if not price_id.startswith("price_") or "Mock" in price_id:
        logger.error("lifetime_price_unconfigured")
        raise HTTPException(status_code=503, detail={"error": "lifetime_price_unconfigured"})
    if has_lifetime_flag(db, user_uid, user_email):     # one lifetime per account; v1.1.1 BC-2: the key is read in tier_gatekeeper only
        raise HTTPException(status_code=409, detail={"error": "already_lifetime"})
    md = {"user_uid": user_uid, "user_email": user_email, "target_tier": tier, "purchase_kind": "lifetime"}
    session = stripe.checkout.Session.create(
        payment_method_types=['card'],
        mode='payment',                                  # one-time; no subscription (E-1)
        customer_email=user_email,
        client_reference_id=user_uid,
        customer_creation='always',                      # webhook gets a cus_ for the map (_session_create_params.py:79)
        allow_promotion_codes=False,                     # exact $500.00; promos are the sibling's
        line_items=[{'price': price_id, 'quantity': 1}],
        success_url="https://numista.ai/#/settings?stripe=success",
        cancel_url="https://numista.ai/#/settings?stripe=cancel",
        metadata=md,
        payment_intent_data={"metadata": md},            # PI and its charge carry the uid (:279, :1057, :1072)
    )
    return {"checkout_url": session.url, "session_id": session.id}
```
- (v1.1.1, BC-2) The 409 check is `tier_gatekeeper.has_lifetime_flag(db, user_uid, user_email)` (§6.2): it reads `users/{uid}` and `users/{email}` exactly as the v1.1 loop did (`user_email` is already lower-cased at `payment_routes.py:50` at d132da60) and returns `True` on the first doc whose `is_lifetime_family_estate is True`. `payment_routes.py` imports `has_lifetime_flag` and `lifetime_flag_set` from `tier_gatekeeper` and **never names `is_lifetime_family_estate`** (0 today, Appendix E, E2), so T72's grep gate stays 0. The CoS fallback (narrow the grep to write patterns) is not used: the helper is feasible (read-only, no new dependency, same reads as v1.1).
- It runs inside the existing `try:`; `except HTTPException: raise` at `:76-77` passes 403 / 400 / 409 / 503 through; a Firestore or Stripe error → today's 502.
- **No default and no mock id:** `STRIPE_PRICE_FAMILY_ESTATE` is an existing env-var **name** (`tier_gatekeeper.py:185`, with the mock default `price_1FamilyEstateMockID`), but no deploy config sets it (Appendix V4). Setting it is **new config** at deploy time. Unset or mock → 503 before any Stripe call (T64). The Price object itself ($500.00 USD, one-time) is the named dependency **STRIPE-PRICE-LIFETIME** (§15), created later under Eric's Stripe YES. This plan makes no Stripe call.
- The webhook still checks the amount (`amount_total == 50000`, `usd`), so a misconfigured Price can never grant (§5.8.1, T67).
- The guest rule follows v1.11 L296 and Eric, 12 Nov 8:22 AM ET (CoS YES-PREP §7). It runs before any Stripe call and any Firestore write.
- `:54-58` and `:59-72` are **unchanged** for subscription tiers. Gold (`estate`) keeps today's 2900/yr until the checkout-create sibling sets prices (§15 GL-CHECKOUT).
- **No `billing_address_collection`, no country field, no US logic** (§10).
- No live impact: the app has no caller of `launchCheckoutSession` (E-GIT E14 and Appendix V4: only its definition at `stripe_service.dart:13`), and Stripe live is OFF.

---

## 9. Tests, fakes and commit order

### 9.0 Rules
All tests are mocked: no network, Firestore, Stripe or Firebase. `numista_backend/conftest.py:20-23` already MagicMocks the clients. SA §6.0's `_isolate` fixture (SA plan L642-648: `_auth_facts_by_uid.cache_clear()`, `app.dependency_overrides.clear()`) is reused.
- (v1.1.1 O6) The legacy `numista_backend/test_tier_gatekeeper.py` is **excluded**: it is not run (its `setUp`/`tearDown` delete real docs, SA plan §6.3 L846), and its edits are text-only (SA B-2/B-3). C-1 (§15.1) makes its email-keyed calls (`self.test_email`) raise `ValueError("uid required (N5)")`; that is expected and is not a regression.

### 9.1 Fakes (new, in `tests/test_net827_core.py`)
- **`FakeFirestore`**: an in-memory dict `{path: dict}`.
  - `collection(name).document(id)` gives `FakeRef(path)` with `.get()` (→ `FakeSnap(exists, id, reference, to_dict() -> deep copy or None)`), `.set(data, merge=False|True)` (merge = update that keeps present `None` and, as Firestore does, merges nested maps key by key; v1.1 needs this for `last_revoke.<kind>` and `lifetime`), `.delete()` and `.collection(sub)`.
  - `collection(path).stream()` yields FakeSnaps.
  - `.where(filter=FieldFilter(f, "==", v)).stream()` filters on equality. The fake reads `FieldFilter`'s public attributes, which the builder confirms in `base_query.py:187+`; if they differ, STOP and report.
  - `fail_on={op_or_path: Exception}` injects errors.
  - `ops` is a list recording every read and write in order.
- **`FakeTxn`** and `fake_run_txn(db, fn)`: call `fn(FakeTxn(db))`.
  - `FakeTxn.get(ref)` reads, while `.set` / `.delete` buffer.
  - The buffer commits only after `fn` returns. If `fn` raises, or `fail_commit` is set, nothing from that chunk is applied.
  - It **raises if a read follows a write** inside one transaction.
  - **(v1.1, C-3) Contention model.** Every doc in `FakeFirestore` has a `version` (int, bumped on every committed write). `FakeTxn.get(ref)` / `ref.get(transaction=t)` records `(path, version)` in the txn's read set. Commit takes one global `threading.Lock`, then compares each read-set version with the current one: any change → raise `google.api_core.exceptions.Aborted` and apply nothing; otherwise apply the buffer and bump versions. `fake_run_txn(db, fn)` mirrors `firestore.transactional` (`transaction.py:306`, `:311`): it re-runs `fn` with a fresh `FakeTxn` on `Aborted`, up to `MAX_ATTEMPTS = 5` (`base_transaction.py:44`), then raises `ValueError` like the real wrapper. `fake.aborts` counts aborts. A hook `after_read` (a `threading.Barrier(n)` in T88/T89) holds all threads so they read the same version before any commit — deterministic contention, no sleeps. **(v1.1.1 BC-3) Where the barrier fires:** T88 — on each thread's first **transactional** read of the counter doc (`ref.get(transaction=t)` inside `_txn`, attempt 1 only; re-runs after `Aborted` don't wait); T89 — on each thread's first **non-transactional** read, the profile read (`users/{id}.get()` reached from the copy's `get_user_profile(user_identifier)`, d132da60 `:368`). The fake's non-transactional `update(..., Increment(1))` applies immediately (no read set), which is how T89 reproduces today's race.
  - Patched with `patch("tier_gatekeeper._run_txn", fake_run_txn)`.
- **Fake Auth**: `patch("tier_gatekeeper.firebase_auth.get_user", side_effect=lambda uid: RECS[uid])`. RECS is a dict of `_rec(created_ms, providers=1)` (SA plan L671-675) with `rec.email` set. An unknown uid raises `Exception("not found")`. Fixtures:
  - `FOUNDER = _rec(1797310799999)`;
  - `POST = _rec(1797310800001)`;
  - `GUEST = _rec(1797310799999, providers=0)`.
- **Fake Stripe**:
  - `patch("routes.payment_routes.stripe.Webhook.construct_event", return_value=stripe.Event.construct_from(payload, "sk_test_dummy"))`. This is a real `StripeObject`, so `.to_dict()` is exercised and a stray `.get` fails;
  - `patch("routes.payment_routes.stripe.InvoicePayment.list")`;
  - `patch("routes.payment_routes.stripe.Charge.retrieve")`;
  - (v1.1) `patch("routes.payment_routes.stripe.Subscription.retrieve")` returning `stripe.Subscription.construct_from({...,"status":…,"metadata":{"target_tier":…}}, "sk_test_dummy")`;
  - (v1.1) `monkeypatch.setenv("STRIPE_PRICE_FAMILY_ESTATE", "price_test_lifetime500")` for E-1 checkout tests (a dummy id; no Stripe call is made);
  - spies on `stripe.Refund.create`, `stripe.Subscription.cancel` and `stripe.Subscription.delete`;
  - `monkeypatch.setenv("STRIPE_WEBHOOK_SECRET", "whsec_dummy")`.
  - Both `db` names are patched to one FakeFirestore: `patch.object(tier_gatekeeper, "db", fdb)` and `patch("routes.payment_routes.db", fdb)` (`payment_routes.py:15` imports `db`).

### 9.2 Test table (`numista_backend/tests/test_net827_core.py`)
| # | Area | Setup | Expect |
|---|---|---|---|
| T1 | single definitions | — | `git grep -c` = 1 each in `tier_gatekeeper.py` for `def enforce_entitlement`, `def revoke_paid_tier`, `def load_entitlement_profile`, `BETA_SIGNUP_CUTOFF_MS =`, `def get_user_allowance` |
| T2 | SDK object | real `stripe.Event` via construct_event mock; type `invoice.paid` | no AttributeError; event doc written |
| T3 | event id | payload without `id` | 400; no `stripe_events` write |
| T4 | claim | no doc / `done` / `processing` ts=now-10 / `processing` ts=now-61 / `retry` / `failed` | claim / skip_done / lease_active / claim / claim / claim |
| T5 | legacy doc | `{processed_at:"…", type:"x"}` (today's `:240` shape) | `skip_done`, 200, handler not called |
| T6 | duplicate | same event twice | second returns `skipped_duplicate`; `ops` shows one grant |
| T7 | grant ok | session completed: `client_reference_id=uid_P`, md purchase_kind subscription, target_tier `estate`, mode subscription, paid, `sub_1`, `cus_1`; Auth POST | `users/uid_P.stripe_tier=="estate"`, `entitlements/uid_P.stripe_subscription_id=="sub_1"`, `stripe_customers/cus_1.uid=="uid_P"`; `enforce_entitlement` called once with `uid_P`; `done` |
| T8 | no email fallback | no uid, `customer_email` set | `failed` `grant_uid_missing`; `users/{email}` not written |
| T9 | no tier default (v1.1) | purchase_kind `subscription` with target_tier missing / `sovereign` / `founding_beta`; and with `family_estate` | first three: `failed` `tier_not_purchasable`; `family_estate` as a subscription: `failed` `tier_mode_mismatch`; no write in any case |
| T10 | kind | purchase_kind missing / `beta` | `failed` `purchase_kind_unsupported`; no tier, no `beta_special_*` |
| T11 | not paid | payment_status `no_payment_required` / `unpaid` | `failed` `not_paid` |
| T12 | guest backstop | Auth GUEST | `failed` `grant_anonymous_uid`; no write |
| T13 | Auth outage at grant | `get_user` raises | `retry`, 500; zero `users`/`entitlements` writes |
| T14 | customer conflict | `stripe_customers/cus_1={uid:"other"}` | `failed` `customer_uid_conflict`; no write |
| T15 | renewal keeps tier | `users/uid_P.stripe_tier="estate"`, map cus_1→uid_P; invoice.paid without metadata | `stripe_tier` still `estate` (today: `pro`); `subscription_status active`; ledger row written |
| T16 | renewal uid unknown | no map, no metadata | `failed` `renewal_uid_unknown`; zero `users` writes |
| T17 | ledger shapes | (a) `payment_intent:"pi_1"`; (b) `payments.data[0].payment.payment_intent:"pi_2"`; (c) neither → `InvoicePayment.list` gives pi_3; (d) list empty | rows pi_1 / pi_2 / pi_3 = `{uid, kind:"subscription", tier, subscription_id, invoice_id, granted:True, created_at}`; (d) `done` + `ledger_pi_missing` |
| T18 | payment_failed | map known / unknown | `past_due`, grace ≈ now+3d / `failed` |
| T19 | sub.updated (v1.1 F2) | active / past_due / incomplete / canceled | status fields only, **`stripe_tier` never written** / log / log / cancellation path |
| T20 | cancel Founder+Gold | Founder uid_F, `users/uid_F.stripe_tier estate`, `users/f@x.com` exists, 5,000 coins in email folder | `users/uid_F.stripe_tier is None` (present null); `beta_tester`/`tier` untouched; `_relock_hook` called with `(fdb,"uid_F",["uid_F","f@x.com"],["cus_F"],now)`; zero coins moved; `git grep -c 'lock_overflow_coins(target_id, TIER_COIN_LIMITS' -- numista_backend/routes/payment_routes.py` = 0 |
| T21 | revoke guard | `entitlements/uid_X.stripe_subscription_id="sub_other"`; revoke for sub_1 | uid_X skipped; `guard_skipped is True`; event `done`, not `failed` |
| T21b | **MF-1: guard is per account** (v1.1.2) | uid doc `users/uid_X` and email doc `users/x@x.com` both `{stripe_tier: "estate", stripe_customer_id: "cus_1"}`; `entitlements/uid_X = {stripe_subscription_id: "sub_2", email: "x@x.com"}`; `revoke_paid_tier(fdb, "uid_X", "x@x.com", customer_id="cus_1", revoked_subscription_id="sub_1")` and the matching cancel webhook (`customer.subscription.deleted`, sub_1) | neither doc changes (`stripe_tier` stays `"estate"` on both); `guard_skipped is True`; `revoked_owner_keys == []`; event `done` with `review_required True` and `review_reasons` containing `revoke_skip_other_sub`, not `failed`. **Red-first against 64a7f110:** the same T21b on the unfixed tip revokes the email doc (`revoked_owner_keys == ["x@x.com"]`; webhook: `users/x@x.com.stripe_tier is None`, event still `done` / HTTP 200) and leaves the uid doc as `estate`, with no review flag. Log: `T21b_RED_FIRST_64a7f110_pytest.log`, SHA-256 `325ced77…edf1`. |
| T22 | revoke legacy | uid None, sweep finds `users/legacy@x.com` (`stripe_customer_id=cus_L`), no entitlements | nulled; keys `["legacy@x.com"]`; `guard_skipped` False |
| T23 | nothing to revoke | no docs | `failed` `nothing_to_revoke`; hook not called |
| T24 | revoke never creates | `users/{email}` absent | not created |
| T25 | revoke chunking | 401 sweep matches | 2 transactions (400 + 1); a commit failure on chunk 2 → chunk 1 stays, `retry` 500 |
| T26 | email unresolved | uid given, no entitlements.email, Auth raises | uid doc nulled and sweep done, then `retry` 500 |
| T27 | partial refund | `charge.refunded`, `refunded:false` | `done`; no change |
| T28 | refund no ledger | full refund, no `stripe_payments/pi` | `failed` `no_ledger_entry`; `revoke_paid_tier` spy not called; no `where` query in `ops` |
| T29 | refund ledger sub | ledger `{uid_P, subscription, sub_1, granted}` | revoke called with `customer_id=charge.customer, revoked_subscription_id="sub_1"`; hook gets `[charge.customer]` |
| T30 | dispute | created → `dispute_review True`; closed lost (charge id str, `Charge.retrieve` returns a StripeObject) → as T29; closed won → nothing | as stated; works only via `.to_dict()` |
| T31 | P1 seam contract | `_relock_hook` replaced by a spy returning `{"accounts_reconciled":[],"review_required":True,"review_reasons":["relock_skipped_no_uid"]}` | `done` with `review_required True`, `review_reasons` stored |
| T32 | N5 Founding not locked | `enforce_entitlement(fdb,"uid_F","f@x.com",now)`; 30 coins; Auth FOUNDER | `limit is None`; 0 moved; `get_user` called with `"uid_F"` |
| T33 | N5 negative control | same, Auth POST | limit 10; the 20 newest moved to `locked_coins/f@x.com/coins/*`; sources deleted; 30 docs still exist across both stores |
| T34 | forged Auth key | `users/uid_P._auth_created_ms=0`, Auth POST | popped; POST facts used; limit 10 |
| T35 | email key refused | `enforce_entitlement(fdb,"a@x.com",…)`; `lock_overflow_coins(fdb,None,…)` | `ValueError`; zero writes |
| T36 | count fails closed | fail_on stream | `count_unique_coins` raises (never 0) |
| T37 | locked counts toward 100 | 90 visible + 20 locked (one id in both coin folders) | `include_locked=True` → 110; duplicates counted once |
| T38 | unlock | 20 locked, limit None; one target already exists | 19 restored oldest-first; 1 `restore_conflict True`; returns 1 |
| T39 | lock chunking | 450 overflow copies | 3 transactions (200/200/50); copy+delete atomic per chunk |
| T40 | Gold/Silver/Estate ladder (v1.1 Q6) | — | `TIER_COIN_LIMITS["estate"] is None`, `["numismatist"] == 249`, **`["family_estate"] is None`**; for every item in (`coins`,`deepdive`,`invoice_scan`): `_bigger(_item_limit("family_estate", i), _item_limit("estate", i)) == _item_limit("family_estate", i)` (Estate ≥ Gold on every item); post-cutoff Gold → coin limit None |
| T41 | beta_tester unlimited | `{beta_tester:True}`, Auth POST | coins None; dailies 1500/750 |
| T42 | item by item | Founder + `stripe_tier dealer` | coins None; dailies 1500/750 |
| T43 | status own | token uid_F, provider password, Auth FOUNDER | 200; `stripe_tier=="founding_beta"`, `coin_limit is None`, `unlimited True`, `daily_ai_allowance=={"deepdive":1500,"invoice_scan":750}`; keys `locked`, `restore_conflicts` present |
| T44 | status Auth outage | `get_user` raises | 503 `"Account check unavailable, try again"`; zero coin writes |
| T45 | status admin other | admin token, `?uid=other` | no `locked_coins` write, no source delete |
| T46 | checkout guest | token `firebase.sign_in_provider="anonymous"`; and a token with `email=""` | 403 `{"error":"sign_in_required",…}`; `Session.create` not called; zero Firestore ops |
| T47 | checkout tier (v1.1) | `tier="sovereign"` / `"founding_beta"` / `"power_user"` | 400 `tier_not_purchasable`; `Session.create` not called. (`family_estate` is now sold one-time: T63) |
| T48 | checkout metadata (v1.1 A-c) | `tier="estate"` | kwargs: `mode=="subscription"`; `metadata=={user_uid, user_email, target_tier:"estate", purchase_kind:"subscription"}`; **`subscription_data.metadata == {"user_uid": uid, "user_email": email_lc, "target_tier": "estate", "purchase_kind": "subscription"}`**; no `payment_intent_data`; **no `billing_address_collection` key**; `customer_email`, `client_reference_id` as today |
| T49 | non-US never blocked | T7 plus `customer_details.address.country="CA"` | grant identical to T7; Refund/Subscription spies never called |
| T50 | regression | `tests/test_stripe_auth.py`, `tests/test_auth_security.py`, `tests/test_idor_fixes.py`, `tests/test_default_deny_auth.py`, `tests/test_tier_gatekeeper_beta.py`, SA's `tests/test_server_beta_allowance.py` (after §9.3) | all pass. (v1.1.1 O6) The legacy `numista_backend/test_tier_gatekeeper.py` is excluded: not run, text-only edits (§9.0) |
| T51 | grep gate | `git grep -n -E "US-only\|billing_address_collection\|rejected_non_us\|address.country" -- numista_backend` | empty |
| T52 | **same doc, all readers** (CoS addendum) | uid `uid_P`, email `p@x.com`; Auth POST; grant `estate` (T7 event) | every reader resolves `estate`: (a) `users/uid_P.stripe_tier` and `users/p@x.com.stripe_tier` both `estate`; (b) app-reader emulation = read `users/{auth email}` per `estate_planning_screen.dart:131,164,169` → `estate`; (c) `subaccount_routes._get_parent_tier(fdb, "p@x.com")` → `estate`; (d) `get_user_profile("uid_P")` and `get_user_profile("p@x.com")` (SA) → `stripe_tier == "estate"`; (e) `load_entitlement_profile(fdb,"uid_P","p@x.com")[0]["stripe_tier"] == "estate"`; (f) `enforce_entitlement(...)["limit"] is None`. Then cancel → all six resolve `None` / `"free"` consistently |
| T53 | **mismatch case** | pre-existing `users/p@x.com.stripe_tier="dealer"`, `users/uid_P.stripe_tier="pro"` (legacy split) | before any event: server merged = `pro` (uid wins, P1 L277), app/subaccount = `dealer`. Asserted and documented as the TIER-KEY-AUDIT case (§4A.5). After grant `estate`: all six readers = `estate`. After revoke: both docs present-null |
| T54 | grant email missing | md `user_email` empty and no `customer_email` | `users/uid_P` written, no email doc; `done` + `review_required True`, `reason "grant_email_missing"` |
| T55 | **F1: `power_user` is RX-dependent** | (a) `users/uid_P.power_user=True`; (b) only `users/p@x.com.power_user=True`; Auth POST; 30 coins | both: `enforce_entitlement(...)["limit"] is None`, 0 locked. Docstring: "documents the client-writable `power_user` bypass closed only by GL-RX (§15); this test must be re-read when RX ships." Cited by GL-RX |
| T56 | F2: late update after delete | grant estate (T7), then `customer.subscription.deleted` (sub_1), then a late `customer.subscription.updated` status `active` (sub_1) | after delete `stripe_tier None`, `last_revoke.subscription.subscription_id=="sub_1"`; after the late update: `stripe_tier` still `None`, `subscription_status` still `canceled`, log `stale_after_revoke` |
| T57 | F2: refund then update | grant, full refund (ledger pi_1), then `customer.subscription.updated(active)`; and a redelivered old `invoice.paid` (pi_1, `created` before the refund) | `stripe_tier None` after each; `stripe_payments/pi_1.revoked` set; `Subscription.retrieve` may return `active`, still no tier (checks iii / iv) |
| T58 | F2: new renewal restores | T57 state, then `invoice.paid` with new pi_2, `created` > `last_revoke.at`; `Subscription.retrieve` → `active`, metadata `target_tier estate` | `stripe_tier=="estate"` on both docs; ledger pi_2 granted; with `Subscription.retrieve` → `canceled` instead: no tier, `reaffirm_refused:ii`; with retrieve raising: `retry` 500 |
| T59 | **A-b: customer-id resolution** | map `stripe_customers/cus_1={uid:"uid_P"}`; `customer.subscription.updated` status `canceled` and separately `customer.subscription.deleted`, objects `{id:"sub_1", customer:"cus_1", status, metadata:{}}` (no uid, no email) | both resolve `uid_P`; `revoke_paid_tier` called with `uid_P`, `customer_id="cus_1"`; `users/uid_P` and `users/p@x.com` nulled; `_relock_hook` gets `["cus_1"]` |
| T60 | A-b: no map, no metadata | `users/legacy@x.com.stripe_customer_id="cus_L"`; `customer.subscription.deleted` `{customer:"cus_L", metadata:{}}` | `handler_uid None`; the sweep nulls `users/legacy@x.com`; no `last_revoke` written (no uid); `done` |
| T61 | F3: email changed | grant with `p@x.com`; Auth now returns `P2@X.com` for uid_P; `invoice.payment_failed`; and a cancellation | writes go to `users/uid_P` and `users/p2@x.com`; `users/p@x.com` not written by payment_failed; `entitlements.email=="p2@x.com"`; `review_reasons` has `email_changed`; Auth raising → `retry` 500, zero `users` writes; Auth record without email → falls back to `entitlements.email` |
| T62 | F4: status off the event loop | status own lookup with spies | `run_in_threadpool` called once with `_own_status`; `load_entitlement_profile`, `enforce_entitlement`, `firebase_auth.get_user` each record a `threading.get_ident()` different from the route body's (recorded by a spy on `get_user_tier`; v1.1.1 O2: thread ids compared, no main-thread check); response unchanged vs T43 |
| T63 | **E-1 checkout one-time** | token uid_P / `p@x.com`; `tier="family_estate"`; env `STRIPE_PRICE_FAMILY_ESTATE=price_test_lifetime500` | `Session.create` kwargs: `mode=="payment"`, `line_items==[{"price":"price_test_lifetime500","quantity":1}]`, `customer_creation=="always"`, `allow_promotion_codes is False`, `metadata` and `payment_intent_data.metadata` == `{user_uid, user_email, target_tier:"family_estate", purchase_kind:"lifetime"}`; **no `subscription_data`**, no `price_data`, no `recurring` |
| T64 | E-1 price unconfigured | env unset / `price_1FamilyEstateMockID` / `"prod_x"` | 503 `lifetime_price_unconfigured`; `Session.create` not called |
| T65 | E-1 already lifetime | `users/p@x.com.is_lifetime_family_estate=True` | 409 `already_lifetime`; `Session.create` not called. (v1.1.1 BC-2) The 409 comes from `tier_gatekeeper.has_lifetime_flag` (spy called once with `(fdb, "uid_P", "p@x.com")`). Helper unit cases: flag on the uid doc only → `True`; on the email doc only → `True`; neither, a missing doc, or `False` → `False`; `email=None` → only `users/uid_P` read; zero writes in every case |
| T66 | **E-1 one-time grant** | `checkout.session.completed`: mode `payment`, `payment_status paid`, `amount_total 50000`, `currency usd`, `payment_intent pi_L`, `customer cus_L`, md lifetime/family_estate, `client_reference_id uid_P`; Auth POST | `users/uid_P` and `users/p@x.com`: `is_lifetime_family_estate True`; **no `stripe_tier`, `subscription_status`, `stripe_customer_id` written**; `entitlements/uid_P.lifetime.payment_intent=="pi_L"`; ledger `stripe_payments/pi_L.kind=="lifetime"`; `stripe_customers/cus_L.uid=="uid_P"`; `enforce_entitlement` → **coins `None`** (unlimited, Q6), dailies 1500/750, 0 coins locked even with 5,000 coins; `done`. Duplicate delivery → one grant |
| T67 | E-1 grant guards | each of: mode `subscription`; `payment_status unpaid`; `amount_total 2900`; `currency eur`; `payment_intent None`; target_tier `estate` with purchase_kind lifetime; Auth GUEST | `failed` with `mode_mismatch` / `not_paid` / `amount_mismatch` / `amount_mismatch` / `grant_ids_missing` / `tier_not_purchasable` / `grant_anonymous_uid`; zero `users` writes |
| T68 | **E-1 refund revoke** | T66 state; `charge.refunded` `refunded:true`, `payment_intent pi_L` | flag `False` on both docs; `stripe_payments/pi_L.revoked.reason=="refunded"`; `entitlements/uid_P.last_revoke.lifetime.payment_intent=="pi_L"`; `revoke_paid_tier` spy **not** called; no `where` sweep; `_relock_hook` called with `["uid_P","p@x.com"]`, `[]`. Partial refund (`refunded:false`) → no change. Redelivery → `done`, no second write |
| T69 | **E-1 lost-dispute revoke** | T66 state; `charge.dispute.created` then `charge.dispute.closed` `status lost`, `payment_intent pi_L` | created: `dispute_review True`, flag kept; closed lost: same end state as T68 with `reason "dispute_lost"`; closed `won`: flag kept |
| T70 | E-1 preexisting flag kept | `users/p@x.com.is_lifetime_family_estate=True` set before purchase (comp); grant then full refund | email doc flag stays `True` (`flag_preexisting`), uid doc flag `False`; log `lifetime_flag_kept:preexisting`; merged profile still lifetime |
| T71 | **E-1 subscription cancel doesn't drop Estate** | T66 lifetime + T7 Gold (`stripe_tier estate`, sub_1); then `customer.subscription.deleted` sub_1 | before: coins None, dailies 1500/750; after: `stripe_tier None`, **`is_lifetime_family_estate` still True on both docs**, `entitlements.lifetime` unchanged; `get_user_allowance(merged)` == **`{"coins":None,"deepdive":1500,"invoice_scan":750}`** (Q6: ≥ Gold on every item); app-reader emulation (`estate_planning_screen.dart:141-148` on the email doc) → access True; P1 seam called; `enforce_entitlement` limit `None`, 0 coins locked with 5,000 coins (never 10) |
| T72 | **E-1 no subscription event touches Estate** | T66 state; then each of `invoice.paid`, `invoice.payment_failed`, `customer.subscription.updated` (active / past_due / canceled / unpaid), `customer.subscription.deleted`, subscription-kind full refund, `charge.dispute.closed` lost on a subscription PI | after every event: `is_lifetime_family_estate` True on both docs and `entitlements.lifetime` byte-equal to before (`FakeFirestore.ops` show no write to either field). Grep gate: `git grep -n "is_lifetime_family_estate" -- numista_backend/routes/payment_routes.py` = 0 and in `tier_gatekeeper.py` the write sites are only inside the lifetime grant helper and `revoke_lifetime_purchase` (v1.1.1 BC-2: the payment_routes gate holds because the §8 409 check calls `has_lifetime_flag`; the read-only helpers `lifetime_flag_set` / `has_lifetime_flag` are reads, not write sites) |
| T73 | E-1 no re-grant after refund | T68 state; redeliver the original `checkout.session.completed` (new event id) | `failed` `revoked_payment`; flag stays `False` |
| T74 | M9 set-equality | — | `set(PURCHASE_MODE) == set(PURCHASABLE_TIERS)`; `PURCHASE_MODE["family_estate"] == "payment"`; the other four `"subscription"`; `LIFETIME_PRICE_CENTS == {"family_estate": 50000}`. The checkout-create sibling adds `set(PURCHASABLE) == set(PURCHASABLE_TIERS)` |
| T75 | E-1 duplicate lifetime purchase | T66, then a second paid session `pi_L2` (e.g. two tabs) | flag stays True; `extra_payment_intents == ["pi_L2"]`; `review_required`, `lifetime_duplicate_purchase`; no refund call (Refund spy not called). Refund of `pi_L` alone → flag kept (`pi_L2` live) |
| T76 | **E-1 $29/yr bug gone** | grep gates + helper | `git grep -n -E 'in \["estate", "family_estate"\]' -- numista_backend/routes/payment_routes.py` empty; `git grep -c "STRIPE_PRICE_FAMILY_ESTATE" -- numista_backend/tier_gatekeeper.py` = 0; `tier_gatekeeper.create_upgrade_checkout_session("u","e@x.com","family_estate",…)` raises `ValueError` before any Stripe call (Session.create spy not called) |
| T77 | E-1 non-US lifetime never blocked | T66 plus `customer_details.address.country="CA"` | grant identical to T66; Refund spy never called |
| T78 | **Q7 notice shown** | lifetime flag + `stripe_tier` ∈ {pro, numismatist, dealer, estate}, `subscription_status active` (and `trialing`) | status `lifetime_subscription_notice == {"tier": t, "tier_name": n, "action": "manage_subscription", "message": "You now have Lifetime access. Your <n> subscription is still active; you can cancel it in Manage Subscription."}` with n = Copper/Silver/Platinum/Gold; for Gold the exact string "You now have Lifetime access. Your Gold subscription is still active; you can cancel it in Manage Subscription." |
| T79 | Q7 notice absent | lifetime only; subscription only; lifetime + `canceled`; lifetime + `past_due`… (`past_due` treated as not active); lifetime + `stripe_tier` `founding_beta`/`sovereign` | `lifetime_subscription_notice is None` |
| T80 | **Q7 never cancels / refunds** | T66 grant on top of T7 Gold, then status | `entitlements/uid_P.lifetime.overlap_subscription.tier == "estate"`; `review_reasons` has `lifetime_with_active_subscription`; spies `stripe.Subscription.cancel`, `.delete`, `.modify` and `stripe.Refund.create` never called; `stripe_tier` still `estate`; grep gate: `git grep -n -E "Subscription\.(cancel|delete|modify)\(|Refund\.create\(" -- numista_backend/routes/payment_routes.py numista_backend/tier_gatekeeper.py` empty |
| T81 | **C-1 / N5: Founder via legacy checks** | `check_and_enforce_coin_limit("uid_F", uid_for_auth="uid_F")` with 5,000 coins; `check_and_increment_daily_usage("uid_F", "deepdive", uid_for_auth="uid_F")` ×1,501; Auth FOUNDER; empty profile doc | coin check `True`; dailies: 1,500 `True` then `False` (founding row via `get_user_allowance`, not 3); `firebase_auth.get_user` called with `"uid_F"` |
| T82 | C-1 negative control | same with Auth POST | coin check 403 at 11 coins, `stats.limit == 10`; dailies 3 then refuse |
| T83 | **C-1: `:409` uses `get_user_allowance`** | Founder + `stripe_tier estate` (tie on coins → `get_user_tier` names `estate`, whose row is 500/250) | deep dive allowed 1,500 times (`get_user_allowance(...)["deepdive"]`), not 500; grep gate `git grep -c "allowance = TIER_DAILY_ALLOWANCES.get(" -- numista_backend/tier_gatekeeper.py` = 0 and `git grep -c "get_user_profile(user_identifier)$" -- numista_backend/tier_gatekeeper.py` = 0 |
| T84 | C-1: no uid, no guess | `check_and_enforce_coin_limit("a@x.com")` and `check_and_increment_daily_usage("a@x.com","deepdive")` with no `uid_for_auth` | `ValueError("uid required (N5)")`; zero Firestore reads/writes; SA L5/L7 (`'u1'`) still pass |
| T85 | **C-2: cancel lock line gone** | grep gates on the core branch (cut from d132da60) | `git grep -c "lock_overflow_coins(target_id" -- numista_backend/routes/payment_routes.py` = 0; `git grep -c 'TIER_COIN_LIMITS\["free"\]' -- numista_backend/routes/payment_routes.py` = 0 |
| T86 | **C-2: cancel respects Founding Beta and Lifetime** | `_relock_hook` replaced by a spy implementing P1's contract (`enforce_entitlement` per revoked key's uid); 5,000 coins each; cancel (`customer.subscription.deleted`) for: (a) Founder+Gold, (b) Lifetime+Gold (POST), (c) plain POST Gold | (a) limit None, 0 moved; (b) limit None, 0 moved, lifetime flag intact; (c) limit 10, the 4,990 newest moved to `locked_coins` (negative control) |
| T87 | **C-3: `family_group_id` ignored** | profile `{family_group_id: "g1"}` (client-forged), `family_groups/g1` exists or not | allowance = the caller's own (e.g. Free 3/1); **no read or write of `family_groups/*`** in `ops`; counter on `users/{id}` only |
| T88 | **C-3: atomic check+increment under contention** | limit 3 (Free deep dive), counter at 0; 10 threads call `check_and_increment_daily_usage` at once through the contention fake (§9.1, v1.1) with the barrier on each thread's first transactional read of the counter doc (§9.1, v1.1.1 BC-3) | exactly 3 return `True`, 7 return `False`; final `deepdive_count == 3`; `fake.aborts >= 1` (contention really happened); every attempt re-read before commit |
| T89 | C-3 negative control (proves the fake detects the race; v1.1.1 BC-3) | a **labelled verbatim copy** of `git show d132da60:numista_backend/tier_gatekeeper.py` lines `:367-420` (the whole old `check_and_increment_daily_usage`; quoted with line numbers in Appendix E, E3), kept in the test file as the string constant `D132DA60_TIER_GATEKEEPER_367_420` with the comment `# verbatim copy: git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '367,420p'`, and exec'd into a namespace bound to `tier_gatekeeper`'s `db` (the FakeFirestore), `get_user_profile`, `get_user_tier`, `TIER_DAILY_ALLOWANCES`, `firestore`, `datetime`, `timezone`. Counter doc `users/u1` = `{last_usage_date: today, deepdive_count: 0}` (no reset branch, no `family_group_id`), Free (limit 3); 10 threads; the barrier on each thread's first non-transactional profile read (§9.1); the copy's `update(..., Increment(1))` (`:416-419`) applies immediately | a **plain, passing** test (no `xfail`): `True` count > 3 **and** final `deepdive_count` > 3 (overshoot proven, so T88's "exactly 3" is meaningful); `hashlib.sha256(D132DA60_TIER_GATEKEEPER_367_420.encode()).hexdigest() == "a81cf759deabd049c44390170c5820c8beaca5de0b00bb7dda0a5311efd12e44"` (the 54 lines, LF, trailing newline; the copy stays verbatim); production code never imports or execs the copy |
| T90 | C-3: contention exhausted | fake aborts every commit | after 5 attempts (`MAX_ATTEMPTS`, `base_transaction.py:44`) → `UsageUnavailable`; also a non-`Aborted` `google.api_core.exceptions.ServiceUnavailable` raised on the transactional read → `UsageUnavailable` (v1.1.1 O4); counter unchanged. The route-level 503 is the sibling gate GL-503-CALLERS (§15): no route in this piece calls the function |
| T91 | C-3: day rollover inside the txn | stored `last_usage_date` = yesterday, `deepdive_count 3`, Free | first call today `True`, stored `{last_usage_date: today, deepdive_count: 1, invoice_scan_count: 0}` in one transaction; no separate reset `set` outside the txn |
| T92 | **BC-1: daily counters are RX-dependent** (v1.1.1) | Free (Auth POST), counter doc `users/uid_P` = `{last_usage_date: today, deepdive_count: 3}` (limit 3 reached); `check_and_increment_daily_usage("uid_P", "deepdive", uid_for_auth="uid_P")` → `False`; then a client-style write straight to the fake, (a) `users/uid_P.deepdive_count = 0` (merge), (b) separately `users/uid_P.last_usage_date = <yesterday>` | after (a) and after (b): the next call returns `True` (the allowance is reset; the C-3 transaction trusts the stored counter). Docstring: "documents the client-writable daily-counter bypass (`deepdive_count`, `invoice_scan_count`, `last_usage_date`) closed only by GL-RX (§15); this test must be re-read when RX ships." Cited by GL-RX |
### 9.3 SA test rows changed because core sets `estate: None`, `numismatist: 249`
SA's "plain" expectations assume estate 1000 (SA plan L710 P1, L718 P9, L771 R12-plain; E-DOC D6). Exact edits in `tests/test_server_beta_allowance.py`; (v1.1.2) also the `fake_db` fixture and R7, below. The P1/P8/P9/R12 edits are C1 (already landed). The fixture and R7 edits are **C3**, with the §7 `_own_status` path:
- P1 plain: `T == 'estate'` (paid wins the tie); `A` unchanged.
- P9 plain: `A == {None, 500, 250}`.
- R12 plain: same as R12 under `NET827`.
- (v1.1 Q6) **P8** (`tests/test_server_beta_allowance.py:186-195` at d132da60): `:191` `T(p) == 'founding_beta'` → `'family_estate'` (both candidates now rank unlimited; `get_user_tier` keeps the first, `:238-240`); `:195` `{'coins': 2500, …}` → `{'coins': None, 'deepdive': 1500, 'invoice_scan': 750}`. `A(p) == FB` at `:192` is unchanged. This extends M8 from 3 to 5 SA assertions; CoS to note.
- (v1.1 C-1) **L5 / L7** (`:260-270`, `:278-281`) still pass unchanged: they call with `'u1'` (no `@`), which C-1 treats as the uid (§15.1).
- The `NET827` patch.dict becomes a no-op and stays.
- (v1.1.2, a) **`fake_db` also patches `routes.payment_routes.db`.** §7's own lookup calls `_own_status(db, …)` with `payment_routes.db` (`payment_routes.py:15` at 64a7f110: `from routes.deps import db, logger, get_current_user`). The fixture at 64a7f110 `tests/test_server_beta_allowance.py:28-37` (identical at d132da60) only patches `tier_gatekeeper.db`:
```python
@pytest.fixture
def fake_db():
    """Replaces tier_gatekeeper.db with an explicit fake: users/{id} does NOT exist
    unless a test sets snap.exists = True and snap.to_dict.return_value = <a real dict>."""
    db = MagicMock(name="fake_db")
    snap = MagicMock(name="snap")
    snap.exists = False
    snap.to_dict.return_value = None
    db.collection.return_value.document.return_value.get.return_value = snap
    with patch.object(tier_gatekeeper, "db", db):
        yield db, snap
```
  Change only the `with` line (`:36`) to also patch the route's `db`, same fake:
```python
    with patch.object(tier_gatekeeper, "db", db), patch("routes.payment_routes.db", db):
        yield db, snap
```
  Without this, T50 fails after §7: a throwaway of 64a7f110 + the §7 route, fixture unchanged, gave 7 failed / 46 passed (R1, R2, R4, R5, R10, R12, R13; unpatched `payment_routes.db` makes the lifetime/comp checks truthy, so the tier comes back as `family_estate`). The same code with this dual-patch: 53 passed, 0 failed. Applied in C3, not C1 (harmless if applied earlier, but required only once `_own_status` reads `payment_routes.db`).
- (v1.1.2, b) **R7 faults the §7 own-lookup path.** Today (`:417-420` at 64a7f110, identical at d132da60):
```python
def test_R7_loader_raises_503(fake_db, no_count):
    with patch('routes.payment_routes.get_user_profile', side_effect=AuthFactsUnavailable('x')):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 503
```
  After §7, the own path (`is_own`, uid without `@`) no longer calls `get_user_profile`; it runs `_own_status` (plan §7; `enforce_entitlement` then `load_entitlement_profile` on `payment_routes.db`). The old patch therefore does not inject the fault, and R7 can pass by accident (a real Auth failure or an unpatched db). Rewrite to inject `AuthFactsUnavailable` on `_own_status`, the §7 helper, which the route already maps to 503 (`except AuthFactsUnavailable` around `run_in_threadpool(_own_status, …)`):
```python
def test_R7_loader_raises_503(fake_db, no_count):
    with patch('routes.payment_routes._own_status', side_effect=AuthFactsUnavailable('x')):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 503
```
  `_own_status` is defined in plan §7 and lands in `payment_routes.py` in C3 (it is not present at 64a7f110). This rewrite is therefore applied in **C3**, the same commit as `_own_status`; `unittest.mock.patch` would raise `AttributeError` on the C2 tree. Expected result is unchanged: 503. Proof (one throwaway SA-file run on a `/tmp` copy of 64a7f110 + the §7 route + the dual-patch fixture + this R7, then deleted): new R7 passed (503); a throwaway negative control with the old `get_user_profile` patch and healthy `firebase_auth.get_user` returned 200, not 503; 54 passed in that run (53 SA tests + the negative control). The worktree was not modified.
- This edits an SA-owned test file (M8).

### 9.4 Commit order
Local feature branch cut from `ca4e3d33`, **after** SA v1.2 commits (1)(2) are on it. (v1.1) Those exist now: `0560f94f` and `d132da60` on box branch `server-beta/allowance-free10-ca4e3d33`, Code Review PASS (826b066c…9c5e). So core's branch is cut from **`d132da60`**, and the builder anchors every edit by text, using the d132da60 line map in §15.1. Each commit is green.
- **C1** `tier_gatekeeper.py`:
  - ladder 2 lines, `PURCHASABLE_TIERS`, `_run_txn`, `to_epoch`, `effective_limit`, `entitlement_ok`, `_owner_keys`, `count_unique_coins`, `load_entitlement_profile`, `_validate_relock_uid`, `RevokeResult`, `RevokeEmailUnresolved`, `revoke_paid_tier`;
  - the §9.3 edits;
  - tests T1 (partial), T21-T26, T34, T36, T37, T40-T42.
  - The old `lock_overflow_coins` / `unlock_user_coins` stay, so `payment_routes.py:226,238` still import.
- **C2**:
  - `tier_gatekeeper.py` new-signature lock/unlock and `enforce_entitlement`;
  - `payment_routes.py` webhook rewrite (§5) incl. `_relock_hook`;
  - tests T2-T20, T27-T33, T35, T38, T39, T49, T52-T54.
- (v1.1.2, MF-1) **C2-MF1**, a follow-up commit on `64a7f110`, **before C3** (already-landed C1/C2 are not rewritten): the §6.2 rule 2 account-level guard in `revoke_paid_tier`, the §5.6 review flag, and tests T21b (unit + webhook). T21b is written red-first against 64a7f110.
- (v1.1.3) **C2-ESTATE**, after C2-MF1 and **before C3**: the Dart Estate access gate and T-ESTATE-1..8 (§9.5). It is Dart-only (plus its unit tests) and does not touch `payment_routes.py` or `tier_gatekeeper.py`, so it can sit in front of C3 without widening C3. Already-landed C1/C2 are not rewritten. Slot justification: MF-1 (backend revoke guard) lands first; the Estate rule is an access fix that must not wait for the C3 status/checkout work; C3 does not depend on the Dart helper.
- **C3** `payment_routes.py`: status own lookup via `_own_status` (§7, F4) and checkout guards, A-c metadata and `_create_lifetime_checkout` (§8, E-1); tests T43-T48, T50, T51, T62-T65, T76.
- (v1.1 placement) **C1** also gets `PURCHASE_MODE`, `LIFETIME_PRICE_CENTS`, `grant_lifetime_purchase`, `LifetimeGrantRefused`, `revoke_lifetime_purchase`, `_fresh_email`, (v1.1.1 BC-2) `lifetime_flag_set`, `has_lifetime_flag`, the `create_upgrade_checkout_session` guard and `:185` removal; tests T55, T74. **C2** also gets §5.5 (F2/F3/A-b) and §5.8 (lifetime grant/revoke); tests T56-T61, T66-T73, T75, T77.
- (v1.1) **C4** `tier_gatekeeper.py`: C-1 and C-3 fixes to `check_and_enforce_coin_limit` / `check_and_increment_daily_usage` (§15.1), `UsageUnavailable`, `TIER_DISPLAY_NAMES`, `lifetime_subscription_notice`; tests T78-T84, T87-T92. C-2 is done by C2 (the webhook rewrite removes the line); T85/T86 run in C2. Q6 ladder line in C1 with the §9.3 P8 edits (T40).
- **Then P1's commit(s) on the same branch** (GL-4). Nothing is pushed, merged or deployed between C2 and P1.

---

### 9.5 Estate access gate (v1.1.3, CoS decision)
CoS decision, in the scope Eric delegated: in the app, Estate access goes **only** to accounts that bought the $500 Lifetime Family Estate. Copper, Silver, Platinum and Gold do **not** get Estate. `@numista.ai` staff accounts may keep it, but only via an **explicit staff allowlist**, never a domain match. The Dart Estate gate must **fail closed** on error or unknown state. MF-1 is accepted (unchanged from v1.1.2). G1 per-tier price IDs remain a deploy gate.

**Citations (64a7f110; the file is identical at ca4e3d33 — `git diff ca4e3d33 64a7f110 -- numista_mobile/lib/screens/estate_planning_screen.dart` is empty):**
- `_uid` is the Auth email, not the Firebase uid: `estate_planning_screen.dart:131-132` (`FirebaseAuth.instance.currentUser?.email ?? ''`). The listener reads `users/{_uid}`, i.e. the email doc (`:162-165`).
- **Copper / `pro` grant:** `_hasEstateAccess` at `:141-148`, specifically `:144` `_subscriptionTier == 'pro'`.
- **Gold grant (also today):** `:143` `_subscriptionTier == 'estate'`. `:142` also grants `stripe_tier == 'family_estate'` even without the lifetime flag. `:146-147` also grant `_isAiQc` and `_isBetaTester`.
- **`@numista.ai` domain match:** `:148` `_uid.endsWith('@numista.ai')`.
- **Fail-open path:** `:181-182` `onError: (_) { … setState(() { _subscriptionTier = 'family_estate'; _tierLoaded = true; }); }`.
- Lifetime already grants via `:145` `_isLifetime` / `:170` `data['is_lifetime_family_estate'] == true`. That path stays, and becomes the only paid path.
- Silver (`numismatist`) and Platinum (`dealer`) are not named in the getter today, so they are already denied unless one of the other clauses hits. The new tests still require they stay denied.

**Server-side Estate check (cited, not rewritten in C2-ESTATE):**
- `subaccount_routes.py:46-53` `_get_parent_tier` reads `users/{parent_email}` and returns `(stripe_tier or tier or "free")`.
- `create_subaccount` at `:74-85` caps `free` at 1 and `pro` at 5, and treats **every other** tier as unlimited. There is no `has_estate_access` predicate and no read of `is_lifetime_family_estate`. This is the existing sibling **SUBACCOUNT-TIER-READER** (§15, R11). Until that sibling ships, a lifetime-only holder still looks like `free` for sub-account limits, and Gold/Silver/Platinum look unlimited. `family_settings_screen.dart:122-125` also labels `userTier == 'estate'` as "Unlimited Sub-Accounts (Estate Tier)". C2-ESTATE does not change those; the sibling should use the same predicate as §9.5 (lifetime flag or staff allowlist, never Gold, never a domain match).

**Do not reuse `AuthService.isAdmin`.** `auth_service.dart:43` still returns true for `email == 'jseaman1204@gmail.com' || email.endsWith('@numista.ai')`, in addition to a cached custom claim (`:54-55`). That is a domain match, which this decision forbids for Estate.

**Staff allowlist — no existing Estate staff field; open decision on membership.** Searched at 64a7f110: there is no `estate_staff` (or similar) key. Closest existing primitives are the Firebase custom claim `admin` (`routes/deps.py:88-95`; the email allowlist there was intentionally removed) and `users.admin`, which is already in `_serverOnlyKeys` (`firestore.rules:85-87`). Those are not an Estate staff list. `config/{document=**}` (`firestore.rules:181-184`) is writable only by the Admin SDK but **readable by any signed-in client**, so a staff-email doc there would leak the list unless rules change.

- **Proposed default (no new field, no rules YES):** a code constant, e.g. `kEstateStaffAllowlist`, of exact lower-cased emails and/or Firebase uids. Membership is exact equality only — never `endsWith('@numista.ai')`. Tests inject the set, so they do not depend on production names. The constant can start empty until Eric names the staff accounts.
- **Open decision (Eric):** who is on the list, and whether to keep the code constant or later replace it with a Firebase custom claim or a server-only config doc. A config doc that denies client reads, or a new users-doc key, **must not be client-writable** and **needs Eric's own rules YES** (GL-RX). This errata does not invent such a field.

**Implementation (C2-ESTATE):**
- Add a pure helper `hasEstateAccess({required bool isLifetimeFamilyEstate, required bool staffAllowlisted})` that returns true iff either flag is true. It does not take `stripe_tier`, `beta_tester`, `is_ai_qc_account`, or an email domain.
- Add `isEstateStaff(email, uid, {allowlist})` that lower-cases the email, trims both, and checks exact membership. Empty email/uid never matches.
- `estate_planning_screen.dart`: `_hasEstateAccess` calls those helpers. Drop `:142-144` and `:146-148` from the grant path.
- **Fail closed:** `onError` sets `_subscriptionTier = 'free'`, `_isLifetime = _isAiQc = _isBetaTester = false`, `_tierLoaded = true` (and a retry affordance). A timeout with no snapshot does the same. A missing or null profile (`snap.data() ?? {}`, already at `:168`) stays non-granting. An empty Auth email (`:158-161`) already fail-closes; keep that.
- No push, deploy, or rules edit in this commit.

**Tests (T-ESTATE-1..8), red-first against 64a7f110.** Prefer a pure unit file `numista_mobile/test/estate_access_test.dart` so the predicate can run under `flutter test` (or `dart test`) without a widget pump. A widget test for the `onError` / timeout path stays required at build time, as in the old DART-ESTATE-GATE row.

| ID | Case | Input | Expected |
|---|---|---|---|
| T-ESTATE-1 | Copper denied | `stripe_tier: "pro"`, no lifetime flag, not on the allowlist | `hasEstateAccess` is false |
| T-ESTATE-2 | Silver denied | `stripe_tier: "numismatist"`, otherwise the same | false |
| T-ESTATE-3 | Platinum denied | `stripe_tier: "dealer"`, otherwise the same | false |
| T-ESTATE-4 | Gold denied | `stripe_tier: "estate"`, otherwise the same | false |
| T-ESTATE-5 | $500 Lifetime granted | `is_lifetime_family_estate: true`, even if `stripe_tier` is `"pro"` or `"estate"` | true |
| T-ESTATE-6 | staff allowlist hit granted | email or uid is an exact member of the injected allowlist; no lifetime flag; `stripe_tier` free | true |
| T-ESTATE-7 | `@numista.ai` not on the allowlist denied | email `someone@numista.ai`, not in the allowlist, no lifetime flag, even with `stripe_tier: "estate"` or `beta_tester: true` | false (domain match must not grant) |
| T-ESTATE-8 | error / timeout / null profile denied | snapshot stream error; or no snapshot before timeout; or `snap.data()` null / missing doc | gate locked / upgrade state; `hasEstateAccess` is false; must not set `_subscriptionTier = 'family_estate'` |

Also assert: `stripe_tier: "family_estate"` without the lifetime flag is denied; `is_ai_qc_account` / `beta_tester` alone are denied. `isEstateStaff` never uses `endsWith`.

**Red-first status on this box (15 Nov 2026):** `flutter` and `dart` are not installed (`command -v flutter` / `command -v dart` both empty). The tests were **not runnable here**, and no throwaway Flutter run was started. By inspection of the cited 64a7f110 lines (identical at ca4e3d33): T-ESTATE-1 and T-ESTATE-4 would fail today (`:144`, `:143` grant); T-ESTATE-2 and T-ESTATE-3 would already pass unless another clause hits; T-ESTATE-5 would already pass (`:145`, `:170`); T-ESTATE-6 would fail (no allowlist helper yet); T-ESTATE-7 would fail (`:148` grants); T-ESTATE-8 would fail on error (`:181-182` fail-open). The worktree was not copied or edited for a proof run.

## 10. Bindings

**N5 (hard gate before NET-827 go-live).**
- `load_entitlement_profile` pops `_AUTH_KEYS` and calls `auth_beta_facts(uid, sign_in_provider)` whenever uid is valid (P1 L280-283).
- `enforce_entitlement` always passes `with_auth_facts=True` (P1 L302-304).
- Gate: T32, T33, T34 pass and `git grep -c "profile.update(auth_beta_facts(uid, sign_in_provider))" -- numista_backend/tier_gatekeeper.py` = 1.

**N1 (Auth outage = 503 for everyone).** Accepted as designed, and bounded:
- (a) In the grant, the Auth check (§5.4 step 4) runs before any write. An outage gives `retry`/500 and Stripe redelivers, so no paid grant is lost.
- (b) Status → 503.
- (c) (v1.1, F4 corrected) the status route runs **all** of its blocking work, `enforce_entitlement`, `load_entitlement_profile` (Firestore reads plus Auth `get_user`), in one `run_in_threadpool(_own_status, …)` call (§7, T62); only pure computation stays on the event loop. v1.0's claim covered `enforce_entitlement` only. The webhook is a sync handler body inside `async def` today (`payment_routes.py:166-167`); it is not changed here (Stripe retries on slowness) and is noted as R9.
- (d) SA's lru_cache means at most one lookup per uid per instance.
- The "skip Auth when coins are already unlimited" shortcut is **rejected**: Founding Beta changes the *daily* allowance too (Gold 500/250 → 1500/750), so skipping would mis-report it.

**N3 (v1.1, F1 rewrite):** the RX rules change is a **go-live STOP** (GL-RX, §15), not just defence in depth.
- At ca4e3d33 `_serverOnlyKeys()` (`numista_mobile/firestore.rules:85-88`) is `tier, stripe_tier, beta_tester, is_lifetime_family_estate, is_ai_qc_account, is_bot_account, sandbox_cleared, admin`, and `isOwner` (`:13-15`) lets the owner create/update both `users/{email}` and `users/{uid}` (`:96-104`) with any other key (Appendix V5).
- This piece makes `power_user` live: `effective_limit` returns `None` for `power_user is True` (§6.3, verbatim v1.11), `load_entitlement_profile` ORs it across both docs (P1 L278-279), and `/subscription-status` → `enforce_entitlement` → unlock with `limit None`. So until RX ships, **any signed-in user can self-grant unlimited by writing `power_user: true`** (T55 documents it).
- GL-RX = the full v1.11 20-key list (v1.11 L1353, L1521-1524; open risks 14/15 at L1739-1740) **plus `family_group_id` (v1.1 C-3; absent from v1.11, `grep -c family_group_id` = 0, Appendix C) **plus the three daily-usage counter keys (v1.1.1 BC-1, CoS N1; Appendix E, E1) = 24 keys**: `tier`, `stripe_tier`, `beta_tester`, `is_lifetime_family_estate`, `is_ai_qc_account`, `is_bot_account`, `sandbox_cleared`, `admin`, `creation_timestamp`, `power_user`, `stripe_customer_id`, `stripe_subscription_id`, `beta_special_until`, `beta_special_purchased`, `locked_pending_upgrade`, `purchase_kind`, `subscription_status`, `grace_period_until`, `_auth_created_ms`, `_auth_is_anonymous`, **`family_group_id`**, **`deepdive_count`**, **`invoice_scan_count`**, **`last_usage_date`**. Re-anchored to ca4e3d33 (`:85-88`; deny-all `:334-337`), per M3; the rules file is unchanged at d132da60 (`:85-88`, Appendix C).
- This piece writes `stripe_customer_id`, `subscription_status`, `grace_period_until` and (E-1) `is_lifetime_family_estate` on client-visible user docs; the last is already server-only (`:86`). The new collections `entitlements`, `stripe_customers`, `stripe_payments` and `locked_coins` have no `match` block (E-GIT E11 count = 0), so the deny-all at `:334-337` covers them.
- The email-doc dual-write does **not** open a Gold self-grant (`stripe_tier`/`tier` are server-only on every `users/{id}` doc). The self-grant risk is `power_user` (and, for the legacy reader at `tier_gatekeeper.py:146-152`, `creation_timestamp`, which SA v1.2 stops reading).
- (v1.1.1, BC-1) The C-3 transaction (§15.1) reads and writes `deepdive_count`, `invoice_scan_count` and `last_usage_date` on `users/{user_identifier}` (today `tier_gatekeeper.py:402-418` at d132da60; the counter name is `f"{feature_type}_count"`, `:411`, `:417`). None of the three is server-only today (`firestore.rules:85-88`), so until RX ships any signed-in user can write `deepdive_count: 0` (or move `last_usage_date`) and reset the daily allowance; the atomic transaction closes the race only. **T92** documents this RX-dependent bypass and GL-RX cites it. No app code writes or reads these keys (`git grep` over `numista_mobile/lib` and both rules files = 0 at ca4e3d33 and d132da60; Appendix E, E1), so making them server-only breaks no client; the backend writes them with the Admin SDK, which rules don't apply to.
- No rules change is made in this piece.

**N4:** `/subscription-status` may return `stripe_tier: "founding_beta"`, `coin_limit: null` with `unlimited: true`, and nulls inside `daily_ai_allowance`. The app reads none of these today (E-GIT E14: no `founding_beta|daily_ai_allowance|coin_limit` in `numista_mobile/lib`; the route has no caller). The Dart `refreshEntitlement` sibling must tolerate both, and is a go-live dependency.

**N2:** this piece never deletes. A guest reaching the status own lookup is Free and is locked above 10 (never deleted) until GUEST-FIFO-10 says otherwise.

**Guests must sign in before buying:** §8 (route `payment_routes.py:32-80`, create call `:53`); backstop §5.4 step 4.

**11 Nov decisions:**
| Decision | Where honoured |
|---|---|
| Founding Beta = UNLIMITED coins + 1,500 deep dives + 750 scans/day | SA A2b/A4 consumed; T32, T43 |
| Paid vs beta: bigger allowance wins, item by item | `effective_limit` → `get_user_allowance[item]`; T42 |
| `beta_tester` holders unlimited | SA `_tier_candidates`; T41; revoke never writes the flag |
| Gold unlimited; paid outranks beta grant (tie → paid) | ladder `estate: None` (C1); T40; SA P1/P2 |
| Signed-in Free over 10: LOCKED, never deleted | lock = move to `locked_coins`; T33 |
| Guest FIFO is separate (GUEST-FIFO-10) | not built; N2 |
| Locked coins COUNT toward the 100-coin minimum | `count_unique_coins(include_locked=True)`; T37 (used by the Beta sibling) |
| Legacy no-ledger full refund / lost dispute = flag-only manual review | §5.6; T28 |
| $30 Beta Special stays as it is | no Beta code; `beta` kind grant → `failed` (T10) |

**Non-US (Eric, 11 Nov 7:05 PM ET): NEVER block, refund or cancel non-US buyers; marketing stays US-only.**
- This piece adds no country read, no `billing_address_collection`, no non-US refund/cancel and no tombstone (T48, T49, T51).
- **NET-827 v1.10 lines this piece must NOT inherit** (file SHA 504f0538…f612; text in E-DOC D7):
  - **L26:** "checkout is US-only" binding;
  - **L105:** U1 US-only row;
  - **L327:** `billing_address_collection="required"` at create;
  - **L409-413:** completion US-only check (reject / refund / cancel non-US, `us_country_unreadable`);
  - **L425:** `rejected_non_us_subscription_ids` on `invoice.paid`;
  - **L1721:** open risk 1 rewritten for US-only;
  - **L1742:** item 22, US-only enforcement fields;
  - **L1843-1851:** change-list rows 2, 4, 8, 10 (the US rows; rows 3, 5, 6, 7, 9 in that range are not US rules and are also not inherited here);
  - **L1889:** "Decision 2 (US-only checkout)" closure row.

**SAG D2 finding on NET-827-P1 (quoted exactly).** File `/workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md`, SHA-256 `064e41e39df74ab21b6fa2ac57f085f15d1537877754cbc3233697962f49a6fa`, line 17 and lines 50-53 (E-DOC D2):

> | D2 | MINOR | −1 | L129 (prose), L399–L435 / L545 (code) | Raw-case email folder promised but only lower-cased email passed to `enforce_entitlement` |

> ### D2 — MINOR (−1)
> **Where:** L129 (prose: pairs uid with lower-cased email “and raw-case `rec.email` / raw-case key … so both … folders are handled together”); code at L399–L402, L428–L435, L519, L545–L547 collects raw-case variants then passes only the lower-case email to `enforce_entitlement`.  
> **Minimum repair:** Carry the raw-case key through `accounts_to_lock` and pass it to the count/lock/unlock calls (or state the exact v1.11 owner-key argument and drop the raw-case promise).  
> **Regression risk:** Low. Current code can only under-lock (uncounted coins lower the visible count). Lazy `/api/stripe/subscription-status` reconcile corrects it. No over-lock possible.

- **Core's position:** CoS F3 (`COS_BUILD-READINESS…:95-98`, `:107-110`) made D2 an accepted minor and flagged it to this sibling.
- Core keys coin folders by `uid` and the **lower-cased** email only (`_owner_keys`), matching the token routes.
- The raw-case folder is not counted: under-lock only, never over-lock.
- `revoke_paid_tier` *does* null a raw-case `users/{raw}` doc (tier removal, v1.11 L434), so no paid access is left behind.
- A raw-case coin-folder fix would change the `count_unique_coins` / lock / unlock signatures P1 calls, so it is not done here (Q5).

---

## 11. Interfaces

### 11.1 What NET-827-P1 (4530e3f6…2133) depends on from core
| # | P1 needs (P1 cite) | Core provides (module.function → shape) | Status |
|---|---|---|---|
| I-1 | event claim/lease on `stripe_events/{event_id}` (L71) | `payment_routes.claim_event(snap_dict, now) -> 'claim'\|'skip_done'\|'lease_active'`; `claim_event_txn(transaction, ref, now)`; `_finish(ref, status, **fields)`; statuses `done`/`retry`/`failed`; fields `reason: str`, `review_required: bool`, `review_reasons: list[str]` | match (+ legacy `processed_at` rule) |
| I-2 | `revoke_paid_tier(db, uid, email, customer_id=None, revoked_subscription_id=None)` (L72) | `tier_gatekeeper.revoke_paid_tier(...) -> RevokeResult(revoked_owner_keys: list[str], guard_skipped: bool)`; raises `RevokeEmailUnresolved` | **M2** |
| I-3 | `guard_skipped` bool (CoS F2.3-F2.4) | field of `RevokeResult` | match (F2.4 STOP not triggered) |
| I-4 | `swept_customer_ids` (CoS F2.1) | computed by the core handler (§5.6 step 3) and passed to `_relock_hook` | match |
| I-5 | `to_epoch(val)`, `effective_limit(profile, ent, now_ts, item="coins")`, `entitlement_ok(limit, count)` (L73) | `tier_gatekeeper`, v1.11 text verbatim (§6.3) | match |
| I-6 | `count_unique_coins(db, uid, email, include_locked=False) -> int` (P1 L306, L310, L315) | same; raises on error | match |
| I-7 | `lock_overflow_coins(db, uid, email, limit, reason, now) -> int`, `_validate_relock_uid` first (P1 L309, L328) | same | match |
| I-8 | `unlock_user_coins(db, uid, email, limit) -> int` (restore_conflicts) (P1 L313) | same; `limit=None` = unlimited room | match |
| I-9 | `load_entitlement_profile(db, uid, email, sign_in_provider=None, with_auth_facts=True) -> (profile, ent)` (P1 L250-284) | defined by core with P1's exact text | **M1** |
| I-10 | `enforce_entitlement(db, uid, email, now, sign_in_provider=None) -> {"limit","visible","locked","locked_moved","restore_conflicts"}` (P1 L287-323) | defined by core with P1's exact text | **M1** |
| I-11 | `_validate_relock_uid(uid, caller) -> None` (P1 L326-332) | defined by core (its `lock_overflow_coins` needs it) | **M1** |
| I-12 | place where step 4 runs (P1 §4.1 L95-108 targets `:233-238`) | `payment_routes._relock_hook(db, handler_uid, revoked_owner_keys, swept_customer_ids, now) -> {"accounts_reconciled": list, "review_required": bool, "review_reasons": list[str]}`, called at cancellation, full refund (subscription and beta) and lost dispute | **M4** |
| I-13 | ledger `stripe_payments/{pi}` = `{uid, kind, tier, subscription_id, granted}` (P1 L159, L167-170) | §5.7 (+ `invoice_id`, `created_at`) | match; PI shape unverified (U1) |
| I-14 | `entitlements/{uid}` fields `stripe_subscription_id`, `email`, `beta_special_until`, `dispute_review` (P1 L129, L168, L172) | written in §5.4 / §5.6 | match |
| I-16 (v1.1) | P1's `relock_after_revoke` for a lifetime revoke | `_relock_hook(db, uid, cleared_doc_ids, [], now)` from §5.8.2 (empty customer list) | new call site; P1 must accept an empty `customer_ids` (P1's signature accepts it: `customer_ids: Optional[Iterable[str]]`, P1 L524-530 — `def relock_after_revoke(` at L524, `customer_ids` at L528; Appendix E, E5) |
| I-17 (v1.1) | `entitlements/{uid}.last_revoke.{subscription,lifetime}`, `.lifetime`, `stripe_payments/{pi}.revoked` | written only by core handlers | P1 reads none of them; noted so P1 doesn't write them |
| I-15 | Stripe objects as dicts (P1 U2, L852) | core `.to_dict()`s every SDK object it passes on | **M10** |

### 11.2 What core consumes from Server Allowance v1.2 (2a4ed531…0a07) — never redefined
| # | SA symbol (SA plan line) | Signature → shape | Core use |
|---|---|---|---|
| S-1 | `BETA_SIGNUP_CUTOFF_MS = 1797310800000` (L196) | int ms | T1 grep = 1 |
| S-2 | `_AUTH_KEYS = ("_auth_created_ms", "_auth_is_anonymous")` (L199) | tuple | `load_entitlement_profile` pop |
| S-3 | `class AuthFactsUnavailable(Exception)` (L202) | — | webhook → retry; status → 503 |
| S-4 | `@functools.lru_cache(maxsize=50000) _auth_facts_by_uid(uid) -> (int, bool)` (L207-216) | — | tests `cache_clear()` |
| S-5 | `auth_beta_facts(uid, sign_in_provider=None) -> {"_auth_created_ms": int, "_auth_is_anonymous": bool}` (L219-231) | raises on `@` / any failure | grant step 4; `load_entitlement_profile` |
| S-6 | `get_user_profile(user_identifier, uid_for_auth=None, sign_in_provider=None) -> dict` (L337) | — | status admin path only (SA A5) |
| S-7 | `get_user_tier(user_profile) -> str` (L443) | — | status `stripe_tier` |
| S-8 | `get_user_allowance(user_profile) -> {"coins","deepdive","invoice_scan"}` (None = unlimited) (L453) | — | `effective_limit` |
| S-9 | `founding_beta` rows: coins None, dailies 1500/750; `free: 10`; `sovereign`/`power_user` None (A2b L246-312, B-1 L599-602) | — | T32, T41 |
| S-10 | `from firebase_admin import auth as firebase_auth` in `tier_gatekeeper` (A1, L167-186) | — | revoke email lookup; test patch target |
| S-11 | status-route A5 text (L500-561) | before-block | §7 |

### 11.3 Mismatches flagged
- **M1:** P1 §4.4 prints full bodies of `load_entitlement_profile`, `enforce_entitlement` and `_validate_relock_uid`. Core owns them (task scope) and adopts them verbatim (§6.3). CoS should rule that P1's build treats them as present, and STOPs if any `git grep -c "def <name>"` ≠ 1 or the text differs.
- **M2:** P1's prose (L103-107, L126) treats the `revoke_paid_tier` result as the key list. Core returns the `RevokeResult` NamedTuple, so P1 unpacks it: `revoked_owner_keys, guard_skipped = revoke_paid_tier(...)`.
- **M3:** P1 and v1.11 cite `a3d7dca2`. The two code files are byte-identical at `ca4e3d33` (same blobs, E8), so their line numbers hold. `numista_mobile/firestore.rules` differs (deny-all `:334-337` at ca4e3d33 vs v1.11's `:345-348`); RX must re-anchor.
- **M4:** P1 §4.1's old text (`:233-238`) is consumed by core C2. P1 re-anchors on the `_relock_hook` body and replaces it with `return relock_after_revoke(db, handler_uid, revoked_owner_keys, swept_customer_ids, now)` (P1 L524-530 signature; positional match).
- **M5:** P1 L57 puts `unlock_user_coins` outside P1; core owns it. Consistent; noted only.
- **M6:** SA v1.2 is **not built**: E5 is empty at ca4e3d33, and the only build attempt stopped on `a3d7dca2`, where the holds are ancestors.
- **M7:** Gold-unlimited / Silver-249 belongs to neither SA (SA L602 defers it to NET-827 §4.5) nor P1. Core takes it (C1).
- **M8:** The core ladder change flips 3 SA "plain" expectations (§9.3). Core edits them; CoS should note this.
- **M9 (v1.1, ACCEPTED with condition; updated for E-1):** `PURCHASABLE_TIERS` (now five names incl. `family_estate`) plus `PURCHASE_MODE` is the single source. The checkout-create sibling derives `PURCHASABLE` (cents, interval) from it, carries a `family_estate` row with `mode "payment"` and 50000 cents, and asserts `set(PURCHASABLE) == set(PURCHASABLE_TIERS)` (T74 is core's side).
- **M11 (CoS addendum):** today the webhook writes the paid tier to `users/{uid}` (`payment_routes.py:210-213`), while the app (`estate_planning_screen.dart:130-131,162-169`), `subaccount_routes.py:48-52` and the rules model (`firestore.rules:69-73`) read `users/{email}`. SA's `get_user_profile` reads only one caller-named doc. Core dual-writes the tier fields to both docs, with uid as the identity key (§4A.4). Existing split data → separate ticket TIER-KEY-AUDIT (§4A.5).
- **M10:** Stripe 15.2.1 has no `StripeObject.get` (E-SDK). This affects today's `:196-208` and any dict-style use of SDK objects in v1.11 or P1 (U2).

---

## 12. Rollback
- Plan only, so there is nothing to roll back now.
- Build-time: delete the local feature branch before any merge. Nothing is pushed.
- Post-deploy (a separate future YES):
  - redeploy the previous Cloud Run revision;
  - data core writes is additive: `entitlements`, `stripe_customers`, `stripe_payments`, `stripe_events.status` fields, and present-null tier fields on revoked users;
  - coins in `locked_coins` come back with `unlock_user_coins(..., limit=None)`, as an Admin-SDK script under its own YES.
- No rules or index change needs rollback.
- (v1.1, E-1) A lifetime grant made in error is undone with `revoke_lifetime_purchase` (it respects `flag_preexisting`); this is an Admin-SDK action under its own YES, and refunds stay Eric's.

## 13. Risks
- **R1:** Founding Beta locked at 10 if SA isn't merged first. Mitigation: GL-C1 STOP and T1/T32.
- **R2:** A core-only deploy has no cancel re-lock (under-lock = revenue leak, never a lockout). GL-4: never deploy C2 without P1.
- **R3:** The webhook payload shape depends on the endpoint API version (where the invoice keeps its subscription and PI). Core reads both shapes and fails safe (no ledger → flag-only refund). It is verified in the gated sandbox step (U1).
- **R4:** Legacy subscribers with no `stripe_customers` map: renewals → `failed` + review, with the tier kept; cancellations → sweep by `users.stripe_customer_id`. That field is client-writable until RX, but a forged value can only remove the forger's own tier (v1.11 L443).
- **R5:** `payment_status == "paid"` only, so 100%-off / F&F sessions fail closed until the promo sibling lands.
- **R6:** The billing portal still trusts client-writable `users/{id}.stripe_customer_id` (`:102-105`) until the portal fix (v1.11 L451) ships in a sibling.
- **R7:** `revoke_paid_tier` leaves the legacy `tier` field, and SA reads `stripe_tier or tier` (SA L430). An admin-set `tier` survives a refund, as v1.11 L447 intends.
- **R8:** Auth outage → 503 on status / retries on the webhook (N1, accepted). (v1.1) F3 adds one Auth lookup per post-grant event; same retry behaviour.
- **R9 (v1.1):** the webhook body stays synchronous inside `async def` (today's shape, `payment_routes.py:166-167`); F2 adds one `Subscription.retrieve` on re-affirm only. Accepted; Stripe retries on timeouts and the claim/lease makes retries safe.
- **R10 (v1.1, E-1, Q6/Q7):** Q6 makes `family_estate` unlimited coins for **every** holder of that tier name, i.e. also comp lifetime flags and `is_ai_qc_account` accounts (`_tier_candidates` maps both to `family_estate`, SA plan L423-440) — consistent with "Estate and family_estate holders are treated as Gold". A Gold subscriber who also buys Lifetime keeps paying for Gold until they cancel; the Q7 notice tells them, and core never cancels or refunds.
- **R11 (v1.1, E-1):** until SUBACCOUNT-TIER-READER ships, a lifetime-only holder's sub-account limit reads "free" (`subaccount_routes.py:52` ignores the flag).
- **R12 (v1.1, E-1):** `amount_mismatch` (e.g. Stripe Tax later switched on, or a wrong Price) leaves a paid buyer ungranted until manual review. Fail-safe by design.

**Unverified:**
- **U1:** the live webhook endpoint's API version and payload shape.
- **U2:** `FieldFilter` attribute names for the fake (checked at build).
- **U3:** whether any production Auth email is mixed-case. `estate_planning_screen.dart:131` reads the raw-case doc; Dart sibling follow-up in §4A.4.
- **U4 (v1.1, F3):** one Firebase Auth account per email (the project's "one account per email address" setting) is assumed; not verified from the repo. If it is off, two accounts could share `users/{email}`.
- **U5 (v1.1, E-1):** whether `STRIPE_PRICE_FAMILY_ESTATE` is set in any running Cloud Run service; the repo's deploy config doesn't set it (Appendix V4). It must be set to the real Price id at go-live.

## 14. Open questions (v1.1: Q1–Q5 answered; see "Decisions recorded" in the header above §0)
- **Q1:** Auth outage → 503 / retry. **Answered Yes (CoS, 12 Nov).**
- **Q2:** ~~Checkout sells only Copper, Silver, Platinum and Gold~~. **CoS answered Yes, then REPLACED by Eric E-1 (t2747u, 11:20 AM ET 12 Nov): "Make 'Lifetime Family Estate' a one time $500 purchase".** Implemented in §5.3, §5.8, §8.
- **Q3:** unmatched renewal → keep tier, flag. **Answered Yes (CoS).**
- **Q4:** portal plan switches → ignore and flag (interim). **Answered Yes (CoS)**; portal plan-switching stays disabled in Stripe settings (Eric's change, §15 GL-PORTAL-SETTING).
- **Q5:** mixed-case coin folders uncounted. **Answered Yes (CoS).**
- **Q6:** Lifetime coins. **Answered (CoS): UNLIMITED**, from Eric's NET-646 decision (29 Oct 2026, 6:50 PM ET, "Estate and family_estate holders are treated as Gold") and Gold unlimited (Eric, 10 Nov). Ladder `family_estate: None`; dailies stay 1,500 / 750.
- **Q7:** Gold subscriber who buys Lifetime. **Answered (CoS, t2734u delegation):** in-app notice "You now have Lifetime access. Your [Gold] subscription is still active; you can cancel it in Manage Subscription." with a portal-cancel link; never auto-cancel or refund. Server flag `lifetime_subscription_notice` (§7) + DART-LIFETIME-NOTICE (§15).

## 15. Blockers / STOP conditions and go-live dependencies (v1.1: consolidated, F1 item 4)
**Build blockers (before C1):**
- **B1 / GL-C1 (v1.1 status: built, not merged):** SA v1.2 is committed on box branch `server-beta/allowance-free10-ca4e3d33` at `d132da60` (parents `0560f94f` → `ca4e3d33`; holds not ancestors, all exit 1; Code Review PASS, 826b066c…9c5e; Appendix C, C0). At d132da60 both gate greps are 1 (`BETA_SIGNUP_CUTOFF_MS =` at `:79`, `def get_user_allowance` at `:244`). Core is cut from d132da60. Original text: Server Allowance v1.2 is not committed on a hold-free base. Before C1: `git grep -c "BETA_SIGNUP_CUTOFF_MS =" -- numista_backend/tier_gatekeeper.py` = 1 and `git grep -c "def get_user_allowance" -- numista_backend/tier_gatekeeper.py` = 1. That needs Eric's new typed YES on `ca4e3d33` / `9f04550a`; the earlier YES named `a3d7dca2`, which contains the held commits.
- **B2:** P1 is built on the same branch right after C2 (GL-4), with the CoS rulings on M1, M2 and M4 (granted, header).
- **B3:** Eric's own typed, scoped YES for this piece, after CoS 95 and SAG 95 on the same plan SHA.

**Go-live STOPs (all must be cleared before the core backend deploy / Stripe live; each under its own YES):**
| # | Dependency | Why | Owner / gate |
|---|---|---|---|
| GL-4 | **P1** (cancel / refund re-lock) built on the same branch, deployed together | core alone never re-locks (R2) | P1 plan 4530e3f6…2133 |
| **GL-RX** | **Firestore rules RX**: `_serverOnlyKeys` (`firestore.rules:85-88` at ca4e3d33 and d132da60) gains the full v1.11 20-key list **plus `family_group_id`** (C-3) **and `deepdive_count`, `invoice_scan_count`, `last_usage_date`** (v1.1.1 BC-1) (**24 keys**, §10 N3), deny-all `:334-337` kept; the RX rules test (`test.each` over the keys) must include all 24 keys, in particular `power_user`, `family_group_id`, `deepdive_count`, `invoice_scan_count` and `last_usage_date`; deployed and post-deploy verified **before** the core backend deploy | closes the client-writable `power_user` self-grant this piece makes live (F1, T55), and `creation_timestamp`, and the client reset of the daily counters (BC-1, T92) | v1.11 §9.4 procedure re-anchored to ca4e3d33; Eric's RX YES naming the recomputed SHA |
| B4 / TIER-KEY-AUDIT | read-only count of split `users/{uid}` vs `users/{email}` tier data, backfill plan if non-zero; (v1.1.1 O7) also counts docs still carrying the Aug backfill `stripe_tier: 'family_estate'` (`upgrade_beta_testers_to_estate.py:134,145,156,168`) | legacy one-doc tiers (§4A.5) | own YES |
| GL-CHECKOUT | checkout-create sibling: `PURCHASABLE` (cents, interval) derived from `PURCHASABLE_TIERS`, incl. the `family_estate` one-time row; set-equality test (M9) | today non-Gold tiers are $4.99/mo and Gold $29/yr (`payment_routes.py:50-51`) | sibling plan |
| **STRIPE-PRICE-LIFETIME** (E-1) | create the Stripe **Price** object: product "Lifetime Family Estate", **$500.00 USD, one-time** (`type=one_time`, no `recurring`), in test then live mode; record its `price_…` id | the checkout branch refuses to run without it (503, T64); webhook also checks `amount_total == 50000` | **Eric's Stripe YES**; no Stripe call in this plan |
| CONFIG-LIFETIME-PRICE (E-1) | set env `STRIPE_PRICE_FAMILY_ESTATE=<price id>` on the Cloud Run service (name exists in code at `tier_gatekeeper.py:185`; value is **new config**, U5) | same | deploy YES |
| GL-PORTAL (R6) | billing-portal trust fix (stop reading client-writable `users/{id}.stripe_customer_id`, `payment_routes.py:102-105`) | O4 | sibling |
| GL-PORTAL-SETTING (Q4) | Stripe customer-portal plan switching disabled | portal switches are ignored (Q4) | Eric's Stripe setting |
| DART-ENTITLEMENT (N4, U3, O1) | Dart `refreshEntitlement`; tolerate `founding_beta`, `coin_limit null`, null dailies, `lifetime_family_estate`; `estate_planning_screen.dart:131` lower-cases the email; `_hasEstateAccess` (`:141-148`) reviewed for `pro` vs Silver/Platinum (O1); `stripe_service.dart:11` comment "Estate ($29/yr)" corrected to the real prices ("Lifetime Family Estate: $500 one-time") | app contract | Dart sibling |
| **DART-ESTATE-GATE (A-a, v1.1.3)** | Folded into **C2-ESTATE** (§9.5). `estate_planning_screen.dart:181-182` `onError` must fail closed (`_subscriptionTier = 'free'`, flags false). `_hasEstateAccess` (`:141-148`) grants only `is_lifetime_family_estate` or an exact staff-allowlist hit — not `pro`, `estate`, `family_estate` without the flag, `is_ai_qc_account`, `beta_tester`, or `_uid.endsWith('@numista.ai')`. Tests T-ESTATE-1..8. | Estate access only for the $500 Lifetime purchase (or named staff); must not depend on a read failing | **C2-ESTATE** (this piece); still a go-live STOP if the commit is not in the deploy |
| **DART-LIFETIME-NOTICE (Q7)** | the app shows `lifetime_subscription_notice.message` from `/subscription-status` verbatim (banner on Settings / Estate screen), with a "Manage Subscription" button that calls `POST /api/stripe/create-customer-portal` and opens the returned URL (portal cancel; the cancel deep link comes with GL-PORTAL). Dismiss hides it for the session only; it returns while the server keeps sending it. Never calls any cancel/refund API itself. **Widget tests:** (1) status JSON with the Gold notice → banner text equals "You now have Lifetime access. Your Gold subscription is still active; you can cancel it in Manage Subscription."; (2) notice `null` → no banner; (3) tapping the button calls the portal route once (mock client) and launches its URL; (4) no other Stripe route is called | Q7 | Dart sibling; go-live STOP |
| **C-1 / C-2 / C-3** | Server Allowance Code Review conditions | §15.1 | core C2/C4 + GL-RX |
| SUBACCOUNT-TIER-READER (E-1) | `subaccount_routes._get_parent_tier` (`:46-53`) reads only `stripe_tier or tier`, so lifetime (and comp/beta) holders read "free" for sub-account limits; switch it to the merged reader | R11 | backend sibling |
| **GL-503-CALLERS** (v1.1.1 O4) | every production caller of `check_and_enforce_coin_limit` / `check_and_increment_daily_usage` maps `UsageUnavailable` and `AuthFactsUnavailable` to 503 "try again" (and passes `uid_for_auth=`, §15.1 C-1), with a route test per caller. Callers by grep at d132da60 (Appendix E, E4): **none in production** — only the defs `tier_gatekeeper.py:332`, `:367`, the legacy `test_tier_gatekeeper.py` (`:88`, `:96`, `:100`, `:104`, `:121`, `:122`, `:140`, `:190`, `:199`, `:205`) and SA's `tests/test_server_beta_allowance.py` (`:263`, `:268`, `:281`). Gate: each file listed by `git grep -l -E "check_and_(enforce_coin_limit\|increment_daily_usage)\(" -- numista_backend ':!numista_backend/tier_gatekeeper.py' ':!numista_backend/test_tier_gatekeeper.py' ':!numista_backend/tests'` (empty today) catches both exceptions → 503 | T90 tests the exception only (O4); an unmapped error would surface as a 500 | add-path / AI siblings (they own the callers); go-live STOP |
| GL-SANDBOX (U1) | gated Stripe test-mode run confirming payload shapes (invoice `parent`, PI location) incl. a `mode=payment` session | R3 | Eric's Stripe YES |


### 15.1 Server Allowance Code Review conditions C-1..C-3 (review 826b066c…9c5e, L110-114; go-live conditions)
All three are **go-live conditions** (the review: "go-live gates for NET-827 wiring / Stripe live … They don't block this local build", L3, L125). Lines are given at the SA tip **d132da60** and at **ca4e3d33** (Appendix C).

**Line map (same statements, both SHAs):**
| Statement | ca4e3d33 | d132da60 |
|---|---|---|
| `check_and_enforce_coin_limit` def / `get_user_profile(user_identifier)` | `tier_gatekeeper.py:234` / `:235` | `:332` / `:333` |
| `check_and_increment_daily_usage` def / `get_user_profile(user_identifier)` | `:269` / `:270` | `:367` / `:368` |
| `power_user` bypass (coin / daily) | `:238` / `:273` | `:336` / `:371` |
| `family_group_id = user_profile.get(...)` / family branch | `:277` / `:279-301` | `:375` / `:377-399` |
| per-user daily row `allowance = TIER_DAILY_ALLOWANCES.get(tier, …)` | `:311` | `:409` |
| read `current_count` / `Increment(1)` (per user) | `:313` / `:319` | `:411` / `:417` (`update` at `:416`) |
| Free coin row | `:42` `"free": 20` | `:44` `"free": 10` |
| `family_estate` coin row | `:47` 2500 | `:49` 2500 |
| cancel lock `lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])` | `payment_routes.py:238` | `payment_routes.py:250` |
| checkout `:50-51` prices / `Session.create` / `:73` metadata | `:50-51` / `:53` / `:73` | `:52-53` / `:55` / `:75` |
| webhook `async def` / `event.get("id"…)` / `target_id` / `tier_val` default / grant unlock | `:167` / `:196` / `:210` / `:221` / `:226` | `:179` / `:208` / `:222` / `:233` / `:238` |
| portal route / status route | `:82` / `:130` | `:84` / `:132` |
| `create_upgrade_checkout_session` / `STRIPE_PRICE_FAMILY_ESTATE` | `:174` / `:185` | `:272` / `:283` |
Every other ca4e3d33 cite in this plan is to a file SA did not change, or to text the builder anchors by content.

**C-1 (tie to N5).** The review (L112): "`check_and_enforce_coin_limit` `:333` and `check_and_increment_daily_usage` `:368` call `user_profile = get_user_profile(user_identifier)` **without `uid_for_auth`**, so date-based Founding Beta resolves to Free. `:409` also uses the single-tier row `TIER_DAILY_ALLOWANCES.get(tier, …)`, not `get_user_allowance(profile)[feature]`." Confirmed in the file at d132da60 (Appendix C, C1): `:333`, `:368` and `:409` read exactly so; `get_user_profile` adds Auth facts only `if uid_for_auth:` (`:185-186`). No production caller today (callers: legacy `test_tier_gatekeeper.py` and SA tests only, Appendix C).
- **Fix (core C4):** both functions gain keyword-only `uid_for_auth: Optional[str] = None, sign_in_provider: Optional[str] = None`. `uid = uid_for_auth or (user_identifier if "@" not in user_identifier else None)`; `uid` None → `ValueError("uid required (N5)")` before any read. `user_profile = get_user_profile(user_identifier, uid_for_auth=uid, sign_in_provider=sign_in_provider)` (`AuthFactsUnavailable` propagates → caller 503). `allowance = get_user_allowance(user_profile)`; coin check uses `allowance["coins"]` with `limit is None or coin_count <= limit` (today's `within_limit` semantics, `:68-70`) and reports that limit in `stats.limit`; the daily check uses `allowance[feature_type]` (`feature_type` must be `deepdive` or `invoice_scan`, else `ValueError`). The `tier == "power_user" or … power_user is True` bypass stays (server-set flag), and is closed for clients by GL-RX.
- **N5 gate (extended):** the N5 grep (§10) plus `git grep -c "get_user_profile(user_identifier)$" -- numista_backend/tier_gatekeeper.py` = 0, and T81-T84 pass. **Every production caller the add-path / AI siblings wire must pass the token uid as `uid_for_auth=`** (they own those routes; grep gate in their plans: no call to either function without `uid_for_auth=`).
- Tests: **T81** (Founder unlimited / 1,500), **T82** (negative control), **T83** (`:409` → `get_user_allowance`), **T84** (email-only → ValueError).

**C-2 (respect Founding Beta and Lifetime on cancel).** The review (L113): "Cancel webhook `payment_routes.py:250` `lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])` now locks everything beyond **10** (was 20)". **Reconciled with my `:238` cite:** it is the same statement — `payment_routes.py:238` at ca4e3d33 and `:250` at d132da60 (SA A5 added 12 lines above it); `TIER_COIN_LIMITS["free"]` is 20 at ca4e3d33 `:42` and 10 at d132da60 `:44` (Appendix C, C2). v1.0/v1.1 already **remove** it: §5.5 last bullet ("replaces `:233-238`, including `:238`", = d132da60 `:245-250`) and §5.6 (revoke never locks; the only re-lock is P1 through `enforce_entitlement`, which uses the merged profile + Auth facts, so the bigger entitlement wins: Founding Beta (N5), Lifetime Estate (E-1, Q6 unlimited), `beta_tester`, any remaining paid tier). Consistent with F2 (no re-grant from stale events; the marker never lowers an allowance) and E-1 (subscription events never touch the lifetime flag, T72).
- Tests: T20 (Founder+Gold cancel, no coins moved), T71 (Lifetime+Gold cancel), **T85** (grep: line gone at the d132da60-based branch), **T86** (cancel with a P1-contract relock spy: Founder and Lifetime keep everything; plain POST Gold → 10).

**C-3 (`power_user`, `family_group_id`, atomic check+increment).** The review (L114): "`_serverOnlyKeys()` = `['tier','stripe_tier','beta_tester','is_lifetime_family_estate','is_ai_qc_account','is_bot_account','sandbox_cleared','admin']`. It does **not** include `power_user` or `family_group_id`. … `:377-399`: a user-set `family_group_id` gets the family_estate daily allowance and makes the server `Increment` a counter on **any** `family_groups/{id}` doc. Also a non-transactional read-then-increment race (`:390`/`:411` read, `:395`/`:416` increment)".
- **Is `family_group_id` in F1's 20-key list?** **No — flagged and added.** The v1.11 list (L1521-1524), quoted: `'tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate', 'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin', 'creation_timestamp', 'power_user', 'stripe_customer_id', 'stripe_subscription_id', 'beta_special_until', 'beta_special_purchased', 'locked_pending_upgrade', 'purchase_kind', 'subscription_status', 'grace_period_until', '_auth_created_ms', '_auth_is_anonymous'`. **`power_user` is in it; `family_group_id` is not** (`grep -c family_group_id` over v1.11 = 0). GL-RX now has 21 keys (§10 N3, §15); v1.1.1 BC-1 adds `deepdive_count`, `invoice_scan_count` and `last_usage_date`, for **24 keys**.
- **Code (core C4), defence in depth:** `check_and_increment_daily_usage` **stops reading `family_group_id`** and never touches `family_groups/*`. Nothing in the repo writes `family_group_id` or a `family_groups` doc, and the app never reads them (the only hits are the reader `tier_gatekeeper.py:375-378` and the two rules blocks, `numista_mobile/firestore.rules:278-281`, `numista_backend/firestore.rules:226`; Appendix C), so the branch is reachable only through a client-forged value. A real family pool, if wanted, is a new feature with a server-written membership. T87.
- **Atomic check + increment (core C4):**
```python
class UsageUnavailable(Exception):
    """Transaction kept aborting (MAX_ATTEMPTS) or Firestore failed; caller answers 503."""

def check_and_increment_daily_usage(user_identifier, feature_type, *, uid_for_auth=None, sign_in_provider=None) -> bool:
    # C-1 lines (uid, profile, allowance) as above; power_user bypass kept
    limit = allowance[feature_type]
    if limit is None:
        return True                                    # unlimited: no counter needed (SA L7 passes)
    ref = db.collection("users").document(user_identifier)   # same counter doc as today (:401)
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    def _txn(t):
        data = ref.get(transaction=t).to_dict() or {}         # document.py:364-367 (transaction=)
        same_day = data.get("last_usage_date") == today
        count = int(data.get(f"{feature_type}_count", 0) or 0) if same_day else 0
        if count >= limit:                                     # same pre-increment >= rule as today (:413)
            return False
        patch = {"last_usage_date": today, f"{feature_type}_count": count + 1}
        if not same_day:
            patch.update({"deepdive_count": 0, "invoice_scan_count": 0, f"{feature_type}_count": 1})
        t.set(ref, patch, merge=True)
        return True
    try:
        return _run_txn(db, _txn)
    except ValueError as e:                                    # firestore.transactional gave up after MAX_ATTEMPTS
        raise UsageUnavailable() from e
    except google_api_exceptions.GoogleAPIError as e:          # v1.1.1 O4: any other Firestore/API error (api_core 2.30.2 exceptions.py:63)
        raise UsageUnavailable() from e
```
  The read and the write are in one Firestore transaction (`_run_txn` → `firestore.transactional`, which re-runs the function on `Aborted` up to `MAX_ATTEMPTS = 5`: `transaction.py:306`, `:311`; `base_transaction.py:44`). Two simultaneous requests can't both see `limit - 1` and both commit: the second's read set is stale, so its commit aborts, it re-reads `limit`, and it refuses. The day reset is inside the same transaction (today's separate `set` at `:405` is removed). The coin limit is not a counter (it is a count of coin docs); its race belongs to the add-path sibling, where `enforce_entitlement` after each write is the reconcile (locks any overshoot).
- **Fake contention model:** §9.1 (v1.1, C-3): versioned docs, read set, commit-time version check under one lock → `Aborted`, retry up to 5 like the real wrapper, a barrier hook to force all threads to read before any commits.
- Tests: **T87** (`family_group_id` ignored), **T88** (10 concurrent callers, limit 3 → exactly 3 succeed, count 3, aborts ≥ 1), **T89** (labelled verbatim copy of d132da60 `:367-420` overshoots on the same fake; plain passing negative control, no xfail; BC-3), **T90** (contention exhausted → `UsageUnavailable`/503), **T91** (day rollover inside the txn), **T92** (client counter reset, RX-dependent; BC-1). RX side: the GL-RX rules test includes all 24 keys, in particular `power_user`, `family_group_id`, `deepdive_count`, `invoice_scan_count` and `last_usage_date`.

---

## 16. v1.0 → v1.1 diff

### 16.1 Change table
| ID | Source | What changed | Where in v1.1 | Tests |
|---|---|---|---|---|
| F1 | CoS score F1 (MAJOR) | GL-RX go-live STOP with the full 20-key list, re-anchored to ca4e3d33 (`:85-88`, `:334-337`); N3 rewritten; all go-live dependencies consolidated | §10 N3, §15 | **T55** (new) |
| F2 | CoS score F2 (MAJOR) | Re-affirm needs `Subscription.retrieve(...).to_dict()` status active/trialing (Stripe error → retry); `subscription.updated` never writes `stripe_tier`; `invoice.paid` re-grants only if no revoked ledger row and `created` after the last revoke; handler-written `entitlements/{uid}.last_revoke.<kind>` and `stripe_payments/{pi}.revoked` | §5.5, §5.6 steps 6 and refund bullets, §5.7 | T19 (updated), **T56, T57, T58** |
| F3 | CoS score F3 (MINOR) | `_fresh_email`: Auth email (lower-cased) for every post-grant write; Auth error → retry; no Auth email → `entitlements.email`; refresh + `email_changed`; re-affirm condition on the merged view, written to both docs; U4 | §5.5, §6.2, §13 U4 | **T61** |
| F4 | CoS score F4 (MINOR) | `_own_status` runs the whole own lookup in one `run_in_threadpool`; N1(c) corrected | §7, §10 N1(c) | **T62** |
| Item 5 | CoS score §6 item 5 | §14 Q1–Q5 answers and M1–M11 rulings appended to the header | header, §14 | — |
| **A-a** | CoS addendum 2 / Argon M1 (5); **v1.1.3 CoS Estate-access decision** | Estate gate fails open at `estate_planning_screen.dart:181-182` (Appendix V3). Folded into **C2-ESTATE** (§9.5, T-ESTATE-1..8), including fail-closed and the tighter access rule | §2 IN item 6, §9.4, §9.5, §15 | T-ESTATE-1..8 |
| **A-b** | CoS addendum 2 / Argon L70-71, L97 | Confirmed already covered by v1.0 §5.5 (customer-id map first, metadata second) and §5.6 / §6.2 rule 1c (customer sweep); now stated explicitly with code anchors (`payment_routes.py:206-210`, `:220`, `:233-238`) | §5.5 "A-b confirmed" | T19, T20 + **T59, T60** |
| **A-c** | CoS addendum 2 / Argon M1 (2) | `subscription_data.metadata` now carries `user_email` as well as `user_uid` (v1.0 had uid, tier and kind only) | §8 | **T48** (updated) |
| **E-1** | **Eric, t2747u, 11:20 AM ET 12 Nov: "Make 'Lifetime Family Estate' a one time $500 purchase"** (replaces the Q2 ruling) | `family_estate` purchasable one-time: `PURCHASABLE_TIERS` + `PURCHASE_MODE` + `LIFETIME_PRICE_CENTS`; checkout `mode="payment"`, Price from `STRIPE_PRICE_FAMILY_ESTATE` (existing name, new config), no default, `allow_promotion_codes=False`, `customer_creation="always"`, `payment_intent_data.metadata`, no `subscription_data`; grant on `checkout.session.completed` + `payment_status=paid` + amount 50000 usd, never expires; revoke only on full refund / lost dispute via `revoke_lifetime_purchase` with the F2 marker `last_revoke.lifetime`; no subscription event touches it; Lifetime + subscription keeps ≥ Estate on cancel (merge: item-by-item bigger); $29/yr bug at `payment_routes.py:50-51` and `tier_gatekeeper.py:185` removed; M9 updated; Stripe Price = named dependency STRIPE-PRICE-LIFETIME | §0, header, §2, §4, §5.3, §5.4 step 2, §5.6, §5.7, **§5.8**, §6.2, §7 (`lifetime_family_estate` key), §8, §11 M9 / I-16 / I-17, §13 R10-R12 / U5, §14 Q2/Q6/Q7, §15 | T9, T47 (updated); **T63–T77** (one-time grant T66, refund revoke T68, lost-dispute revoke T69, subscription-cancel-doesn't-drop-Estate T71, no-subscription-event-touches-Estate T72, plus guards T63-T65, T67, T70, T73-T77) |

| **C-1** | Server Allowance Code Review (826b066c…9c5e) L112 | Legacy limit checks pass the signed-in uid to `get_user_profile` (`tier_gatekeeper.py:333`, `:368` at d132da60; `:235`, `:270` at ca4e3d33); `:409` (`:311`) uses `get_user_allowance`; email-only call → `ValueError`; tied to the N5 gate | §15.1, §9.4 C4, §9.3 (L5/L7 unchanged) | **T81–T84** |
| **C-2** | same, L113 | Cancel lock line reconciled: `payment_routes.py:238` (ca4e3d33) = `:250` (d132da60); removed by C2; re-lock only through P1 → `enforce_entitlement` (bigger entitlement wins: Founding Beta, Lifetime, beta_tester) | §15.1, §5.5, §5.6 | T20, T71, **T85, T86** |
| **C-3** | same, L114 | `family_group_id` was **missing** from F1's 20-key list → added (21 keys); `power_user` confirmed present; code stops reading `family_group_id`; daily check + increment in one Firestore transaction; fake contention model | §10 N3, §15 GL-RX, §15.1, §9.1 | **T87–T91** |
| **Q6** | CoS, from Eric NET-646 (29 Oct 2026, 6:50 PM ET) + Gold unlimited (Eric, 10 Nov) | `family_estate` coins `None` (was 2,500); ≥ Gold on every item; SA P8 rows updated | header, §0, §4, §5.6, §5.8.3, §9.3, §13 R10, §14 | T40, T66, T71 (updated); SA P8 `:191`, `:195` |
| **Q7** | CoS, t2734u delegation | Server flag `lifetime_subscription_notice` on `/subscription-status` with the exact message and tier display name; grant audit `lifetime.overlap_subscription`; never cancel/refund; Dart DART-LIFETIME-NOTICE | header, §0, §5.8.1 step 7, §7, §14, §15 | **T78–T80** + Dart widget tests |

Unchanged from v1.0: §3, §4A, §5.1, §5.2, §6.1, §6.3 (byte-identical P1 L250-332), §9.3, §10 N2/N5/non-US/SAG D2, §11.2, §12 (plus: lifetime data written by core is additive and reversible by `revoke_lifetime_purchase`), and the v1.0 Appendix.

(v1.1.1) The v1.1 → v1.1.1 errata are listed in the diff table at the top of this file (after the header blocks); Appendix E holds their evidence.

### 16.2 Argon M1 cross-check (Argon review L160, 5ee08967…6d648)
| Argon M1 item | v1.1 position |
|---|---|
| (1) `resolve_owner_key(user)` in deps.py, same logic as `main.py:3088-3103` | **Differs, by binding:** core keeps **uid** as the identity key (CoS addendum, §4A.4) and dual-writes tier fields to `users/{uid}` and `users/{email_lc}`, so the email-keyed readers see the tier with no reader change. The owner-key helper is SEC-IDOR-1's `routes/deps.py` `get_owner_key` / `collection_owner_key` (SEC-IDOR-1 v1.0 §4.1-4.2, `/workspace/sec-idor-1/PLAN_SEC-IDOR-1_v1.0_CODE-WRITING_20261112.md`); core does not re-key Stripe entitlements to it. |
| (2) `client_reference_id=owner_key`; `metadata` and `subscription_data.metadata` | `client_reference_id` stays the token uid (`:57`); `metadata` and `subscription_data.metadata` both set, now with `user_email` (A-c, T48). |
| (3) Webhook: subscription metadata → `stripe_customer_id`→owner map → `customer_email`; never default to "pro"; tier from price/product | Map first, metadata second (A-b, T59/T60); **no `customer_email` fallback** (v1.0 §5.4 step 1, binding uid-only); no "pro" default (T15/T16); tier from server-set metadata on the **retrieved** subscription (F2), price-to-tier mapping left to the checkout sibling (Q4). |
| (4) Customer portal writes `users/{owner_key}` | Out of scope (GL-PORTAL, R6). |
| (5) Flutter `onError` fails closed, with a widget test | **DART-ESTATE-GATE** (A-a), go-live STOP, widget test specified (§15). |
| Argon's test ("all land on `users/{email}` … No doc is written under `users/{uid}`") | Superseded by the dual-write binding: T52 asserts both docs (and every reader) agree; T59 covers sub events with only a customer id. |

---

## Appendix — Evidence (commands and verbatim output)
Scripts (all read-only): `/workspace/net827-core/evidence.sh`, `/workspace/net827-core/evidence_docs.sh`, `/workspace/net827-core/sdkprobe.py`. The output below is pasted unedited.

Note: `cut -c1-N` truncates by byte, so a multi-byte character cut in half at a line end shows as U+FFFD (�). Nothing else is altered.

### E-GIT (evidence.sh output)
```text
### E1 base

$ git rev-parse ca4e3d33
ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307
[exit 0]

$ git log -1 --format='%H %cI %s' ca4e3d33
ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307 2026-11-03T18:00:05-05:00 chore: auto-backup 2026-11-03 18:00
[exit 0]
### E2 holds not ancestors of base (exit 1 = not ancestor)

$ git merge-base --is-ancestor c547b7a0 ca4e3d33
[exit 1]

$ git merge-base --is-ancestor c294fd3c ca4e3d33
[exit 1]

$ git merge-base --is-ancestor 76ffca1a ca4e3d33
[exit 1]

$ git rev-parse 9f04550a
9f04550a45fa4da082ba8948c2d89a521a90fa45
[exit 0]
### E3 absence of the two new functions

$ git grep -n -E 'def revoke_paid_tier|def enforce_entitlement' ca4e3d33 -- numista_backend
[exit 1]

$ git grep -n -E 'revoke_paid_tier|enforce_entitlement' ca4e3d33
[exit 1]
### E4 absence of other core symbols / collections

$ git grep -n -E 'load_entitlement_profile|count_unique_coins|effective_limit|entitlement_ok|def to_epoch|claim_event|LEASE_SECONDS|PURCHASABLE' ca4e3d33 -- numista_backend
[exit 1]

$ git grep -n -E 'stripe_payments|stripe_customers|locked_coins|collection\("entitlements"\)' ca4e3d33 -- numista_backend numista_mobile/lib
[exit 1]
### E5 Server Allowance v1.2 symbols absent at base (not built)

$ git grep -n -E 'BETA_SIGNUP_CUTOFF_MS|def get_user_allowance|AuthFactsUnavailable|def auth_beta_facts|_AUTH_KEYS' ca4e3d33 -- numista_backend
[exit 1]

$ git grep -n -E '^from firebase_admin|^import firebase_admin' ca4e3d33 -- numista_backend/tier_gatekeeper.py
ca4e3d33:numista_backend/tier_gatekeeper.py:3:import firebase_admin
ca4e3d33:numista_backend/tier_gatekeeper.py:4:from firebase_admin import credentials, firestore
[exit 0]
### E6 checkout session creation sites

$ git grep -n 'checkout.Session.create' ca4e3d33 -- numista_backend ':!numista_backend/_scripts'
ca4e3d33:numista_backend/routes/payment_routes.py:53:        session = stripe.checkout.Session.create(
ca4e3d33:numista_backend/test_tier_gatekeeper.py:145:    @patch("stripe.checkout.Session.create")
ca4e3d33:numista_backend/test_tier_gatekeeper.py:178:    @patch("stripe.checkout.Session.create")
ca4e3d33:numista_backend/tests/test_stripe_auth.py:48:             patch('routes.payment_routes.stripe.checkout.Session.create') as mock_create:
ca4e3d33:numista_backend/tier_gatekeeper.py:191:    session = stripe.checkout.Session.create(
[exit 0]
### E7 callers of lock/unlock/count helpers

$ git grep -n -E 'lock_overflow_coins|unlock_user_coins|get_coin_count' ca4e3d33 -- numista_backend ':!numista_backend/_scripts'
ca4e3d33:numista_backend/routes/payment_routes.py:19:    get_coin_count,
ca4e3d33:numista_backend/routes/payment_routes.py:22:    unlock_user_coins,
ca4e3d33:numista_backend/routes/payment_routes.py:23:    lock_overflow_coins,
ca4e3d33:numista_backend/routes/payment_routes.py:147:        coin_count = get_coin_count(uid)
ca4e3d33:numista_backend/routes/payment_routes.py:226:            unlock_user_coins(target_id)
ca4e3d33:numista_backend/routes/payment_routes.py:238:            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])
ca4e3d33:numista_backend/test_tier_gatekeeper.py:72:        count = tier_gatekeeper.get_coin_count(self.test_email)
ca4e3d33:numista_backend/tests/test_idor_fixes.py:480:            with patch("routes.payment_routes.get_coin_count", return_value=0):
ca4e3d33:numista_backend/tier_gatekeeper.py:160:def get_coin_count(user_identifier: str) -> int:
ca4e3d33:numista_backend/tier_gatekeeper.py:241:    coin_count = get_coin_count(user_identifier)
ca4e3d33:numista_backend/tier_gatekeeper.py:325:def lock_overflow_coins(user_id: str, limit: int):
ca4e3d33:numista_backend/tier_gatekeeper.py:340:def unlock_user_coins(user_id: str):
[exit 0]
### E8 blob identity of edited files

$ git rev-parse ca4e3d33:numista_backend/routes/payment_routes.py ca4e3d33:numista_backend/tier_gatekeeper.py
6a232261655f23ad986cfb66f330f5d7bd165476
63f5c5819c7b1d99d3ec793359ccbd6c6049905b
[exit 0]

$ git rev-parse 9f04550a:numista_backend/routes/payment_routes.py 9f04550a:numista_backend/tier_gatekeeper.py
6a232261655f23ad986cfb66f330f5d7bd165476
63f5c5819c7b1d99d3ec793359ccbd6c6049905b
[exit 0]

$ git rev-parse a3d7dca2:numista_backend/routes/payment_routes.py a3d7dca2:numista_backend/tier_gatekeeper.py
6a232261655f23ad986cfb66f330f5d7bd165476
63f5c5819c7b1d99d3ec793359ccbd6c6049905b
[exit 0]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | wc -l
241
[exit 0]

$ git show ca4e3d33:numista_backend/tier_gatekeeper.py | wc -l
351
[exit 0]
### E9 anchor uniqueness in payment_routes.py at base (count must be 1)

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F '@router.post("/create-checkout-session")'
32:@router.post("/create-checkout-session")
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'user_email = (_user.get("email") or "").strip().lower()'
48:        user_email = (_user.get("email") or "").strip().lower()
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'tier = req.tier.lower()'
49:        tier = req.tier.lower()
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'session = stripe.checkout.Session.create('
53:        session = stripe.checkout.Session.create(
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'metadata={"user_uid": user_uid, "target_tier": tier}'
73:            metadata={"user_uid": user_uid, "target_tier": tier}
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F '@router.get("/subscription-status")'
130:@router.get("/subscription-status")
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'profile = get_user_profile(uid)'
145:        profile = get_user_profile(uid)
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'event = stripe.Webhook.construct_event(payload, sig_header, webhook_secret)'
182:            event = stripe.Webhook.construct_event(payload, sig_header, webhook_secret)
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'event_id = event.get("id", str(uuid.uuid4()))'
196:    event_id = event.get("id", str(uuid.uuid4()))
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'if event_ref.get().exists:'
200:    if event_ref.get().exists:
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'tier_val = data_obj.get("metadata", {}).get("target_tier", "pro")'
221:            tier_val = data_obj.get("metadata", {}).get("target_tier", "pro")
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'target_id = user_uid or customer_email'
210:    target_id = user_uid or customer_email
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])'
238:            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'unlock_user_coins(target_id)'
226:            unlock_user_coins(target_id)
[count 1]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n -F 'event_ref.set({"processed_at"'
240:    event_ref.set({"processed_at": datetime.now(timezone.utc).isoformat(), "type": event_type})
[count 1]
### E10 router mount and public allowlist

$ git grep -n -E 'payment_router|"/api/stripe/webhook"|"/webhook"' ca4e3d33 -- numista_backend/main.py
ca4e3d33:numista_backend/main.py:99:from routes.payment_routes import router as payment_router
ca4e3d33:numista_backend/main.py:123:app.include_router(payment_router)
ca4e3d33:numista_backend/main.py:161:    "/webhook",                   # Stripe webhook — public, sig-verified inside handler
ca4e3d33:numista_backend/main.py:162:    "/api/stripe/webhook",        # Stripe webhook — alternate mount path, sig-verified inside
[exit 0]

$ git grep -n 'sign_in_provider' ca4e3d33 -- numista_backend/main.py numista_backend/routes
ca4e3d33:numista_backend/main.py:3097:    is_anonymous = firebase.get("sign_in_provider") == "anonymous"
ca4e3d33:numista_backend/main.py:6695:    if _user.get("firebase", {}).get("sign_in_provider") == "anonymous":
ca4e3d33:numista_backend/main.py:6826:    if _user.get("firebase", {}).get("sign_in_provider") == "anonymous":
[exit 0]

$ git grep -n -E 'async def get_current_user|request.state.user = decoded' ca4e3d33 -- numista_backend
ca4e3d33:numista_backend/main.py:234:            request.state.user = decoded  # cache for per-route reuse
ca4e3d33:numista_backend/routes/deps.py:69:async def get_current_user(request: Request) -> Dict[str, Any]:
ca4e3d33:numista_backend/routes/deps.py:81:async def get_current_user_email(request: Request, user: Dict[str, Any] = Depends(get_current_user)) -> str:
[exit 0]
### E11 deployed rules file, server-only keys, deny-all

$ git show ca4e3d33:numista_mobile/firebase.json | sed -n 2,5p
  "firestore": {
    "rules": "firestore.rules",
    "indexes": "firestore.indexes.json"
  },
[exit 0]

$ git show ca4e3d33:numista_mobile/firestore.rules | grep -n -E 'function _serverOnlyKeys|stripe_tier.,|sandbox_cleared|Deny everything else|match /\{document=\*\*\}'
71:    //   sandbox_cleared, is_lifetime_family_estate, is_ai_qc_account, and
85:    function _serverOnlyKeys() {
86:      return ['tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate',
87:              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin'];
334:    // ── Deny everything else ──────────────────────────────────────────────────
335:    match /{document=**} {
[exit 0]

$ git show ca4e3d33:numista_mobile/firestore.rules | grep -c -E 'stripe_customer_id|_auth_created_ms|locked_coins|entitlements|stripe_events'
0
[exit 1]
### E12 pinned SDKs

$ git grep -n -E '^(stripe|google-cloud-firestore|firebase_admin|fastapi|starlette|pytest)==' ca4e3d33 -- numista_backend/requirements.txt
ca4e3d33:numista_backend/requirements.txt:31:fastapi==0.141.1
ca4e3d33:numista_backend/requirements.txt:33:firebase_admin==7.3.0
ca4e3d33:numista_backend/requirements.txt:48:google-cloud-firestore==2.26.0
ca4e3d33:numista_backend/requirements.txt:107:pytest==9.1.1
ca4e3d33:numista_backend/requirements.txt:126:starlette==1.3.1
ca4e3d33:numista_backend/requirements.txt:128:stripe==15.2.1
[exit 0]
### E13 existing tests touching Stripe routes / helpers

$ git grep -l -E 'payment_routes|create-checkout-session|subscription-status|api/stripe/webhook|lock_overflow_coins|unlock_user_coins' ca4e3d33 -- numista_backend/tests numista_backend/test_*.py
ca4e3d33:numista_backend/tests/test_auth_security.py
ca4e3d33:numista_backend/tests/test_default_deny_auth.py
ca4e3d33:numista_backend/tests/test_idor_fixes.py
ca4e3d33:numista_backend/tests/test_stripe_auth.py
[exit 0]

$ git ls-tree --name-only ca4e3d33 numista_backend/routes/
numista_backend/routes/affiliate_routes.py
numista_backend/routes/ai_routes.py
numista_backend/routes/attorney_routes.py
numista_backend/routes/cert_routes.py
numista_backend/routes/collection_routes.py
numista_backend/routes/deps.py
numista_backend/routes/estate_routes.py
numista_backend/routes/feedback_callable_route.py
numista_backend/routes/grade_review_routes.py
numista_backend/routes/greysheet_admin_routes.py
numista_backend/routes/greysheet_error_routes.py
numista_backend/routes/import_routes.py
numista_backend/routes/morgan_routes.py
numista_backend/routes/news_routes.py
numista_backend/routes/payment_routes.py
numista_backend/routes/pcgs_routes.py
numista_backend/routes/sandbox_routes.py
numista_backend/routes/scan_routes.py
numista_backend/routes/subaccount_routes.py
numista_backend/routes/support_routes.py
numista_backend/routes/telemetry_routes.py
numista_backend/routes/valuation_routes.py
[exit 0]
### E14 mobile callers

$ git grep -n -E 'launchCheckoutSession|subscription-status|create-checkout-session' ca4e3d33 -- numista_mobile/lib
ca4e3d33:numista_mobile/lib/services/stripe_service.dart:13:  static Future<bool> launchCheckoutSession({
ca4e3d33:numista_mobile/lib/services/stripe_service.dart:20:        Uri.parse('$_baseUrl/api/stripe/create-checkout-session'),
[exit 0]

$ git grep -n -E 'founding_beta|daily_ai_allowance|coin_limit' ca4e3d33 -- numista_mobile/lib
[exit 1]
### E15 Beta Special absent at base

$ git grep -n -i -E 'beta_special|BETA_SPECIAL' ca4e3d33 -- numista_backend numista_mobile/lib
[exit 1]
### E16 tier table at base

$ git show ca4e3d33:numista_backend/tier_gatekeeper.py | grep -n -E '^    "(free|pro|numismatist|dealer|estate|family_estate|sovereign|power_user)": [0-9f]'
42:    "free": 20,
43:    "pro": 100,
44:    "numismatist": 250,
45:    "dealer": 500,
46:    "estate": 1000,
47:    "family_estate": 2500,
48:    "sovereign": float("inf"),
49:    "power_user": float("inf"),
[exit 0]

$ git show ca4e3d33:numista_backend/tier_gatekeeper.py | grep -n -E 'def (get_coin_count|lock_overflow_coins|unlock_user_coins|create_upgrade_checkout_session|get_user_tier|get_user_profile|check_and_enforce_coin_limit)'
112:def get_user_profile(user_identifier: str) -> dict:
132:def get_user_tier(user_profile: dict) -> str:
160:def get_coin_count(user_identifier: str) -> int:
174:def create_upgrade_checkout_session(user_id: str, email: str, target_tier: str, success_url: str, cancel_url: str) -> str:
234:def check_and_enforce_coin_limit(user_identifier: str, success_url: str = "https://numista.ai/#/settings?stripe=success", cancel_url: str = "https://numista.ai/#/settings?stripe=cancel") -> bool:
325:def lock_overflow_coins(user_id: str, limit: int):
340:def unlock_user_coins(user_id: str):
[exit 0]

$ git show ca4e3d33:numista_backend/tier_gatekeeper.py | grep -n -E 'return 0$|tier == "power_user" or user_profile.get\("power_user"\)'
168:        return 0
238:    if tier == "power_user" or user_profile.get("power_user") is True:
273:    if tier == "power_user" or user_profile.get("power_user") is True:
[exit 0]
### E17 rules blob differs between ca4e3d33 and a3d7dca2; deny-all lines at base

$ git rev-parse ca4e3d33:numista_mobile/firestore.rules a3d7dca2:numista_mobile/firestore.rules
5863bd7954908fff9dd8cfb020871e951865ff61
edce8a54f2a63fbf459d120d82e62b10c3da9cff
[exit 0]

$ git show ca4e3d33:numista_mobile/firestore.rules | sed -n 334,337p
    // ── Deny everything else ──────────────────────────────────────────────────
    match /{document=**} {
      allow read, write: if false;
    }
[exit 0]

$ git show ca4e3d33:numista_mobile/firestore.rules | sed -n 69,73p
    // NOTE: match /users/{email}/profile was removed (13 Oct 2026).
    //   The app does not use a profile subcollection directly.
    //   sandbox_cleared, is_lifetime_family_estate, is_ai_qc_account, and
    //   beta_tester all live on the users/{email} doc itself and are guarded
    //   by _serverOnlyKeys() / _noEntitlementChange() below.
[exit 0]
### E18 TIER DOC KEY — writers (which users/{key} gets stripe_tier)

$ git grep -n -E '"stripe_tier"|stripe_tier.:' ca4e3d33 -- numista_backend ':!numista_backend/tests' ':!numista_backend/_scripts' ':!numista_backend/test_*.py'
ca4e3d33:numista_backend/create_grokbot_account.py:119:        "stripe_tier"        : BOT_TIER,
ca4e3d33:numista_backend/routes/payment_routes.py:153:            "stripe_tier": tier,
ca4e3d33:numista_backend/routes/payment_routes.py:222:            update_payload["stripe_tier"] = tier_val
ca4e3d33:numista_backend/routes/payment_routes.py:234:            update_payload["stripe_tier"] = "free"
ca4e3d33:numista_backend/routes/subaccount_routes.py:52:    tier = data.get("stripe_tier") or data.get("tier") or "free"
ca4e3d33:numista_backend/tier_gatekeeper.py:154:    tier = user_profile.get("stripe_tier") or user_profile.get("tier")
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:134:                'stripe_tier': 'family_estate',
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:145:                'stripe_tier': 'family_estate',
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:156:                'stripe_tier': 'family_estate',
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:168:                'stripe_tier': 'family_estate',
[exit 0]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | sed -n '47p;57p;73p;206,213p'
        user_uid = _user.get("uid") or _user.get("user_id") or ""
            client_reference_id=user_uid,
            metadata={"user_uid": user_uid, "target_tier": tier}
    user_uid = data_obj.get("client_reference_id") or data_obj.get("metadata", {}).get("user_uid")
    customer_email = data_obj.get("customer_email") or data_obj.get("email")
    stripe_customer_id = data_obj.get("customer")

    target_id = user_uid or customer_email

    if target_id:
        user_doc_ref = db.collection("users").document(target_id)
[exit 0]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | sed -n '96,102p;114p'
    user_email = (current_user.get("email") or "").strip().lower()
    uid        = current_user.get("uid") or current_user.get("user_id") or user_email

    try:
        target_id = uid or user_email
        stripe_customer_id = None
        user_doc_ref = db.collection("users").document(target_id)
            user_doc_ref.set({"stripe_customer_id": stripe_customer_id}, merge=True)
[exit 0]

$ git show ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py | sed -n '119p;182p'
        user_key = doc.id.lower().strip()
            db.collection('users').document(doc.id).set(payload, merge=True)
[exit 0]

$ git show ca4e3d33:numista_backend/create_grokbot_account.py | sed -n '83p;137p'
    doc_ref  = db.collection("users").document(BOT_EMAIL)
        db.collection("users").document(uid).set(user_doc, merge=True)
[exit 0]
### E19 TIER DOC KEY — readers

$ git grep -n -E "stripe_tier|beta_tester|is_lifetime_family_estate" ca4e3d33 -- numista_mobile/lib
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:169:      final stripeTier = (data['stripe_tier'] as String?) ?? (data['tier'] as String?) ?? 'free';
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:170:      final isLife     = data['is_lifetime_family_estate'] == true;
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:172:      final isBeta     = data['beta_tester'] == true;
ca4e3d33:numista_mobile/lib/widgets/beta_welcome_dialog.dart:9:  static const String _prefKey = 'beta_tester_welcome_seen_v2';
[exit 0]

$ git show ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart | sed -n '130,131p;162,172p'
  String get _uid =>
      FirebaseAuth.instance.currentUser?.email ?? '';
    _tierSub = FirebaseFirestore.instance
        .collection('users')
        .doc(_uid)
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      final data = snap.data() ?? {};
      final stripeTier = (data['stripe_tier'] as String?) ?? (data['tier'] as String?) ?? 'free';
      final isLife     = data['is_lifetime_family_estate'] == true;
      final isQc       = data['is_ai_qc_account'] == true;
      final isBeta     = data['beta_tester'] == true;
[exit 0]

$ git show ca4e3d33:numista_backend/routes/subaccount_routes.py | sed -n '46,53p;71p'
def _get_parent_tier(db: firestore.Client, parent_email: str) -> str:
    """Fetch the parent's actual subscription tier from Firestore."""
    doc = db.collection("users").document(parent_email).get()
    if not doc.exists:
        return "free"
    data = doc.to_dict() or {}
    tier = data.get("stripe_tier") or data.get("tier") or "free"
    return str(tier).lower().strip()
    tier = _get_parent_tier(db, req.parent_email)
[exit 0]

$ git show ca4e3d33:numista_backend/tier_gatekeeper.py | sed -n '112,121p'
def get_user_profile(user_identifier: str) -> dict:
    """
    Reads the user document from Firestore.
    Checks users/{uid} first. If missing or email-like, checks users/{email} fallback.
    """
    try:
        doc_ref = db.collection("users").document(user_identifier)
        doc = doc_ref.get()
        if doc.exists:
            return doc.to_dict() or {}
[exit 0]

$ git show ca4e3d33:numista_backend/routes/payment_routes.py | sed -n '138,147p'
    caller_uid = _user.get("uid") or _user.get("user_id") or ""
    caller_email = (_user.get("email") or "").strip().lower()
    is_dev_guest = os.environ.get("ALLOW_UNAUTHENTICATED") == "1" and caller_email == "dev_guest@numista.ai"
    if not _user.get("admin") and not is_dev_guest:
        if uid.strip() != caller_uid and uid.strip().lower() != caller_email:
            raise HTTPException(status_code=403, detail="Forbidden")
    try:
        profile = get_user_profile(uid)
        tier = get_user_tier(profile)
        coin_count = get_coin_count(uid)
[exit 0]

$ git grep -n -E 'get_user_profile\(|_get_parent_tier\(' ca4e3d33 -- numista_backend ':!numista_backend/tests' ':!numista_backend/_scripts' ':!numista_backend/test_*.py'
ca4e3d33:numista_backend/routes/payment_routes.py:145:        profile = get_user_profile(uid)
ca4e3d33:numista_backend/routes/subaccount_routes.py:46:def _get_parent_tier(db: firestore.Client, parent_email: str) -> str:
ca4e3d33:numista_backend/routes/subaccount_routes.py:71:    tier = _get_parent_tier(db, req.parent_email)
ca4e3d33:numista_backend/tier_gatekeeper.py:112:def get_user_profile(user_identifier: str) -> dict:
ca4e3d33:numista_backend/tier_gatekeeper.py:235:    user_profile = get_user_profile(user_identifier)
ca4e3d33:numista_backend/tier_gatekeeper.py:270:    user_profile = get_user_profile(user_identifier)
[exit 0]

$ git grep -n -E "\.email\b.*toLowerCase|email!?\.toLowerCase\(\)" ca4e3d33 -- numista_mobile/lib/screens/estate_planning_screen.dart numista_mobile/lib/services/auth_service.dart
ca4e3d33:numista_mobile/lib/services/auth_service.dart:42:    final email = user.email?.trim().toLowerCase() ?? '';
ca4e3d33:numista_mobile/lib/services/auth_service.dart:84:    final identifier = user.email != null ? user.email!.trim().toLowerCase() : user.uid;
ca4e3d33:numista_mobile/lib/services/auth_service.dart:93:    final identifier = user.email != null ? user.email!.trim().toLowerCase() : user.uid;
ca4e3d33:numista_mobile/lib/services/auth_service.dart:102:    final identifier = user.email != null ? user.email!.trim().toLowerCase() : user.uid;
ca4e3d33:numista_mobile/lib/services/auth_service.dart:111:    final identifier = user.email != null ? user.email!.trim().toLowerCase() : user.uid;
[exit 0]
```

### E-DOC (evidence_docs.sh output)
```text
### D1 input file hashes

$ sha256sum /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md /workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md /workspace/net827-p1/sag/SAG_RESULT_NET-827-P1_v1.0_95_PASS_ERIC-PASTE_20261112.md /workspace/net827-p1/COS_BUILD-READINESS_NET-827-P1_20261112.md /workspace/net827-p1/COS_YES-PREP_SERVER-ALLOWANCE-v1.2_20261112.md /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md /workspace/beta-cutoff/COS_SCORE_SERVER-BETA-ALLOWANCE-FREE10_v1.2_100_PASS_20261111.md /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
4530e3f687d9b6974e29ac3ac630362de9b1f177a4f8f86877dc6c33ad7e2133  /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
064e41e39df74ab21b6fa2ac57f085f15d1537877754cbc3233697962f49a6fa  /workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md
02c8937bc106fea5843fcc7d74388505c3512616b4e9b661a83299fd771bff04  /workspace/net827-p1/sag/SAG_RESULT_NET-827-P1_v1.0_95_PASS_ERIC-PASTE_20261112.md
c76a39a4c9035059bdb631f6c488e6254283f094f855eedb4fe4e52dc0f5cc55  /workspace/net827-p1/COS_BUILD-READINESS_NET-827-P1_20261112.md
ea5d2dae57a85058517bf5081cf1444d3714d2ab16d6dd468d60d56de8fcb4bc  /workspace/net827-p1/COS_YES-PREP_SERVER-ALLOWANCE-v1.2_20261112.md
2a4ed531fd6c887043db2f1581553dd4dd2ebe372022664d43282ad6ddc20a07  /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md
a2c9bb9045e36a1b162a1a699f51c9c3cdb563a368b9212eadfd82398e859fb3  /workspace/beta-cutoff/COS_SCORE_SERVER-BETA-ALLOWANCE-FREE10_v1.2_100_PASS_20261111.md
504f053895edb48b5d27dd70d3d7a9e1da71bdbd941084468d14baa8dcaaf612  /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md
86f204f6f2e2840f7b603a1ddf469a7ff874c80daa566c401e3736aa5f313733  /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
[exit 0]

$ wc -c /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md
 91778 /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
 94246 /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md
186024 total
[exit 0]
### D2 SAG D2 text (exact lines)

$ grep -n -F '| D2 |' /workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md
17:| D2 | MINOR | −1 | L129 (prose), L399–L435 / L545 (code) | Raw-case email folder promised but only lower-cased email passed to `enforce_entitlement` |
[exit 0]

$ sed -n 50,53p /workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md
### D2 — MINOR (−1)
**Where:** L129 (prose: pairs uid with lower-cased email “and raw-case `rec.email` / raw-case key … so both … folders are handled together”); code at L399–L402, L428–L435, L519, L545–L547 collects raw-case variants then passes only the lower-case email to `enforce_entitlement`.  
**Minimum repair:** Carry the raw-case key through `accounts_to_lock` and pass it to the count/lock/unlock calls (or state the exact v1.11 owner-key argument and drop the raw-case promise).  
**Regression risk:** Low. Current code can only under-lock (uncounted coins lower the visible count). Lazy `/api/stripe/subscription-status` reconcile corrects it. No over-lock possible.
[exit 0]

$ grep -n 'D2' /workspace/net827-p1/sag/SAG_RESULT_NET-827-P1_v1.0_95_PASS_ERIC-PASTE_20261112.md
11:- D2, D3, D4 confirmed as MINOR (−1 each).
[exit 0]
### D3 CoS readiness F2/F3 and D2 note

$ grep -n -E '^\*\*F2|^\*\*F3|swept_customer_ids\*\* means|guard_skipped\*\* is|D2 \(MINOR' /workspace/net827-p1/COS_BUILD-READINESS_NET-827-P1_20261112.md
89:**F2 (closes D3): exact definition of `swept_customer_ids` and `guard_skipped`**
95:**F3 (D2 clarification only, not a fix): code is authoritative**
107:- **D2 (MINOR, −1): the raw-case email folder isn't counted.**
[exit 0]
### D4 CoS SA v1.2 N1-N5

$ sed -n 63,67p /workspace/beta-cutoff/COS_SCORE_SERVER-BETA-ALLOWANCE-FREE10_v1.2_100_PASS_20261111.md | cut -c1-220
- **N1 (carried A3).** Auth Admin lookup failure 503s every caller, including paid/comp users, and `get_user` is a blocking call inside `async def` (as are today's Firestore calls). When NET-827 wires this into add paths
- **N2 (new, GUEST-FIFO-10 transition).** F4 keeps guests on NET-827's lock until FIFO ships. §11.7 then changes L632 to "no lock for guests" but does not say what happens to guest coins already moved to `locked_coins/�
- **N3 (defence in depth).** RX's server-only key list (NET-827 v1.10 L1519-1524) should also gain `_auth_created_ms` and `_auth_is_anonymous`, so a forged copy is blocked at the rules too, not only popped in code.
- **N4 (app contract).** `/subscription-status` can now return `stripe_tier: "founding_beta"` and `null` inside `daily_ai_allowance`. The app does not call the route today; NET-827's `refreshEntitlement` and any UI must 
- **N5 (sequencing gate).** C1's `load_entitlement_profile` fold-in (L916-919) is the one item that, if missed, would lock every Founding Beta member's coins above 10 at NET-827 go-live. Treat it as a hard NET-827 go-liv
[exit 0]
### D5 P1 dependency lines and signatures

$ sed -n 69,74p /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md | cut -c1-200
2. **Prerequisite 2 — Core NET-827 webhook/entitlement pieces:**
   - P1 lands **with or immediately after** the NET-827 pieces that introduce:
     - Event claim/lease bookkeeping on `stripe_events/{event_id}` (v1.11 §4.2).
     - `revoke_paid_tier(db, uid, email, customer_id=None, revoked_subscription_id=None)` and its customer-id sweep and transactional other-subscription guard (v1.11 §4.3 `L435-L444`).
     - `to_epoch`, `effective_limit`, `entitlement_ok`, `count_unique_coins`, `lock_overflow_coins`, `unlock_user_coins`, and `enforce_entitlement` in `numista_backend/tier_gatekeeper.py` (v1.11 §4.8
   - **Atomic landing requirement (GL-4 STOP, v1.11 `L449`, `L1486`):** Today's hard-coded Free-lock line at `numista_backend/routes/payment_routes.py:238` (`lock_overflow_coins(target_id, TIER_COIN_L
[exit 0]

$ grep -n -E '^def |^class ' /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
186:def load_entitlement_profile(db, uid, email, sign_in_provider=None, with_auth_facts=True):
219:def lock_overflow_coins(user_id: str, limit: int):
250:def load_entitlement_profile(
287:def enforce_entitlement(
326:def _validate_relock_uid(uid: str, caller: str) -> None:
336:def _auth_email_and_facts(uid: str) -> Tuple[Optional[str], Optional[str], dict]:
356:def resolve_relock_accounts(
524:def relock_after_revoke(
[exit 0]

$ grep -n -c 'swept_customer_ids' /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
4
[exit 0]

$ grep -n 'def revoke_paid_tier\|revoked_owner_keys = revoke_paid_tier\|guard_skipped' /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md | cut -c1-160
561:| Step 2 skipped all docs via other-subscription guard (`revoked_owner_keys == []`, `guard_skipped == True`) | No (`accounts` empty) | `revoke_skip_other_su
[exit 0]
### D6 SA v1.2 signatures

$ grep -n -E '^def |^class |^BETA_SIGNUP_CUTOFF_MS|^_AUTH_KEYS|^@functools' /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md
196:BETA_SIGNUP_CUTOFF_MS = 1797310800000
199:_AUTH_KEYS = ("_auth_created_ms", "_auth_is_anonymous")
202:class AuthFactsUnavailable(Exception):
207:@functools.lru_cache(maxsize=50000)
208:def _auth_facts_by_uid(uid: str) -> tuple:
219:def auth_beta_facts(uid: str, sign_in_provider: Optional[str] = None) -> dict:
296:def within_limit(tier: str, count: int) -> bool:
316:def get_user_profile(user_identifier: str) -> dict:
337:def get_user_profile(user_identifier: str, uid_for_auth: Optional[str] = None,
364:def get_user_tier(user_profile: dict) -> str:
402:def _coin_rank(tier: str) -> float:
408:def _item_limit(tier: str, item: str):
416:def _bigger(a, b):
423:def _tier_candidates(user_profile: dict) -> list:
443:def get_user_tier(user_profile: dict) -> str:
453:def get_user_allowance(user_profile: dict) -> dict:
643:def _isolate():
652:def fake_db():
665:def no_count():
671:def _rec(created_ms, providers=1):
678:def _tok(uid, email, admin=False, provider="password"):
788:def _signed_in(created_ms):
793:def test_tier_beta_tester_flag():
797:def test_tier_creation_timestamp_before_cutoff():
801:def test_tier_creation_timestamp_last_whole_second():
805:def test_tier_creation_timestamp_at_cutoff():
809:def test_tier_creation_timestamp_after_cutoff():
812:def test_tier_old_cutoff_now_inside_window():
816:def test_tier_guest_never_beta_by_date():
819:def test_tier_firestore_creation_timestamp_ignored():
822:def test_cutoff_constant_is_15_dec_midnight_est():
828:def test_tier_lifetime_family_estate():
832:def test_tier_empty_profile():
836:def test_anonymous_user_gets_free_tier():
[exit 0]

$ sed -n 710p /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md | cut -c1-200; sed -n 718p /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md | cut -c1-200; sed -n 771p /workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md | cut -c1-200
| P1 | `{**B, 'stripe_tier': 'estate'}`, this plan's limits | `T` = `'founding_beta'`; `A` = `{'coins': None, 'deepdive': 1500, 'invoice_scan': 750}` |
| P9 | `{'_auth_created_ms': 1797310800000, '_auth_is_anonymous': False, 'stripe_tier': 'estate'}` | `T` = `'estate'`; `A` = `{1000, 500, 250}` (this plan) and `{None, 500, 250}` (under `NET827`) |
| R12 (Eric Gold) | as R1, with `to_dict={'stripe_tier': 'estate'}`; run once plain and once under `NET827` | `?uid=user_A` | `_rec(1797310799999)` | 200; `coin_limit is None`, `daily_ai_allowance == 
[exit 0]
### D7 v1.10 US-only lines

$ sed -n '26p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
- Buyers (Eric, binding; US-only decided 11 Nov 2026, replacing the 10 Nov "non-US buyers allowed" answer): **checkout is US-only.** A US billing address is required when the Checkout Session is creat
[exit 0]

$ sed -n '105p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
| U1 | US-only | Eric, 11 Nov 2026: US-only checkout (replaces the 10 Nov 5:14 PM ET "non-US allowed" answer): US billing address required at create (`billing_address_collection="required"`), non-US r
[exit 0]

$ sed -n '327p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
- **US-only checkout (v1.10; Eric, 11 Nov 2026; replaces the v1.9.4 rule "Non-US billing addresses are allowed ... `billing_address_collection="auto"`").** At create, every Session (subscription and B
[exit 0]

$ sed -n '409,413p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
- **US-only check (v1.10; Eric decision of 11 Nov 2026; fail closed).** Applies to `checkout.session.completed` and `checkout.session.async_payment_succeeded`, for both kinds, after user resolution, t
  - Field checked: `customer_details.address.country` on the Session re-retrieved at fulfillment (the same re-retrieval used for the discount check; Stripe field shape writer-asserted, not in the pack
  - `country == "US"` (exact two-letter code, no case folding) → continue to the grant.
  - `customer_details`, `address` or `country` missing, `None` or empty (the shape differs from what is asserted): no grant, no refund, event `failed` with review flag `us_country_unreadable`, log, re
  - Any other value (non-US purchase): **rejected, no grant.** Writes no tier, no `stripe_customers` map, no `beta_special_until`/`beta_special_purchased`, no `stripe_subscription_id`. Then: (a) when 
[exit 0]

$ sed -n '425p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
  - `invoice.paid`: if `status == "paid"` and the subscription id is not in `entitlements/{uid}.rejected_non_us_subscription_ids` (v1.10: a subscription rejected by the US-only check is never granted 
[exit 0]

$ sed -n '1721p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
1. **OPEN RISK (Eric, 10 Nov 5:16 PM ET; rewritten in v1.10 for US-only):** foreign sales tax/legal review is deferred. Checkout is now US-only (Eric, 11 Nov): a US billing address is required at crea
[exit 0]

$ sed -n '1742p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
22. **(v1.10) US-only enforcement fields not confirmable from the packet.** (a) `billing_address_collection="required"` is a Stripe Checkout Session parameter (values `auto` and `required`) writer-ass
[exit 0]

$ sed -n '1843,1851p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
| 2 | §0, L21 Buyers | "non-US buyers allowed; USD only; Stripe Tax off; `billing_address_collection="auto"`" -> US-only checkout (US billing address required at create, non-US rejected at completion
| 3 | §0, new bullet after L21 | (none) -> Beta signup cutoff 14 Dec 2026 11:59 PM ET = `BETA_SIGNUP_CUTOFF_MS = 1797310800000`, one server constant | Decision 1 (SAG P3) |
| 4 | §2a, L99 row U1 | "withdrawn by Eric; non-US, USD, Tax off, billing auto" -> US-only per Eric 11 Nov; `billing_address_collection="required"`; reject non-US at completion | Decision 2 |
| 5 | §3, L215 `tier_gatekeeper.py` row | "`get_user_tier` and `create_upgrade_checkout_session` untouched" -> constant added; `get_user_tier` changes only the cutoff literal (`:149`) and comment (`:
| 6 | §3, L218 `main.py` row | + `/api/review/keep_set_as_is` gains `Depends(get_current_user)` and the token-bound limit check | F5 |
| 7 | §3, L237 `stripe_service.dart` row; new row after it | "allowlist (§4.7) + `refreshEntitlement()`" -> + `launchCheckoutSession` sends `interval` (default `estate` -> `year`, else `month`); new
| 8 | §4.1, L320 | "Non-US billing addresses are allowed ... `billing_address_collection="auto"` ..." -> US-only rule (`billing_address_collection="required"`; country check at fulfillment; no `shipp
| 9 | §4.1, L321 idempotency order | T1 "write `checkout_pending={state: "creating", expires_at}`" -> `expires_at: checkout_expires_at` computed once as now + 1860 s, passed unchanged as the Stripe S
| 10 | §4.3, new bullet after L401 | (none) -> "US-only check" (field `customer_details.address.country == "US"`; reject, refund, cancel, tombstone `rejected_non_us_subscription_ids`; unreadable coun
[exit 0]

$ sed -n '1889p' /workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md | cut -c1-200
| **Decision 2** (US-only checkout) | §0 Buyers bullet; §2a U1; §4.1 US-only bullet; §4.3 US-only check; §4.9 table; §8; §10 item 1 and item 22 | pytest US-only paragraph in §7.1 (create param
[exit 0]
### D8 v1.11 anchors used

$ grep -n -E '^### 4\.(1|2|3|4|5|8|9)' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
260:### 4.1 Allowlist, prices, session create (B1, P1, U1, X5, B4) — unchanged from v1.7 except the two storage locations marked §4.9
342:### 4.2 Event claim with lease (B4, D3) — unchanged from v1.7
376:### 4.3 Webhook fulfillment (B2, B3, D2, D5; A1, A3 carried from v1.8)
454:### 4.4 Refund/dispute (B5, D6, D7) — unchanged from v1.7 except the server-only subscription id
470:### 4.5 Limits (L1, L2) — the v1.7 ladder; allowance logic owned by the server allowance plan v1.2 (v1.11 fixes 3, 5, 6)
535:### 4.8 Entitlement, coin count, lock and unlock (Eric decisions; v1.7 N3, v1.8 R1/R2, A2, A4, harvest G4/G5/G6/G9)
658:### 4.9 Server-only state and why NET-827 needs no Firestore rules change (v1.8 R1, CoS direction 3, harvest G1)
679:### 4.10 CSV export (Eric decision; v1.7 N1/N3, v1.8 R2/R5, A5, harvest H11)
691:### 4.11 Runtime data-client guard: complete inventory (v1.7 N1, v1.8 R3/R4, harvest H6/G7)
[exit 0]

$ sed -n 31p /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md | cut -c1-200
- Buyers (Eric, binding; 11 Nov 2026, 7:05 PM ET, verbatim: "We aren't seeking outside US customers, but we won't turn them away"; this replaces the earlier 11 Nov US-only decision): **non-US buyers a
[exit 0]

$ grep -n -c 'billing_address_collection="auto"' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
8
[exit 0]
```

### E-SDK (pinned wheels + offline probe)
```text
$ cd /tmp/wheels && python3 -m pip download --no-deps --only-binary=:all: google-cloud-firestore==2.26.0 firebase_admin==7.3.0 stripe==15.2.1 -d .
4538491d20a0edf12e0ad19c18d31e4e6e2f18d149cdf9ba7f8623ff1e4cda97  firebase_admin-7.3.0-py3-none-any.whl
307e6d3aed1a15e7083d9bac1871cb439be17620e035de960225bb00acc771de  google_cloud_firestore-2.26.0-py3-none-any.whl
49571ffbfd7944daae4000e33d3b42705012ee7aae003b7b67868c1e59d442f5  stripe-15.2.1-py3-none-any.whl

$ rg -n (symbols) in unpacked pinned wheels
187:class FieldFilter(BaseFilter):
335:def transactional(to_wrap: Callable) -> _Transactional:
363:class UserNotFoundError(exceptions.NotFoundError):
314:def get_user(uid, app=None):
333:def get_user_by_email(email, app=None):
4:    CURRENT = "2026-05-27.dahlia"
88:class StripeObject:
532:    def to_dict(
rg -c 'def get(' _stripe_object.py: 0
115:        "charge.dispute.closed",
116:        "charge.dispute.created",
124:        "charge.refunded",
129:        "checkout.session.completed",
154:        "customer.subscription.deleted",
160:        "customer.subscription.updated",
190:        "invoice.paid",
193:        "invoice.payment_failed",
1520:    parent: Optional[Parent]
1525:    payments: Optional[ListObject["InvoicePayment"]]
rg -c '^    payment_intent:' _invoice.py: 0
rg -c '^    subscription:' _invoice.py: 0
42:        payment_intent: Optional[ExpandableField["PaymentIntent"]]
21:    invoice: NotRequired[str]
2265:    amount_refunded: int
2306:    customer: Optional[ExpandableField["Customer"]]
2365:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
2394:    refunded: bool
422:    charge: ExpandableField["Charge"]
466:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
2283:    client_reference_id: Optional[str]
2443:    mode: Literal["payment", "setup", "subscription"]
2460:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
2487:    payment_status: Literal["no_payment_required", "paid", "unpaid"]
2544:    subscription: Optional[ExpandableField["Subscription"]]

$ /workspace/venv-gcp/bin/python /workspace/net827-core/sdkprobe.py   (local, offline; signs a fake payload with a dummy secret)
stripe 15.2.1
isinstance dict: False
ev['id']: evt_probe | ev.type: invoice.paid
ev.get('id') -> AttributeError get
obj.get('customer') -> AttributeError get
to_dict id: evt_probe | nested is dict: True
```

### E-PROBE source (sdkprobe.py)
```python
import sys, json, time, hmac, hashlib
sys.path.insert(0, "/tmp/wheels/x/stripe-15.2.1-py3-none-any.whl")
import stripe
print("stripe", stripe.VERSION)
secret = "whsec_probe"
payload = json.dumps({"id": "evt_probe", "object": "event", "type": "invoice.paid",
                      "data": {"object": {"object": "invoice", "customer": "cus_x", "metadata": {}}}})
ts = int(time.time())
sig = hmac.new(secret.encode(), f"{ts}.{payload}".encode(), hashlib.sha256).hexdigest()
ev = stripe.Webhook.construct_event(payload, f"t={ts},v1={sig}", secret)
print("isinstance dict:", isinstance(ev, dict))
print("ev['id']:", ev["id"], "| ev.type:", ev.type)
try:
    print(ev.get("id"))
except Exception as e:
    print("ev.get('id') ->", type(e).__name__, e)
obj = ev["data"]["object"]
try:
    print(obj.get("customer"))
except Exception as e:
    print("obj.get('customer') ->", type(e).__name__, e)
print("to_dict id:", ev.to_dict()["id"], "| nested is dict:", isinstance(ev.to_dict()["data"]["object"], dict))
```

### E-SCRIPT evidence.sh
```bash
#!/bin/bash
# Read-only evidence for PLAN_NET827-CORE v1.0. Only git show/grep/ls-tree/rev-parse/merge-base, sed, grep, sha256sum.
R=/workspace/net816-intake-20261110/repo
B=ca4e3d33
cd $R
run(){ echo; echo "\$ $*"; eval "$@"; echo "[exit $?]"; }
echo "### E1 base"
run "git rev-parse $B"
run "git log -1 --format='%H %cI %s' $B"
echo "### E2 holds not ancestors of base (exit 1 = not ancestor)"
for h in c547b7a0 c294fd3c 76ffca1a; do run "git merge-base --is-ancestor $h $B"; done
run "git rev-parse 9f04550a"
echo "### E3 absence of the two new functions"
run "git grep -n -E 'def revoke_paid_tier|def enforce_entitlement' $B -- numista_backend"
run "git grep -n -E 'revoke_paid_tier|enforce_entitlement' $B"
echo "### E4 absence of other core symbols / collections"
run "git grep -n -E 'load_entitlement_profile|count_unique_coins|effective_limit|entitlement_ok|def to_epoch|claim_event|LEASE_SECONDS|PURCHASABLE' $B -- numista_backend"
run "git grep -n -E 'stripe_payments|stripe_customers|locked_coins|collection\(\"entitlements\"\)' $B -- numista_backend numista_mobile/lib"
echo "### E5 Server Allowance v1.2 symbols absent at base (not built)"
run "git grep -n -E 'BETA_SIGNUP_CUTOFF_MS|def get_user_allowance|AuthFactsUnavailable|def auth_beta_facts|_AUTH_KEYS' $B -- numista_backend"
run "git grep -n -E '^from firebase_admin|^import firebase_admin' $B -- numista_backend/tier_gatekeeper.py"
echo "### E6 checkout session creation sites"
run "git grep -n 'checkout.Session.create' $B -- numista_backend ':!numista_backend/_scripts'"
echo "### E7 callers of lock/unlock/count helpers"
run "git grep -n -E 'lock_overflow_coins|unlock_user_coins|get_coin_count' $B -- numista_backend ':!numista_backend/_scripts'"
echo "### E8 blob identity of edited files"
for c in ca4e3d33 9f04550a a3d7dca2; do run "git rev-parse $c:numista_backend/routes/payment_routes.py $c:numista_backend/tier_gatekeeper.py"; done
run "git show $B:numista_backend/routes/payment_routes.py | wc -l"
run "git show $B:numista_backend/tier_gatekeeper.py | wc -l"
echo "### E9 anchor uniqueness in payment_routes.py at base (count must be 1)"
P="git show $B:numista_backend/routes/payment_routes.py"
for s in '@router.post("/create-checkout-session")' 'user_email = (_user.get("email") or "").strip().lower()' 'tier = req.tier.lower()' 'session = stripe.checkout.Session.create(' 'metadata={"user_uid": user_uid, "target_tier": tier}' '@router.get("/subscription-status")' 'profile = get_user_profile(uid)' 'event = stripe.Webhook.construct_event(payload, sig_header, webhook_secret)' 'event_id = event.get("id", str(uuid.uuid4()))' 'if event_ref.get().exists:' 'tier_val = data_obj.get("metadata", {}).get("target_tier", "pro")' 'target_id = user_uid or customer_email' 'lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])' 'unlock_user_coins(target_id)' 'event_ref.set({"processed_at"'; do echo; echo "\$ $P | grep -n -F '$s'"; $P | grep -n -F "$s"; echo "[count $($P | grep -c -F "$s")]"; done
echo "### E10 router mount and public allowlist"
run "git grep -n -E 'payment_router|\"/api/stripe/webhook\"|\"/webhook\"' $B -- numista_backend/main.py"
run "git grep -n 'sign_in_provider' $B -- numista_backend/main.py numista_backend/routes"
run "git grep -n -E 'async def get_current_user|request.state.user = decoded' $B -- numista_backend"
echo "### E11 deployed rules file, server-only keys, deny-all"
run "git show $B:numista_mobile/firebase.json | sed -n 2,5p"
run "git show $B:numista_mobile/firestore.rules | grep -n -E 'function _serverOnlyKeys|stripe_tier.,|sandbox_cleared|Deny everything else|match /\{document=\*\*\}'"
run "git show $B:numista_mobile/firestore.rules | grep -c -E 'stripe_customer_id|_auth_created_ms|locked_coins|entitlements|stripe_events'"
echo "### E12 pinned SDKs"
run "git grep -n -E '^(stripe|google-cloud-firestore|firebase_admin|fastapi|starlette|pytest)==' $B -- numista_backend/requirements.txt"
echo "### E13 existing tests touching Stripe routes / helpers"
run "git grep -l -E 'payment_routes|create-checkout-session|subscription-status|api/stripe/webhook|lock_overflow_coins|unlock_user_coins' $B -- numista_backend/tests numista_backend/test_*.py"
run "git ls-tree --name-only $B numista_backend/routes/"
echo "### E14 mobile callers"
run "git grep -n -E 'launchCheckoutSession|subscription-status|create-checkout-session' $B -- numista_mobile/lib"
run "git grep -n -E 'founding_beta|daily_ai_allowance|coin_limit' $B -- numista_mobile/lib"
echo "### E15 Beta Special absent at base"
run "git grep -n -i -E 'beta_special|BETA_SPECIAL' $B -- numista_backend numista_mobile/lib"
echo "### E16 tier table at base"
run "git show $B:numista_backend/tier_gatekeeper.py | grep -n -E '^    \"(free|pro|numismatist|dealer|estate|family_estate|sovereign|power_user)\": [0-9f]'"
run "git show $B:numista_backend/tier_gatekeeper.py | grep -n -E 'def (get_coin_count|lock_overflow_coins|unlock_user_coins|create_upgrade_checkout_session|get_user_tier|get_user_profile|check_and_enforce_coin_limit)'"
run "git show $B:numista_backend/tier_gatekeeper.py | grep -n -E 'return 0$|tier == \"power_user\" or user_profile.get\(\"power_user\"\)'"
echo "### E17 rules blob differs between ca4e3d33 and a3d7dca2; deny-all lines at base"
run "git rev-parse $B:numista_mobile/firestore.rules a3d7dca2:numista_mobile/firestore.rules"
run "git show $B:numista_mobile/firestore.rules | sed -n 334,337p"
run "git show $B:numista_mobile/firestore.rules | sed -n 69,73p"
echo "### E18 TIER DOC KEY — writers (which users/{key} gets stripe_tier)"
run "git grep -n -E '\"stripe_tier\"|stripe_tier.:' $B -- numista_backend ':!numista_backend/tests' ':!numista_backend/_scripts' ':!numista_backend/test_*.py'"
run "git show $B:numista_backend/routes/payment_routes.py | sed -n '47p;57p;73p;206,213p'"
run "git show $B:numista_backend/routes/payment_routes.py | sed -n '96,102p;114p'"
run "git show $B:numista_backend/upgrade_beta_testers_to_estate.py | sed -n '119p;182p'"
run "git show $B:numista_backend/create_grokbot_account.py | sed -n '83p;137p'"
echo "### E19 TIER DOC KEY — readers"
run "git grep -n -E \"stripe_tier|beta_tester|is_lifetime_family_estate\" $B -- numista_mobile/lib"
run "git show $B:numista_mobile/lib/screens/estate_planning_screen.dart | sed -n '130,131p;162,172p'"
run "git show $B:numista_backend/routes/subaccount_routes.py | sed -n '46,53p;71p'"
run "git show $B:numista_backend/tier_gatekeeper.py | sed -n '112,121p'"
run "git show $B:numista_backend/routes/payment_routes.py | sed -n '138,147p'"
run "git grep -n -E 'get_user_profile\(|_get_parent_tier\(' $B -- numista_backend ':!numista_backend/tests' ':!numista_backend/_scripts' ':!numista_backend/test_*.py'"
run "git grep -n -E \"\\.email\\b.*toLowerCase|email!?\\.toLowerCase\\(\\)\" $B -- numista_mobile/lib/screens/estate_planning_screen.dart numista_mobile/lib/services/auth_service.dart"
```

### E-SCRIPT evidence_docs.sh
```bash
#!/bin/bash
run(){ echo; echo "\$ $*"; eval "$@"; echo "[exit $?]"; }
P1=/workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
SAG=/workspace/net827-p1/sag/SAG_REVIEW_NET-827-P1_v1.0_20261112.md
SAGR=/workspace/net827-p1/sag/SAG_RESULT_NET-827-P1_v1.0_95_PASS_ERIC-PASTE_20261112.md
RDY=/workspace/net827-p1/COS_BUILD-READINESS_NET-827-P1_20261112.md
YP=/workspace/net827-p1/COS_YES-PREP_SERVER-ALLOWANCE-v1.2_20261112.md
SA=/workspace/beta-cutoff/PLAN_SERVER-BETA-ALLOWANCE-AND-FREE10_v1.2_CODE-WRITING_20261111.md
COSSA=/workspace/beta-cutoff/COS_SCORE_SERVER-BETA-ALLOWANCE-FREE10_v1.2_100_PASS_20261111.md
V10=/workspace/net827-claude/claude-try9/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.10_CLAUDE_20261111.md
V11=/workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
echo "### D1 input file hashes"
run "sha256sum $P1 $SAG $SAGR $RDY $YP $SA $COSSA $V10 $V11"
run "wc -c $P1 $SA"
echo "### D2 SAG D2 text (exact lines)"
run "grep -n -F '| D2 |' $SAG"
run "sed -n 50,53p $SAG"
run "grep -n 'D2' $SAGR"
echo "### D3 CoS readiness F2/F3 and D2 note"
run "grep -n -E '^\*\*F2|^\*\*F3|swept_customer_ids\*\* means|guard_skipped\*\* is|D2 \(MINOR' $RDY"
echo "### D4 CoS SA v1.2 N1-N5"
run "sed -n 63,67p $COSSA | cut -c1-220"
echo "### D5 P1 dependency lines and signatures"
run "sed -n 69,74p $P1 | cut -c1-200"
run "grep -n -E '^def |^class ' $P1"
run "grep -n -c 'swept_customer_ids' $P1"
run "grep -n 'def revoke_paid_tier\|revoked_owner_keys = revoke_paid_tier\|guard_skipped' $P1 | cut -c1-160"
echo "### D6 SA v1.2 signatures"
run "grep -n -E '^def |^class |^BETA_SIGNUP_CUTOFF_MS|^_AUTH_KEYS|^@functools' $SA"
run "sed -n 710p $SA | cut -c1-200; sed -n 718p $SA | cut -c1-200; sed -n 771p $SA | cut -c1-200"
echo "### D7 v1.10 US-only lines"
for r in 26 105 327 409,413 425 1721 1742 1843,1851 1889; do run "sed -n '${r}p' $V10 | cut -c1-200"; done
echo "### D8 v1.11 anchors used"
run "grep -n -E '^### 4\.(1|2|3|4|5|8|9)' $V11"
run "sed -n 31p $V11 | cut -c1-200"
run "grep -n -c 'billing_address_collection=\"auto\"' $V11"
```

---

## Appendix V — v1.1 evidence (commands and verbatim output)
Script (read-only: `git show` / `git grep` / `git rev-parse` on `ca4e3d33`, `sha256sum` of local files, `grep`/`sed` of the pinned Stripe 15.2.1 source already unpacked offline at `/tmp/stripesdk`): `/workspace/net827-core/v11/evidence_v11.sh`. No Stripe, Firebase, Firestore or gcloud call. Output pasted unedited. Sections: V1 document hashes; V2 Argon M1; V3 Estate gate (A-a; line numbers shown as `n+127` = file line); V4 checkout / webhook / tier code (A-b, A-c, E-1; the `sed -n '44,80p'` block starts at file line 44, the `'204,241p'` block at 204, and the tier_gatekeeper block prints 41-61, 136-157, 174-200); V5 rules (F1); V6 SDK field lines.

Additional anchors read this turn (not in the script output): `routes/subaccount_routes.py:46-53` (`_get_parent_tier`), `payment_routes.py:166-167` (`@router.post("/webhook")` / `async def api_stripe_webhook`), `tier_gatekeeper.py:146-152` (`creation_timestamp` read), `tier_gatekeeper.py:244-262` (the only caller of `create_upgrade_checkout_session`, `:254`, inside `try/except Exception`), `test_tier_gatekeeper.py:145-167`, SA plan L423-440 (`_tier_candidates`), P1 L276-279 (comp-flag OR).

```
### V1 document hashes

$ sha256sum /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.0_CODE-WRITING_20261112.md /workspace/net827-core/COS_SCORE_NET827-CORE_v1.0_93_REVISE_20261112.md /workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
ccf7d1ed29e475053a70fee280ab9554a20bc92d4b57978947f3e7787e76bf24  /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.0_CODE-WRITING_20261112.md
3bfd144ebb0e92259eaf799eeb7aa89cf85e1c492aa329889d9fb9d233d98311  /workspace/net827-core/COS_SCORE_NET827-CORE_v1.0_93_REVISE_20261112.md
5ee0896751bb8c33b9ff9c4134d2934cc86bd6074d69993d8e1fc1259206d648  /workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md
86f204f6f2e2840f7b603a1ddf469a7ff874c80daa566c401e3736aa5f313733  /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git rev-parse ca4e3d33
ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307
[exit 0]
### V2 Argon review M1 and its evidence

$ grep -n -i -E 'M1|fail.?open|onError|subscription_data|customer' /workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md | head -40
28:     - `customer.subscription.updated` and `customer.subscription.deleted` resolve to **no user at all**, so a cancellation never downgrades anyone.
44:| 1d | Stripe tier written to users/{uid}, read from users/{email} | **Confirmed, and worse than reported** (see M1) | payment_routes.py:47, 57, 73, 97-114, 206-238. estate_planning_screen.dart:130-131, 162-182 | same lines | same lines | **Not reachable today.** No Dart file calls `StripeService.` (stripe_service.dart:13, 50 are defined but unused), and records say Stripe is OFF. It goes live with NET-827. | **Blocker for NET-827** | **Yes** |
62:207:    customer_email = data_obj.get("customer_email") or data_obj.get("email")
63:210:    target_id = user_uid or customer_email
65:220:        if event_type in ["checkout.session.completed", "customer.subscription.updated", "invoice.paid"]:
67:233:        elif event_type == "customer.subscription.deleted":
70:- `metadata` is set only on the Checkout Session; there is no `subscription_data.metadata`. Two consequences follow:
71:  - Subscription objects have no client_reference_id, no customer_email and no metadata.user_uid, so updated and deleted events give `target_id=None`. Nothing is written, so there is no downgrade and no `lock_overflow_coins`.
72:  - Invoice objects carry `customer_email` but no `target_tier`, so `invoice.paid` writes `stripe_tier="pro"` to `users/{email}` even for an Estate purchase.
75:- The customer portal writes `stripe_customer_id` to `users/{uid}` (:97-114).
88:- Line 182 is the `onError` branch, so a failed read **grants** family_estate. That is an access fail-open the report didn't mention.
95:  - `users/{firebase_uid}`: checkout.session.completed, plus the customer portal's stripe_customer_id
96:  - `users/{email}`: invoice.paid and invoice.payment_failed, through customer_email
97:  - nothing: customer.subscription.updated and .deleted
160:| **M1** (Blocker for NET-827) | Stripe entitlements keyed to the canonical owner key; the cancel path works | `routes/payment_routes.py`, `routes/deps.py`, `estate_planning_screen.dart` | (1) Add `resolve_owner_key(user)` to deps.py, same logic as main.py:3088-3103. (2) Checkout: `client_reference_id=owner_key`, and put `metadata` **and** `subscription_data.metadata={"owner_key","target_tier"}`. (3) Webhook: resolve the target as subscription metadata.owner_key, else a `stripe_customer_id`→owner lookup (store the mapping at checkout), else customer_email lowercased. Never default the tier to "pro"; read the tier from the price or product id. (4) Customer portal writes to `users/{owner_key}`. (5) Flutter `onError` must fail **closed** (`free`). | pytest with a mocked `construct_event`: checkout.session.completed, invoice.paid, customer.subscription.updated and customer.subscription.deleted for an Estate buyer all land on `users/{email}`, set tier `estate`, and the deletion sets `free`. No doc is written under `users/{uid}`. A widget test shows a Firestore error gives no Estate access. |
178:4. **Item 1 scope.** The scan, import and attorney mismatches are real but **dormant**: no app caller, and the live attorney portal uses an email-keyed path. Stripe is **worse** than reported (cancel no-op, `invoice.paid` forces "pro" on the email doc, Flutter fail-open), but it is not live today.
[exit 0]
### V3 Estate gate (A-a)

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart | sed -n '128,190p' | cat -n | sed 's/^ *\([0-9]*\)/\1+127/' 
1+127	    with SingleTickerProviderStateMixin {
2+127	  late final TabController _tabs;
3+127	  String get _uid =>
4+127	      FirebaseAuth.instance.currentUser?.email ?? '';
5+127	
6+127	  // ── Subscription tier & Flag-driven entitlements ─────────────────────────────
7+127	  String _subscriptionTier = '';
8+127	  bool   _isLifetime       = false;
9+127	  bool   _isAiQc           = false;
10+127	  bool   _isBetaTester     = false;
11+127	  bool   _tierLoaded       = false;
12+127	  StreamSubscription<DocumentSnapshot>? _tierSub;
13+127	
14+127	  bool get _hasEstateAccess =>
15+127	      _subscriptionTier == 'family_estate' ||
16+127	      _subscriptionTier == 'estate'        ||
17+127	      _subscriptionTier == 'pro'           ||
18+127	      _isLifetime                           ||
19+127	      _isAiQc                               ||
20+127	      _isBetaTester                         ||
21+127	      _uid.endsWith('@numista.ai');
22+127	
23+127	  @override
24+127	  void initState() {
25+127	    super.initState();
26+127	    _tabs = TabController(length: 4, vsync: this);
27+127	    _listenToTier();
28+127	  }
29+127	
30+127	  void _listenToTier() {
31+127	    if (_uid.isEmpty) {
32+127	      setState(() { _tierLoaded = true; });
33+127	      return;
34+127	    }
35+127	    _tierSub = FirebaseFirestore.instance
36+127	        .collection('users')
37+127	        .doc(_uid)
38+127	        .snapshots()
39+127	        .listen((snap) {
40+127	      if (!mounted) return;
41+127	      final data = snap.data() ?? {};
42+127	      final stripeTier = (data['stripe_tier'] as String?) ?? (data['tier'] as String?) ?? 'free';
43+127	      final isLife     = data['is_lifetime_family_estate'] == true;
44+127	      final isQc       = data['is_ai_qc_account'] == true;
45+127	      final isBeta     = data['beta_tester'] == true;
46+127	
47+127	      setState(() {
48+127	        _subscriptionTier = stripeTier;
49+127	        _isLifetime       = isLife;
50+127	        _isAiQc           = isQc;
51+127	        _isBetaTester     = isBeta;
52+127	        _tierLoaded       = true;
53+127	      });
54+127	    }, onError: (_) {
55+127	      if (mounted) setState(() { _subscriptionTier = 'family_estate'; _tierLoaded = true; });
56+127	    });
57+127	  }
58+127	
59+127	  @override
60+127	  void dispose() {
61+127	    _tierSub?.cancel();
62+127	    _tabs.dispose();
63+127	    super.dispose();
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'family_estate|_hasEstateAccess' ca4e3d33 -- numista_mobile/lib
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:141:  bool get _hasEstateAccess =>
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:142:      _subscriptionTier == 'family_estate' ||
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:170:      final isLife     = data['is_lifetime_family_estate'] == true;
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:182:      if (mounted) setState(() { _subscriptionTier = 'family_estate'; _tierLoaded = true; });
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:205:                  : _hasEstateAccess
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7134:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7149:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7165:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7180:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7195:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7209:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
ca4e3d33:numista_mobile/lib/screens/home_dashboard.dart:7222:      'Valuation: fix face/melt value math, add report modal, upgrade beta testers to family_estate',
[exit 0]
### V4 checkout and webhook today (A-b, A-c, E-1)

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_backend/routes/payment_routes.py | sed -n '44,80p'
        raise HTTPException(status_code=502, detail="Stripe is not configured")

    try:
        user_uid = _user.get("uid") or _user.get("user_id") or ""
        user_email = (_user.get("email") or "").strip().lower()
        tier = req.tier.lower()
        unit_amount = 2900 if tier in ["estate", "family_estate"] else 499
        interval = "year" if tier in ["estate", "family_estate"] else "month"
        
        session = stripe.checkout.Session.create(
            payment_method_types=['card'],
            mode='subscription',
            customer_email=user_email,
            client_reference_id=user_uid,
            allow_promotion_codes=True,
            line_items=[{
                'price_data': {
                    'currency': 'usd',
                    'product_data': {
                        'name': f"Numista.AI {req.tier.capitalize()} Tier Subscription",
                        'description': "AI Grading, Unlimited Checklists & Legal Estate Suite"
                    },
                    'unit_amount': unit_amount,
                    'recurring': {'interval': interval}
                },
                'quantity': 1,
            }],
            success_url="https://numista.ai/#/settings?stripe=success",
            cancel_url="https://numista.ai/#/settings?stripe=cancel",
            metadata={"user_uid": user_uid, "target_tier": tier}
        )
        return {"checkout_url": session.url, "session_id": session.id}
    except HTTPException:
        raise
    except Exception:
        logger.exception("Stripe checkout session creation failed")
        raise HTTPException(status_code=502, detail="Unable to create Stripe checkout session")
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_backend/routes/payment_routes.py | sed -n '204,241p'
    event_type = event.get("type", "")
    data_obj = event.get("data", {}).get("object", {})
    user_uid = data_obj.get("client_reference_id") or data_obj.get("metadata", {}).get("user_uid")
    customer_email = data_obj.get("customer_email") or data_obj.get("email")
    stripe_customer_id = data_obj.get("customer")

    target_id = user_uid or customer_email

    if target_id:
        user_doc_ref = db.collection("users").document(target_id)
        update_payload = {
            "updated_at": datetime.now(timezone.utc).isoformat()
        }
        if stripe_customer_id:
            update_payload["stripe_customer_id"] = stripe_customer_id

        if event_type in ["checkout.session.completed", "customer.subscription.updated", "invoice.paid"]:
            tier_val = data_obj.get("metadata", {}).get("target_tier", "pro")
            update_payload["stripe_tier"] = tier_val
            update_payload["subscription_status"] = "active"
            update_payload["grace_period_until"] = None
            user_doc_ref.set(update_payload, merge=True)
            unlock_user_coins(target_id)
        elif event_type == "invoice.payment_failed":
            # 3-day grace period
            grace_until = (datetime.now(timezone.utc) + timedelta(days=3)).isoformat()
            update_payload["subscription_status"] = "past_due"
            update_payload["grace_period_until"] = grace_until
            user_doc_ref.set(update_payload, merge=True)
        elif event_type == "customer.subscription.deleted":
            update_payload["stripe_tier"] = "free"
            update_payload["subscription_status"] = "canceled"
            update_payload["grace_period_until"] = None
            user_doc_ref.set(update_payload, merge=True)
            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])

    event_ref.set({"processed_at": datetime.now(timezone.utc).isoformat(), "type": event_type})
    return {"status": "success", "event_type": event_type}
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_backend/tier_gatekeeper.py | sed -n '41,61p;136,157p;174,200p'
TIER_COIN_LIMITS = {
    "free": 20,
    "pro": 100,
    "numismatist": 250,
    "dealer": 500,
    "estate": 1000,
    "family_estate": 2500,
    "sovereign": float("inf"),
    "power_user": float("inf"),
}

TIER_DAILY_ALLOWANCES = {
    "free": {"deepdive": 3, "invoice_scan": 1},
    "pro": {"deepdive": 25, "invoice_scan": 15},
    "numismatist": {"deepdive": 50, "invoice_scan": 30},
    "dealer": {"deepdive": 100, "invoice_scan": 50},
    "estate": {"deepdive": 500, "invoice_scan": 250},
    "family_estate": {"deepdive": 1500, "invoice_scan": 750},
    "sovereign": {"deepdive": 5000, "invoice_scan": 2500},
    "power_user": {"deepdive": float("inf"), "invoice_scan": float("inf")}
}
    2026-11-26T05:00Z) is enforced on the client by account creationTime.
    The server treats beta_tester=True as permanent family_estate regardless of any
    beta_access_expires field written by the Aug 2026 backfill script.
    """
    if user_profile.get("is_lifetime_family_estate") or user_profile.get("is_ai_qc_account"):
        return "family_estate"
    if user_profile.get("beta_tester"):
        return "family_estate"  # permanent — do NOT check beta_access_expires

    # Also grant beta tier if account was created before the Facebook ad launch (1795669200000 ms epoch)
    creation_ts = user_profile.get('creation_timestamp')
    if creation_ts is not None:
        try:
            if int(creation_ts) < 1795669200000:
                return 'family_estate'
        except (ValueError, TypeError):
            pass

    tier = user_profile.get("stripe_tier") or user_profile.get("tier")
    if tier:
        return str(tier).lower().strip()
    return "free"
def create_upgrade_checkout_session(user_id: str, email: str, target_tier: str, success_url: str, cancel_url: str) -> str:
    sec_key = os.getenv("STRIPE_SECRET_KEY")
    if not sec_key:
        raise ValueError("STRIPE_SECRET_KEY is not set in environment.")
    stripe.api_key = sec_key

    price_map = {
        "pro": os.getenv("STRIPE_PRICE_PRO", "price_1ProMockID"),
        "numismatist": os.getenv("STRIPE_PRICE_NUMISMATIST", "price_1NumismatistMockID"),
        "dealer": os.getenv("STRIPE_PRICE_DEALER", "price_1DealerMockID"),
        "estate": os.getenv("STRIPE_PRICE_ESTATE", "price_1EstateMockID"),
        "family_estate": os.getenv("STRIPE_PRICE_FAMILY_ESTATE", "price_1FamilyEstateMockID"),
        "sovereign": os.getenv("STRIPE_PRICE_SOVEREIGN", "price_1SovereignMockID"),
    }

    price_id = price_map.get(target_tier.lower(), price_map["pro"])

    session = stripe.checkout.Session.create(
        payment_method_types=["card"],
        customer_email=email,
        client_reference_id=user_id,
        line_items=[{"price": price_id, "quantity": 1}],
        mode="subscription",
        allow_promotion_codes=True,
        success_url=success_url,
        cancel_url=cancel_url,
        metadata={"user_uid": user_id, "user_email": email, "target_tier": target_tier}
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'STRIPE_PRICE_|price_1' ca4e3d33 -- numista_backend numista_mobile/lib .github
ca4e3d33:numista_backend/test_tier_gatekeeper.py:12:os.environ["STRIPE_PRICE_HOBBYIST"] = "price_1HobbyistMockID"
ca4e3d33:numista_backend/test_tier_gatekeeper.py:13:os.environ["STRIPE_PRICE_COLLECTOR"] = "price_1CollectorMockID"
ca4e3d33:numista_backend/test_tier_gatekeeper.py:14:os.environ["STRIPE_PRICE_NUMISMATIST"] = "price_1NumismatistMockID"
ca4e3d33:numista_backend/test_tier_gatekeeper.py:15:os.environ["STRIPE_PRICE_SOVEREIGN"] = "price_1SovereignMockID"
ca4e3d33:numista_backend/tier_gatekeeper.py:181:        "pro": os.getenv("STRIPE_PRICE_PRO", "price_1ProMockID"),
ca4e3d33:numista_backend/tier_gatekeeper.py:182:        "numismatist": os.getenv("STRIPE_PRICE_NUMISMATIST", "price_1NumismatistMockID"),
ca4e3d33:numista_backend/tier_gatekeeper.py:183:        "dealer": os.getenv("STRIPE_PRICE_DEALER", "price_1DealerMockID"),
ca4e3d33:numista_backend/tier_gatekeeper.py:184:        "estate": os.getenv("STRIPE_PRICE_ESTATE", "price_1EstateMockID"),
ca4e3d33:numista_backend/tier_gatekeeper.py:185:        "family_estate": os.getenv("STRIPE_PRICE_FAMILY_ESTATE", "price_1FamilyEstateMockID"),
ca4e3d33:numista_backend/tier_gatekeeper.py:186:        "sovereign": os.getenv("STRIPE_PRICE_SOVEREIGN", "price_1SovereignMockID"),
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'create_upgrade_checkout_session' ca4e3d33
ca4e3d33:BETA TEST/Grok Bot/8 OCT 26/RADIO NET/PRELAUNCH_PLAN_NET-706_R6_META-AD_20261101.md:185:     - Ownership check uses both fields that the existing checkout creator writes (lines 57 and 73). `tier_gatekeeper.create_upgrade_checkout_session` also writes both (`client_reference_id=user_id`, `metadata.user_uid`, lines 194/200).
ca4e3d33:BETA TEST/Grok Bot/8 OCT 26/RADIO NET/PRELAUNCH_PLAN_NET-706_R7_META-AD_20261101.md:193:     - Ownership check uses both fields that the existing checkout creator writes (lines 57 and 73). `tier_gatekeeper.create_upgrade_checkout_session` also writes both (`client_reference_id=user_id`, `metadata.user_uid`, lines 194/200).
ca4e3d33:Numismatics Catalog/29 OCT 26/For SAG/US_NUMISMATICS_CATALOG_IMPLEMENTATION_PLAN_V3.2.md:591:- **A.10 Billing:** `payment_routes.py` checkout (~50–73) and webhook (~176–240); `tier_gatekeeper.py` `create_upgrade_checkout_session` (~174–204), `lock_overflow_coins`, `unlock_user_coins`.
ca4e3d33:Numismatics Catalog/29 OCT 26/For SAG/US_NUMISMATICS_CATALOG_IMPLEMENTATION_PLAN_V3.3.md:591:- **A.10 Billing:** `payment_routes.py` checkout (~50–73) and webhook (~176–240); `tier_gatekeeper.py` `create_upgrade_checkout_session` (~174–204), `lock_overflow_coins`, `unlock_user_coins`.
ca4e3d33:Numismatics Catalog/29 OCT 26/US_NUMISMATICS_CATALOG_IMPLEMENTATION_PLAN_V3.2.md:591:- **A.10 Billing:** `payment_routes.py` checkout (~50–73) and webhook (~176–240); `tier_gatekeeper.py` `create_upgrade_checkout_session` (~174–204), `lock_overflow_coins`, `unlock_user_coins`.
ca4e3d33:Numismatics Catalog/29 OCT 26/US_NUMISMATICS_CATALOG_IMPLEMENTATION_PLAN_V3.3.md:591:- **A.10 Billing:** `payment_routes.py` checkout (~50–73) and webhook (~176–240); `tier_gatekeeper.py` `create_upgrade_checkout_session` (~174–204), `lock_overflow_coins`, `unlock_user_coins`.
ca4e3d33:numista_backend/test_tier_gatekeeper.py:157:        url = tier_gatekeeper.create_upgrade_checkout_session(
ca4e3d33:numista_backend/tier_gatekeeper.py:174:def create_upgrade_checkout_session(user_id: str, email: str, target_tier: str, success_url: str, cancel_url: str) -> str:
ca4e3d33:numista_backend/tier_gatekeeper.py:254:            checkout_link = create_upgrade_checkout_session(user_identifier, email, next_tier, success_url, cancel_url)
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_mobile/lib/services/stripe_service.dart | sed -n '1,20p'
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import '../constants.dart';
import 'http_auth_client.dart';

class StripeService {
  static const String _baseUrl = kApiBaseUrl;

  /// Launches Stripe Checkout for Pro ($4.99/mo) or Estate ($29/yr) subscription tiers.
  /// Sends the Firebase Bearer token — the server reads user identity from the token.
  static Future<bool> launchCheckoutSession({
    required String userEmail,
    required String tier,
    http.Client? client,
  }) async {
    try {
      final response = await HttpAuthClient.post(
        Uri.parse('$_baseUrl/api/stripe/create-checkout-session'),
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'launchCheckoutSession' ca4e3d33 -- numista_mobile/lib
ca4e3d33:numista_mobile/lib/services/stripe_service.dart:13:  static Future<bool> launchCheckoutSession({
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'is_lifetime_family_estate' ca4e3d33 -- numista_backend numista_mobile/lib numista_mobile/firestore.rules
ca4e3d33:numista_backend/scripts/set_owner_entitlements.py:7:  is_lifetime_family_estate: true
ca4e3d33:numista_backend/scripts/set_owner_entitlements.py:59:    "is_lifetime_family_estate": True,
ca4e3d33:numista_backend/tests/test_tier_gatekeeper_beta.py:24:    profile = {'is_lifetime_family_estate': True}
ca4e3d33:numista_backend/tier_gatekeeper.py:140:    if user_profile.get("is_lifetime_family_estate") or user_profile.get("is_ai_qc_account"):
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:136:                'is_lifetime_family_estate': True,
ca4e3d33:numista_backend/upgrade_beta_testers_to_estate.py:147:                'is_lifetime_family_estate': True,
ca4e3d33:numista_mobile/firestore.rules:71:    //   sandbox_cleared, is_lifetime_family_estate, is_ai_qc_account, and
ca4e3d33:numista_mobile/firestore.rules:86:      return ['tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate',
ca4e3d33:numista_mobile/lib/screens/estate_planning_screen.dart:170:      final isLife     = data['is_lifetime_family_estate'] == true;
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_backend/routes/subaccount_routes.py | sed -n '46,53p'
def _get_parent_tier(db: firestore.Client, parent_email: str) -> str:
    """Fetch the parent's actual subscription tier from Firestore."""
    doc = db.collection("users").document(parent_email).get()
    if not doc.exists:
        return "free"
    data = doc.to_dict() or {}
    tier = data.get("stripe_tier") or data.get("tier") or "free"
    return str(tier).lower().strip()
[exit 0]
### V5 rules server-only keys (F1)

$ cd /workspace/net816-intake-20261110/repo && git show ca4e3d33:numista_mobile/firestore.rules | sed -n '12,15p;85,104p;333,339p'
    // Returns true if the signed-in user's email or UID matches the {email} path segment.
    function isOwner(email) {
      return request.auth != null && (request.auth.token.email == email || request.auth.uid == email);
    }
    function _serverOnlyKeys() {
      return ['tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate',
              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin'];
    }
    function _noEntitlementChange() {
      return !request.resource.data.diff(resource.data).affectedKeys().hasAny(_serverOnlyKeys());
    }
    function _noEntitlementOnCreate() {
      return !request.resource.data.keys().hasAny(_serverOnlyKeys());
    }

    match /users/{email} {
      allow read: if isOwner(email);
      // Owner may create their own user doc only if entitlement fields are absent.
      allow create: if isOwner(email) && _noEntitlementOnCreate();
      // Owner may update only if they don't touch any entitlement field.
      allow update: if isOwner(email) && _noEntitlementChange();
      // Deletes not allowed from client (would lose all data).
      allow delete: if false;
    }

    // ── Deny everything else ──────────────────────────────────────────────────
    match /{document=**} {
      allow read, write: if false;
    }
  }
}
[exit 0]

$ sed -n '1353p;1498p;1521,1524p;1739,1740p' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md | cut -c1-400
- Denied, table-driven (`test.each` over all 20 RX server-only keys: `tier`, `stripe_tier`, `beta_tester`, `is_lifetime_family_estate`, `is_ai_qc_account`, `is_bot_account`, `sandbox_cleared`, `admin`, `creation_timestamp`, `power_user`, `stripe_customer_id`, `stripe_subscription_id`, `beta_special_until`, `beta_special_purchased`, `locked_pending_upgrade`, `purchase_kind`, `subscription_status`, 
**Status: REQUIRED before go-live (v1.9.2 E1: Eric, 7:57 PM ET 10 Nov, "Definitely fix the 'Free Limits' bug"); not needed for, and not run in, the NET-827 preview.** It closes the pre-existing open risks 14 and 15 (users setting `creation_timestamp` or `power_user` on their own user doc) and adds defence in depth. Go-live (GL-1/LK steps, §9.3) does not proceed until RX is deployed and its post-d
+              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin',
+              'creation_timestamp', 'power_user', 'stripe_customer_id', 'stripe_subscription_id',
+              'beta_special_until', 'beta_special_purchased', 'locked_pending_upgrade', 'purchase_kind',
+              'subscription_status', 'grace_period_until', '_auth_created_ms', '_auth_is_anonymous'];
14. **OPEN RISK (pre-existing; closed for tier resolution in v1.11 fix 9):** the Firestore `creation_timestamp` on the user doc is client-writable. The beta grant no longer reads it (Founding Beta comes only from the Firebase Auth creation time, server plan v1.2 A2-A4, §4.8), so the forgery path that granted `family_estate` (2,500 coins) to anyone who typed a small number is gone. What remains: t
15. **OPEN RISK (pre-existing):** `power_user: true` on the user doc is client-writable and bypasses all limits (`numista_backend/tier_gatekeeper.py:238`, kept by `effective_limit`). Closed by RX, required before go-live (v1.9.2 E1). PV-0 records how many users have it.
[exit 0]
### V6 pinned Stripe SDK 15.2.1 fields (offline source, /tmp/stripesdk)

$ cd /tmp/stripesdk && grep -n -E '^    (allow_promotion_codes|customer_creation|mode|payment_intent_data|subscription_data):' stripe/params/checkout/_session_create_params.py
19:    allow_promotion_codes: NotRequired[bool]
79:    customer_creation: NotRequired[Literal["always", "if_required"]]
249:    mode: NotRequired[Literal["payment", "setup", "subscription"]]
279:    payment_intent_data: NotRequired["SessionCreateParamsPaymentIntentData"]
436:    subscription_data: NotRequired["SessionCreateParamsSubscriptionData"]
479:    allow_promotion_codes: NotRequired[bool]
[exit 0]

$ cd /tmp/stripesdk && grep -n -E '^class SessionCreateParams(PaymentIntentData|SubscriptionData)\(' stripe/params/checkout/_session_create_params.py; sed -n '1072p;2972p' stripe/params/checkout/_session_create_params.py
1057:class SessionCreateParamsPaymentIntentData(TypedDict):
2941:class SessionCreateParamsSubscriptionData(TypedDict):
    metadata: NotRequired["Dict[str, str]|UntypedStripeObject[str]"]
    metadata: NotRequired["Dict[str, str]|UntypedStripeObject[str]"]
[exit 0]

$ cd /tmp/stripesdk && grep -n -E '^    (amount_total|currency|customer|metadata|mode|payment_intent|payment_status):' stripe/checkout/_session.py
2269:    amount_total: Optional[int]
2310:    currency: Optional[str]
2323:    customer: Optional[ExpandableField["Customer"]]
2439:    metadata: Optional[UntypedStripeObject[str]]
2443:    mode: Literal["payment", "setup", "subscription"]
2460:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
2487:    payment_status: Literal["no_payment_required", "paid", "unpaid"]
[exit 0]

$ cd /tmp/stripesdk && grep -n -E '^    (created|status|metadata|customer):' stripe/_subscription.py stripe/_invoice.py; grep -n 'def retrieve(' stripe/_subscription.py | head -1
stripe/_subscription.py:752:    created: int
stripe/_subscription.py:760:    customer: ExpandableField["Customer"]
stripe/_subscription.py:821:    metadata: UntypedStripeObject[str]
stripe/_subscription.py:866:    status: Literal[
stripe/_invoice.py:1375:    created: int
stripe/_invoice.py:1387:    customer: Optional[ExpandableField["Customer"]]
stripe/_invoice.py:1500:    metadata: Optional[UntypedStripeObject[str]]
stripe/_invoice.py:1569:    status: Optional[Literal["draft", "open", "paid", "uncollectible", "void"]]
1561:    def retrieve(
[exit 0]

$ cd /tmp/stripesdk && grep -n -E '^    (refunded|payment_intent|amount_refunded|amount|customer):' stripe/_charge.py; grep -n -E '^    (status|charge|payment_intent):' stripe/_dispute.py
2257:    amount: int
2265:    amount_refunded: int
2306:    customer: Optional[ExpandableField["Customer"]]
2365:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
2394:    refunded: bool
422:    charge: ExpandableField["Charge"]
466:    payment_intent: Optional[ExpandableField["PaymentIntent"]]
475:    status: Literal[
[exit 0]

$ cd /tmp/stripesdk && grep -n -E '"(checkout.session.completed|customer.subscription.updated|customer.subscription.deleted|charge.refunded|charge.dispute.closed)"' stripe/_event.py | head
115:        "charge.dispute.closed",
124:        "charge.refunded",
129:        "checkout.session.completed",
154:        "customer.subscription.deleted",
160:        "customer.subscription.updated",
[exit 0]

```

```bash
#!/bin/bash
# Read-only evidence for NET-827 CORE v1.1. git show on ca4e3d33 + local file hashes + offline SDK source greps.
R=/workspace/net816-intake-20261110/repo; B=ca4e3d33; SDK=/tmp/stripesdk
run(){ echo; echo "\$ $1"; bash -c "$1" 2>&1; echo "[exit $?]"; }
echo "### V1 document hashes"
run "sha256sum /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.0_CODE-WRITING_20261112.md /workspace/net827-core/COS_SCORE_NET827-CORE_v1.0_93_REVISE_20261112.md /workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md"
run "cd $R && git rev-parse $B"
echo "### V2 Argon review M1 and its evidence"
run "grep -n -i -E 'M1|fail.?open|onError|subscription_data|customer' /workspace/argon-verify-20261112/CODE_REVIEW_ARGON-12NOV_VERIFY_dc8ebc5b_20261112.md | head -40"
echo "### V3 Estate gate (A-a)"
run "cd $R && git show $B:numista_mobile/lib/screens/estate_planning_screen.dart | sed -n '128,190p' | cat -n | sed 's/^ *\([0-9]*\)/\1+127/' "
run "cd $R && git grep -n -E 'family_estate|_hasEstateAccess' $B -- numista_mobile/lib"
echo "### V4 checkout and webhook today (A-b, A-c, E-1)"
run "cd $R && git show $B:numista_backend/routes/payment_routes.py | sed -n '44,80p'"
run "cd $R && git show $B:numista_backend/routes/payment_routes.py | sed -n '204,241p'"
run "cd $R && git show $B:numista_backend/tier_gatekeeper.py | sed -n '41,61p;136,157p;174,200p'"
run "cd $R && git grep -n -E 'STRIPE_PRICE_|price_1' $B -- numista_backend numista_mobile/lib .github"
run "cd $R && git grep -n -E 'create_upgrade_checkout_session' $B"
run "cd $R && git show $B:numista_mobile/lib/services/stripe_service.dart | sed -n '1,20p'"
run "cd $R && git grep -n -E 'launchCheckoutSession' $B -- numista_mobile/lib"
run "cd $R && git grep -n -E 'is_lifetime_family_estate' $B -- numista_backend numista_mobile/lib numista_mobile/firestore.rules"
run "cd $R && git show $B:numista_backend/routes/subaccount_routes.py | sed -n '46,53p'"
echo "### V5 rules server-only keys (F1)"
run "cd $R && git show $B:numista_mobile/firestore.rules | sed -n '12,15p;85,104p;333,339p'"
run "sed -n '1353p;1498p;1521,1524p;1739,1740p' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md | cut -c1-400"
echo "### V6 pinned Stripe SDK 15.2.1 fields (offline source, /tmp/stripesdk)"
run "cd $SDK && grep -n -E '^    (allow_promotion_codes|customer_creation|mode|payment_intent_data|subscription_data):' stripe/params/checkout/_session_create_params.py"
run "cd $SDK && grep -n -E '^class SessionCreateParams(PaymentIntentData|SubscriptionData)\(' stripe/params/checkout/_session_create_params.py; sed -n '1072p;2972p' stripe/params/checkout/_session_create_params.py"
run "cd $SDK && grep -n -E '^    (amount_total|currency|customer|metadata|mode|payment_intent|payment_status):' stripe/checkout/_session.py"
run "cd $SDK && grep -n -E '^    (created|status|metadata|customer):' stripe/_subscription.py stripe/_invoice.py; grep -n 'def retrieve(' stripe/_subscription.py | head -1"
run "cd $SDK && grep -n -E '^    (refunded|payment_intent|amount_refunded|amount|customer):' stripe/_charge.py; grep -n -E '^    (status|charge|payment_intent):' stripe/_dispute.py"
run "cd $SDK && grep -n -E '\"(checkout.session.completed|customer.subscription.updated|customer.subscription.deleted|charge.refunded|charge.dispute.closed)\"' stripe/_event.py | head"

```

---

## Appendix C — v1.1 C-1..C-3 / Q6 / Q7 evidence (commands and verbatim output)
Script `/workspace/net827-core/v11/evidence_c.sh`. Read-only: `sha256sum`, `git show` / `git grep` / `git log` / `git merge-base --is-ancestor` in the SA worktree at `d132da60` (and `ca4e3d33`), and `grep`/`sed` over the pinned SDK sources already unpacked offline (`/tmp/stripesdk`, `/tmp/wheels/x`). No Stripe, Firebase, Firestore or gcloud call; the worktree was not modified. Output pasted unedited. Extra anchors read this turn (not in the script): `ca4e3d33:numista_backend/tier_gatekeeper.py:300-322` (per-user daily branch: `:303` ref, `:307` reset, `:311` row, `:313` read, `:318-321` increment) and `ca4e3d33:numista_backend/routes/payment_routes.py` route decorators `:32`, `:82`, `:130`, `:166`; d132da60 `tier_gatekeeper.py:64-72`, `:160-212`, `:244-270`, `tests/test_server_beta_allowance.py:120-200`, `:250-300`.

```
### C0 review hash, tip, parents

$ sha256sum /workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md
826b066cdd46a8661ac66554d576edd61a6ddc5918b316a0fc49f156793a9c5e  /workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git rev-parse HEAD && git log --format='%h %p %s' -3 && git branch --show-current
d132da60cf8feb2edd977a7ac1702af597e3034e
d132da60 0560f94f fix(backend): Free tier 10 coins
0560f94f ca4e3d33 fix(backend): Founding Beta from Firebase Auth creation time, unlimited (server)
ca4e3d33 7c0eec8d chore: auto-backup 2026-11-03 18:00
server-beta/allowance-free10-ca4e3d33
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && for h in c547b7a0 c294fd3c 76ffca1a; do git merge-base --is-ancestor $h d132da60; echo "$h exit=$?"; done
c547b7a0 exit=1
c294fd3c exit=1
76ffca1a exit=1
[exit 0]

$ sed -n '110,114p' /workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md | cut -c1-700
| # | Sev (when wired) | Finding (quoted, tip lines) | Owner / gate |
|---|---|---|---|
| C-1 | Major-if-wired | `check_and_enforce_coin_limit` `:333` and `check_and_increment_daily_usage` `:368` call `user_profile = get_user_profile(user_identifier)` **without `uid_for_auth`**, so date-based Founding Beta resolves to Free. `:409` also uses the single-tier row `TIER_DAILY_ALLOWANCES.get(tier, …)`, not `get_user_allowance(profile)[feature]`. Wired as-is, a Founding member would get a 403 at coin 11 and 3/1 daily. | NET-827 (plan A6/C1, CoS N5 hard gate). Pass the token uid and use `get_user_allowance`. |
| C-2 | Major-if-Stripe-live | Cancel webhook `payment_routes.py:250` `lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])` now locks everything beyond **10** (was 20), even for Founding Beta / lifetime members who cancel. | NET-827 cancellation step 4 (plan C1). Stripe live is OFF and the app doesn't read `locked_pending_upgrade` today. |
| C-3 | Major-if-wired | Bypass keys are client-writable. `numista_mobile/firestore.rules:86-87` `_serverOnlyKeys()` = `['tier','stripe_tier','beta_tester','is_lifetime_family_estate','is_ai_qc_account','is_bot_account','sandbox_cleared','admin']`. It does **not** include `power_user` or `family_group_id`. `:336`/`:371` `if tier == "power_user" or user_profile.get("power_user") is True: return True` lets a user self-bypass both limits. `:377-399`: a user-set `family_group_id` gets the family_estate daily allowance and makes the server `Increment` a counter on **any** `family_groups/{id}` doc. Also a non-transactional read-then-increment race (`:390`/`:411` read, `:395`/`:416` increment), so 
[exit 0]
### C1 get_user_profile without uid; daily allowance row (tip and base)

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tier_gatekeeper.py | grep -n -E 'get_user_profile\(user_identifier\)|allowance = TIER_DAILY_ALLOWANCES.get\(|^def check_and_|^def within_limit|^def get_user_profile|^def get_user_allowance|^def get_user_tier|^def _tier_candidates|BETA_SIGNUP_CUTOFF_MS =|limit = TIER_COIN_LIMITS.get\(tier'
68:def within_limit(tier: str, count: int) -> bool:
69:    limit = TIER_COIN_LIMITS.get(tier, TIER_COIN_LIMITS["free"])
79:BETA_SIGNUP_CUTOFF_MS = 1797310800000
166:def get_user_profile(user_identifier: str, uid_for_auth: Optional[str] = None,
195:    limit = TIER_COIN_LIMITS.get(tier, TIER_COIN_LIMITS["free"])
214:def _tier_candidates(user_profile: dict) -> list:
234:def get_user_tier(user_profile: dict) -> str:
244:def get_user_allowance(user_profile: dict) -> dict:
332:def check_and_enforce_coin_limit(user_identifier: str, success_url: str = "https://numista.ai/#/settings?stripe=success", cancel_url: str = "https://numista.ai/#/settings?stripe=cancel") -> bool:
333:    user_profile = get_user_profile(user_identifier)
340:    limit = TIER_COIN_LIMITS.get(tier, TIER_COIN_LIMITS["free"])
367:def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
368:    user_profile = get_user_profile(user_identifier)
388:        allowance = TIER_DAILY_ALLOWANCES.get("family_estate")
409:    allowance = TIER_DAILY_ALLOWANCES.get(tier, TIER_DAILY_ALLOWANCES["free"])
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show ca4e3d33:numista_backend/tier_gatekeeper.py | grep -n -E 'get_user_profile\(user_identifier\)|allowance = TIER_DAILY_ALLOWANCES.get\(|^def check_and_'
234:def check_and_enforce_coin_limit(user_identifier: str, success_url: str = "https://numista.ai/#/settings?stripe=success", cancel_url: str = "https://numista.ai/#/settings?stripe=cancel") -> bool:
235:    user_profile = get_user_profile(user_identifier)
269:def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
270:    user_profile = get_user_profile(user_identifier)
290:        allowance = TIER_DAILY_ALLOWANCES.get("family_estate")
311:    allowance = TIER_DAILY_ALLOWANCES.get(tier, TIER_DAILY_ALLOWANCES["free"])
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '332,342p;367,377p;401,420p'
def check_and_enforce_coin_limit(user_identifier: str, success_url: str = "https://numista.ai/#/settings?stripe=success", cancel_url: str = "https://numista.ai/#/settings?stripe=cancel") -> bool:
    user_profile = get_user_profile(user_identifier)
    tier = get_user_tier(user_profile)

    if tier == "power_user" or user_profile.get("power_user") is True:
        return True

    coin_count = get_coin_count(user_identifier)
    limit = TIER_COIN_LIMITS.get(tier, TIER_COIN_LIMITS["free"])

    if not within_limit(tier, coin_count):
def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
    user_profile = get_user_profile(user_identifier)
    tier = get_user_tier(user_profile)

    if tier == "power_user" or user_profile.get("power_user") is True:
        return True

    today_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    family_group_id = user_profile.get("family_group_id")

    if family_group_id:
    target_ref = db.collection("users").document(user_identifier)
    last_date = user_profile.get("last_usage_date", "")

    if last_date != today_str:
        target_ref.set({"last_usage_date": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
        user_profile["deepdive_count"] = 0
        user_profile["invoice_scan_count"] = 0

    allowance = TIER_DAILY_ALLOWANCES.get(tier, TIER_DAILY_ALLOWANCES["free"])
    limit = allowance.get(feature_type, 0)
    current_count = user_profile.get(f"{feature_type}_count", 0)

    if limit is not None and current_count >= limit:
        return False

    target_ref.update({
        f"{feature_type}_count": firestore.Increment(1),
        "last_usage_date": today_str
    })
    return True
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '166,187p;234,255p'
def get_user_profile(user_identifier: str, uid_for_auth: Optional[str] = None,
                     sign_in_provider: Optional[str] = None) -> dict:
    """
    Reads the user document from Firestore.
    Checks users/{uid} first. If missing or email-like, checks users/{email} fallback.
    When uid_for_auth is given, adds server-derived Firebase Auth facts (Founding Beta by
    signup date); that lookup raises AuthFactsUnavailable on failure (callers answer 503).
    """
    profile = {}
    try:
        doc_ref = db.collection("users").document(user_identifier)
        doc = doc_ref.get()
        if doc.exists:
            profile = doc.to_dict() or {}
    except Exception as e:
        print(f"[Tier Gatekeeper] Error reading profile for {user_identifier}: {e}")
        profile = {}
    for k in _AUTH_KEYS:          # never trust a stored copy of a server-only key
        profile.pop(k, None)
    if uid_for_auth:
        profile.update(auth_beta_facts(uid_for_auth, sign_in_provider))
    return profile
def get_user_tier(user_profile: dict) -> str:
    """Tier NAME for reports: the candidate with the largest coin allowance; ties go to the
    paid tier (Eric, 11 Nov 2026). Allowance values come from get_user_allowance."""
    best = None
    for candidate in _tier_candidates(user_profile):
        if best is None or _coin_rank(candidate) > _coin_rank(best):
            best = candidate
    return best or "free"


def get_user_allowance(user_profile: dict) -> dict:
    """Item-by-item bigger allowance over every candidate (Eric, 11 Nov 2026 7:08 PM ET):
    coins, deep dives and invoice scans are each compared on their own; None (unlimited)
    beats any number. No candidate -> 'free'."""
    candidates = _tier_candidates(user_profile) or ["free"]
    out = {}
    for item in _ALLOWANCE_ITEMS:
        value = _item_limit(candidates[0], item)
        for candidate in candidates[1:]:
            value = _bigger(value, _item_limit(candidate, item))
        out[item] = value
    return out
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git grep -n -E 'check_and_enforce_coin_limit|check_and_increment_daily_usage' d132da60 -- numista_backend ':!numista_backend/_archive' | grep -v 'def check_and'
d132da60:numista_backend/test_tier_gatekeeper.py:88:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:96:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:100:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:104:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:121:        allowed_deepdive = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:122:        allowed_scan = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "invoice_scan")
d132da60:numista_backend/test_tier_gatekeeper.py:140:        allowed_deepdive = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:179:    def test_check_and_enforce_coin_limit(self, mock_checkout_create):
d132da60:numista_backend/test_tier_gatekeeper.py:190:        allowed = tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/test_tier_gatekeeper.py:199:        allowed = tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/test_tier_gatekeeper.py:205:            tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/tests/test_server_beta_allowance.py:60:    within_limit, check_and_enforce_coin_limit, check_and_increment_daily_usage,
d132da60:numista_backend/tests/test_server_beta_allowance.py:263:        assert check_and_enforce_coin_limit('u1') is True
d132da60:numista_backend/tests/test_server_beta_allowance.py:268:            check_and_enforce_coin_limit('u1')
d132da60:numista_backend/tests/test_server_beta_allowance.py:281:        assert check_and_increment_daily_usage('u1', 'deepdive') is True
[exit 0]
### C2 cancel lock line at both SHAs

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show ca4e3d33:numista_backend/routes/payment_routes.py | grep -n 'lock_overflow_coins(target_id'; git show d132da60:numista_backend/routes/payment_routes.py | grep -n 'lock_overflow_coins(target_id'
238:            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])
250:            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show ca4e3d33:numista_backend/tier_gatekeeper.py | grep -n '"free": 20'; git show d132da60:numista_backend/tier_gatekeeper.py | grep -n '"free": 10'
42:    "free": 20,
44:    "free": 10,                 # Eric: Free 10 coins (1 Nov and 10 Nov 2026)
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/routes/payment_routes.py | sed -n '245,250p'
        elif event_type == "customer.subscription.deleted":
            update_payload["stripe_tier"] = "free"
            update_payload["subscription_status"] = "canceled"
            update_payload["grace_period_until"] = None
            user_doc_ref.set(update_payload, merge=True)
            lock_overflow_coins(target_id, TIER_COIN_LIMITS["free"])
[exit 0]
### C3 server-only keys; family_group_id; read-then-increment

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_mobile/firestore.rules | sed -n '85,88p;277,281p'
    function _serverOnlyKeys() {
      return ['tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate',
              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin'];
    }
    // ── Family Sub-Account Resource Groups (authenticated member access) ──────
    match /family_groups/{familyGroupId} {
      allow read: if request.auth != null;
      allow write: if request.auth != null && request.auth.uid == resource.data.primary_owner_uid;
    }
[exit 0]

$ grep -c 'family_group_id' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md; echo '(0 = absent from the v1.11 20-key list)'
0
(0 = absent from the v1.11 20-key list)
[exit 0]

$ sed -n '1521,1524p' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md
+              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin',
+              'creation_timestamp', 'power_user', 'stripe_customer_id', 'stripe_subscription_id',
+              'beta_special_until', 'beta_special_purchased', 'locked_pending_upgrade', 'purchase_kind',
+              'subscription_status', 'grace_period_until', '_auth_created_ms', '_auth_is_anonymous'];
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git grep -n 'family_group' d132da60 -- numista_backend numista_mobile/lib numista_mobile/firestore.rules ':!numista_backend/_archive'
d132da60:numista_backend/firestore.rules:226:    match /family_groups/{familyGroupId} {
d132da60:numista_backend/tier_gatekeeper.py:375:    family_group_id = user_profile.get("family_group_id")
d132da60:numista_backend/tier_gatekeeper.py:377:    if family_group_id:
d132da60:numista_backend/tier_gatekeeper.py:378:        target_ref = db.collection("family_groups").document(family_group_id)
d132da60:numista_mobile/firestore.rules:278:    match /family_groups/{familyGroupId} {
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '375,399p'
    family_group_id = user_profile.get("family_group_id")

    if family_group_id:
        target_ref = db.collection("family_groups").document(family_group_id)
        target_doc = target_ref.get()
        data = target_doc.to_dict() or {} if target_doc.exists else {}

        last_date = data.get("last_reset_utc", "")
        if last_date != today_str:
            target_ref.set({"last_reset_utc": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
            data["deepdive_count"] = 0
            data["invoice_scan_count"] = 0

        allowance = TIER_DAILY_ALLOWANCES.get("family_estate")
        limit = allowance.get(feature_type, 1500)
        current_count = data.get(f"{feature_type}_count", 0)

        if current_count >= limit:
            return False

        target_ref.update({
            f"{feature_type}_count": firestore.Increment(1),
            "last_reset_utc": today_str
        })
        return True
[exit 0]

$ grep -n '^MAX_ATTEMPTS' /tmp/wheels/x/google_cloud_firestore-2.26.0-py3-none-any.whl/google/cloud/firestore_v1/base_transaction.py; grep -n -E 'exceptions.Aborted|for attempt in range\(transaction._max_attempts\)' /tmp/wheels/x/google_cloud_firestore-2.26.0-py3-none-any.whl/google/cloud/firestore_v1/transaction.py; grep -n -E '^    def get\(|        transaction=None,' /tmp/wheels/x/google_cloud_firestore-2.26.0-py3-none-any.whl/google/cloud/firestore_v1/document.py | head -4
44:MAX_ATTEMPTS = 5
306:            (exceptions.Aborted) if not transaction._read_only else ()
311:            for attempt in range(transaction._max_attempts):
364:    def get(
367:        transaction=None,
[exit 0]
### Q6 SA rows affected by family_estate None; Gold vs family_estate dailies

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tests/test_server_beta_allowance.py | sed -n '186,195p'
def test_P8_lifetime_combinations():
    p = {'is_lifetime_family_estate': True, 'stripe_tier': 'sovereign'}
    assert T(p) == 'sovereign'
    assert A(p) == {'coins': None, 'deepdive': 5000, 'invoice_scan': 2500}
    p = {'is_lifetime_family_estate': True, **B}
    assert T(p) == 'founding_beta'
    assert A(p) == FB
    p = {'is_lifetime_family_estate': True}
    assert T(p) == 'family_estate'
    assert A(p) == {'coins': 2500, 'deepdive': 1500, 'invoice_scan': 750}
[exit 0]

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '43,65p'
TIER_COIN_LIMITS = {
    "free": 10,                 # Eric: Free 10 coins (1 Nov and 10 Nov 2026)
    "pro": 100,
    "numismatist": 250,
    "dealer": 500,
    "estate": 1000,
    "family_estate": 2500,
    "founding_beta": None,       # unlimited (JSON-safe), NET-827 §4.5 convention (v1.10 L475 "estate": None); Eric 11 Nov 2026
    "sovereign": None,
    "power_user": None,
}

TIER_DAILY_ALLOWANCES = {
    "free": {"deepdive": 3, "invoice_scan": 1},
    "pro": {"deepdive": 25, "invoice_scan": 15},
    "numismatist": {"deepdive": 50, "invoice_scan": 30},
    "dealer": {"deepdive": 100, "invoice_scan": 50},
    "estate": {"deepdive": 500, "invoice_scan": 250},
    "family_estate": {"deepdive": 1500, "invoice_scan": 750},
    "founding_beta": {"deepdive": 1500, "invoice_scan": 750},   # Eric, 11 Nov 2026 7:08 PM ET
    "sovereign": {"deepdive": 5000, "invoice_scan": 2500},
    "power_user": {"deepdive": None, "invoice_scan": None}
}
[exit 0]
### Q7 portal route and deep-link params

$ cd /workspace/server-beta/wt-allowance-free10-ca4e3d33 && git show d132da60:numista_backend/routes/payment_routes.py | grep -n '@router'
34:@router.post("/create-checkout-session")
84:@router.post("/create-customer-portal")
132:@router.get("/subscription-status")
178:@router.post("/webhook")
[exit 0]

$ grep -n -E '^    flow_data|^    subscription_cancel|flow_data.type=subscription_cancel' /tmp/stripesdk/stripe/params/billing_portal/_session_create_params.py
25:    flow_data: NotRequired["SessionCreateParamsFlowData"]
98:    subscription_cancel: NotRequired[
102:    Configuration when `flow_data.type=subscription_cancel`.
[exit 0]

```

```bash
#!/bin/bash
# Read-only evidence for the v1.1 C-1..C-3 / Q6 / Q7 fold. git show/grep/rev-parse only; offline SDK source greps.
W=/workspace/server-beta/wt-allowance-free10-ca4e3d33; T=d132da60; B=ca4e3d33; SDK=/tmp/stripesdk; FS=/tmp/wheels/x/google_cloud_firestore-2.26.0-py3-none-any.whl/google/cloud/firestore_v1
run(){ echo; echo "\$ $1"; bash -c "$1" 2>&1; echo "[exit $?]"; }
echo "### C0 review hash, tip, parents"
run "sha256sum /workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md"
run "cd $W && git rev-parse HEAD && git log --format='%h %p %s' -3 && git branch --show-current"
run "cd $W && for h in c547b7a0 c294fd3c 76ffca1a; do git merge-base --is-ancestor \$h $T; echo \"\$h exit=\$?\"; done"
run "sed -n '110,114p' /workspace/server-beta/CODE_REVIEW_SERVER-BETA-ALLOWANCE-FREE10_v1.2_d132da60_20261112.md | cut -c1-700"
echo "### C1 get_user_profile without uid; daily allowance row (tip and base)"
run "cd $W && git show $T:numista_backend/tier_gatekeeper.py | grep -n -E 'get_user_profile\(user_identifier\)|allowance = TIER_DAILY_ALLOWANCES.get\(|^def check_and_|^def within_limit|^def get_user_profile|^def get_user_allowance|^def get_user_tier|^def _tier_candidates|BETA_SIGNUP_CUTOFF_MS =|limit = TIER_COIN_LIMITS.get\(tier'"
run "cd $W && git show $B:numista_backend/tier_gatekeeper.py | grep -n -E 'get_user_profile\(user_identifier\)|allowance = TIER_DAILY_ALLOWANCES.get\(|^def check_and_'"
run "cd $W && git show $T:numista_backend/tier_gatekeeper.py | sed -n '332,342p;367,377p;401,420p'"
run "cd $W && git show $T:numista_backend/tier_gatekeeper.py | sed -n '166,187p;234,255p'"
run "cd $W && git grep -n -E 'check_and_enforce_coin_limit|check_and_increment_daily_usage' $T -- numista_backend ':!numista_backend/_archive' | grep -v 'def check_and'"
echo "### C2 cancel lock line at both SHAs"
run "cd $W && git show $B:numista_backend/routes/payment_routes.py | grep -n 'lock_overflow_coins(target_id'; git show $T:numista_backend/routes/payment_routes.py | grep -n 'lock_overflow_coins(target_id'"
run "cd $W && git show $B:numista_backend/tier_gatekeeper.py | grep -n '\"free\": 20'; git show $T:numista_backend/tier_gatekeeper.py | grep -n '\"free\": 10'"
run "cd $W && git show $T:numista_backend/routes/payment_routes.py | sed -n '245,250p'"
echo "### C3 server-only keys; family_group_id; read-then-increment"
run "cd $W && git show $T:numista_mobile/firestore.rules | sed -n '85,88p;277,281p'"
run "grep -c 'family_group_id' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md; echo '(0 = absent from the v1.11 20-key list)'"
run "sed -n '1521,1524p' /workspace/net827-claude/claude-try10/returned/PLAN_NET-827_FAILFIX-B1B5_STRIPE-CHECKOUT-PREVIEW_v1.11_CLAUDE_20261111.md"
run "cd $W && git grep -n 'family_group' $T -- numista_backend numista_mobile/lib numista_mobile/firestore.rules ':!numista_backend/_archive'"
run "cd $W && git show $T:numista_backend/tier_gatekeeper.py | sed -n '375,399p'"
run "grep -n '^MAX_ATTEMPTS' $FS/base_transaction.py; grep -n -E 'exceptions.Aborted|for attempt in range\(transaction._max_attempts\)' $FS/transaction.py; grep -n -E '^    def get\(|        transaction=None,' $FS/document.py | head -4"
echo "### Q6 SA rows affected by family_estate None; Gold vs family_estate dailies"
run "cd $W && git show $T:numista_backend/tests/test_server_beta_allowance.py | sed -n '186,195p'"
run "cd $W && git show $T:numista_backend/tier_gatekeeper.py | sed -n '43,65p'"
echo "### Q7 portal route and deep-link params"
run "cd $W && git show $T:numista_backend/routes/payment_routes.py | grep -n '@router'"
run "grep -n -E '^    flow_data|^    subscription_cancel|flow_data.type=subscription_cancel' $SDK/stripe/params/billing_portal/_session_create_params.py"

```

## Appendix E — v1.1.1 errata evidence (commands and verbatim output)
Script `/workspace/net827-core/v111/evidence_e.sh`. Read-only: `sha256sum`, `git rev-parse` / `git show` / `git grep` in `/workspace/net816-intake-20261110/repo` at `ca4e3d33` and `d132da60` (the box worktree was not touched), `sed`/`awk`/`grep` over the P1 plan and the pinned google-api-core 2.30.2 source in the existing local venv. No Stripe, Firebase, Firestore or gcloud call; no file outside `/workspace/net827-core/` was written. A grep that finds nothing exits 1. Output pasted unedited.

**Result summary (file:line):**
- **E1 (BC-1):** the three field names are the real ones. At d132da60: `tier_gatekeeper.py:402` reads `last_usage_date`; `:405` writes `last_usage_date`, `deepdive_count`, `invoice_scan_count`; `:406-407` set them in memory; `:411` reads and `:417` increments `f"{feature_type}_count"` (`feature_type` ∈ `deepdive`, `invoice_scan`, `:367`, `:410`); `:418` writes `last_usage_date`; `routes/payment_routes.py:169-170` report `deepdive_count` / `invoice_scan_count`. At ca4e3d33 the same statements are `tier_gatekeeper.py:304`, `:307-309`, `:313`, `:319-320` and `payment_routes.py:159-160`. `numista_mobile/lib`, `numista_mobile/firestore.rules` and `numista_backend/firestore.rules`: 0 files at both SHAs. `_serverOnlyKeys` at d132da60 `firestore.rules:85-88` has none of the three.
- **E2 (BC-2):** `is_lifetime_family_estate` in `payment_routes.py` at d132da60: 0 (exit 1); `user_email` is lower-cased at `:50`.
- **E3 (BC-3):** the exact T89 source, `git show d132da60:numista_backend/tier_gatekeeper.py` lines 367-420 (54 lines, 0 CR), SHA-256 `a81cf759deabd049c44390170c5820c8beaca5de0b00bb7dda0a5311efd12e44`.
- **E4 (O4):** `check_and_*` callers at d132da60: defs `tier_gatekeeper.py:332`, `:367`; legacy `test_tier_gatekeeper.py`; SA tests; production callers: none (exit 1). `GoogleAPIError` at `exceptions.py:63`, google-api-core 2.30.2.
- **E5 (O3):** P1 `4530e3f6…2133` L524-530 is `def relock_after_revoke(… customer_ids: Optional[Iterable[str]], …)`; L168 passes `customer_ids=[charge.customer]`.
- **E6 (O7):** `upgrade_beta_testers_to_estate.py:134,145,156,168` write `'stripe_tier': 'family_estate'`, each next to `'beta_tester': True` (`:137`, `:148`, `:159`, `:170`).

### E-OUT evidence_e.sh output
```
### E0 inputs and tips
$ sha256sum /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1_CODE-WRITING_20261112.md /workspace/net827-core/COS_SCORE_NET827-CORE_v1.1_96_PASS_20261112.md /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
58a50e1ad8f55ee35b3d0e50570f2182c8c230c91fc716dbbfa894a2c6d5a2c1  /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1_CODE-WRITING_20261112.md
344a418b4112819699b661944f69046e4928acbc519aa2fc23d6de0cfd0b3616  /workspace/net827-core/COS_SCORE_NET827-CORE_v1.1_96_PASS_20261112.md
4530e3f687d9b6974e29ac3ac630362de9b1f177a4f8f86877dc6c33ad7e2133  /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git rev-parse ca4e3d33 d132da60
ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307
d132da60cf8feb2edd977a7ac1702af597e3034e
[exit 0]

### E1 BC-1 daily-usage counter field names (backend writers/readers; no app writer; not in rules)
$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'deepdive_count|invoice_scan_count|last_usage_date|feature_type\}_count' ca4e3d33 -- numista_backend/tier_gatekeeper.py numista_backend/routes/payment_routes.py
ca4e3d33:numista_backend/routes/payment_routes.py:159:            "deepdive_count": profile.get("deepdive_count", 0),
ca4e3d33:numista_backend/routes/payment_routes.py:160:            "invoice_scan_count": profile.get("invoice_scan_count", 0),
ca4e3d33:numista_backend/tier_gatekeeper.py:286:            target_ref.set({"last_reset_utc": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
ca4e3d33:numista_backend/tier_gatekeeper.py:287:            data["deepdive_count"] = 0
ca4e3d33:numista_backend/tier_gatekeeper.py:288:            data["invoice_scan_count"] = 0
ca4e3d33:numista_backend/tier_gatekeeper.py:292:        current_count = data.get(f"{feature_type}_count", 0)
ca4e3d33:numista_backend/tier_gatekeeper.py:298:            f"{feature_type}_count": firestore.Increment(1),
ca4e3d33:numista_backend/tier_gatekeeper.py:304:    last_date = user_profile.get("last_usage_date", "")
ca4e3d33:numista_backend/tier_gatekeeper.py:307:        target_ref.set({"last_usage_date": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
ca4e3d33:numista_backend/tier_gatekeeper.py:308:        user_profile["deepdive_count"] = 0
ca4e3d33:numista_backend/tier_gatekeeper.py:309:        user_profile["invoice_scan_count"] = 0
ca4e3d33:numista_backend/tier_gatekeeper.py:313:    current_count = user_profile.get(f"{feature_type}_count", 0)
ca4e3d33:numista_backend/tier_gatekeeper.py:319:        f"{feature_type}_count": firestore.Increment(1),
ca4e3d33:numista_backend/tier_gatekeeper.py:320:        "last_usage_date": today_str
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'deepdive_count|invoice_scan_count|last_usage_date|feature_type\}_count' d132da60 -- numista_backend/tier_gatekeeper.py numista_backend/routes/payment_routes.py
d132da60:numista_backend/routes/payment_routes.py:169:            "deepdive_count": profile.get("deepdive_count", 0),
d132da60:numista_backend/routes/payment_routes.py:170:            "invoice_scan_count": profile.get("invoice_scan_count", 0),
d132da60:numista_backend/tier_gatekeeper.py:384:            target_ref.set({"last_reset_utc": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
d132da60:numista_backend/tier_gatekeeper.py:385:            data["deepdive_count"] = 0
d132da60:numista_backend/tier_gatekeeper.py:386:            data["invoice_scan_count"] = 0
d132da60:numista_backend/tier_gatekeeper.py:390:        current_count = data.get(f"{feature_type}_count", 0)
d132da60:numista_backend/tier_gatekeeper.py:396:            f"{feature_type}_count": firestore.Increment(1),
d132da60:numista_backend/tier_gatekeeper.py:402:    last_date = user_profile.get("last_usage_date", "")
d132da60:numista_backend/tier_gatekeeper.py:405:        target_ref.set({"last_usage_date": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
d132da60:numista_backend/tier_gatekeeper.py:406:        user_profile["deepdive_count"] = 0
d132da60:numista_backend/tier_gatekeeper.py:407:        user_profile["invoice_scan_count"] = 0
d132da60:numista_backend/tier_gatekeeper.py:411:    current_count = user_profile.get(f"{feature_type}_count", 0)
d132da60:numista_backend/tier_gatekeeper.py:417:        f"{feature_type}_count": firestore.Increment(1),
d132da60:numista_backend/tier_gatekeeper.py:418:        "last_usage_date": today_str
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'feature_type' d132da60 -- numista_backend/tier_gatekeeper.py
d132da60:numista_backend/tier_gatekeeper.py:367:def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
d132da60:numista_backend/tier_gatekeeper.py:389:        limit = allowance.get(feature_type, 1500)
d132da60:numista_backend/tier_gatekeeper.py:390:        current_count = data.get(f"{feature_type}_count", 0)
d132da60:numista_backend/tier_gatekeeper.py:396:            f"{feature_type}_count": firestore.Increment(1),
d132da60:numista_backend/tier_gatekeeper.py:410:    limit = allowance.get(feature_type, 0)
d132da60:numista_backend/tier_gatekeeper.py:411:    current_count = user_profile.get(f"{feature_type}_count", 0)
d132da60:numista_backend/tier_gatekeeper.py:417:        f"{feature_type}_count": firestore.Increment(1),
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && for B in ca4e3d33 d132da60; do echo "$B: $(git grep -c -E 'deepdive_count|invoice_scan_count|last_usage_date' $B -- numista_mobile/lib numista_mobile/firestore.rules numista_backend/firestore.rules | wc -l) files"; done
ca4e3d33: 0 files
d132da60: 0 files
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show d132da60:numista_mobile/firestore.rules | sed -n '85,88p'
    function _serverOnlyKeys() {
      return ['tier', 'stripe_tier', 'beta_tester', 'is_lifetime_family_estate',
              'is_ai_qc_account', 'is_bot_account', 'sandbox_cleared', 'admin'];
    }
[exit 0]

### E2 BC-2 lifetime key in payment_routes.py today (must stay 0)
$ cd /workspace/net816-intake-20261110/repo && git grep -c 'is_lifetime_family_estate' d132da60 -- numista_backend/routes/payment_routes.py
[exit 1]

$ cd /workspace/net816-intake-20261110/repo && git grep -n 'user_email = ' d132da60 -- numista_backend/routes/payment_routes.py
d132da60:numista_backend/routes/payment_routes.py:50:        user_email = (_user.get("email") or "").strip().lower()
d132da60:numista_backend/routes/payment_routes.py:98:    user_email = (current_user.get("email") or "").strip().lower()
[exit 0]

### E3 BC-3 verbatim source for T89: git show d132da60:numista_backend/tier_gatekeeper.py lines 367-420
$ cd /workspace/net816-intake-20261110/repo && git show d132da60:numista_backend/tier_gatekeeper.py | awk 'NR>=367 && NR<=420 {printf "%d:%s\n", NR, $0}'
367:def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
368:    user_profile = get_user_profile(user_identifier)
369:    tier = get_user_tier(user_profile)
370:
371:    if tier == "power_user" or user_profile.get("power_user") is True:
372:        return True
373:
374:    today_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")
375:    family_group_id = user_profile.get("family_group_id")
376:
377:    if family_group_id:
378:        target_ref = db.collection("family_groups").document(family_group_id)
379:        target_doc = target_ref.get()
380:        data = target_doc.to_dict() or {} if target_doc.exists else {}
381:
382:        last_date = data.get("last_reset_utc", "")
383:        if last_date != today_str:
384:            target_ref.set({"last_reset_utc": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
385:            data["deepdive_count"] = 0
386:            data["invoice_scan_count"] = 0
387:
388:        allowance = TIER_DAILY_ALLOWANCES.get("family_estate")
389:        limit = allowance.get(feature_type, 1500)
390:        current_count = data.get(f"{feature_type}_count", 0)
391:
392:        if current_count >= limit:
393:            return False
394:
395:        target_ref.update({
396:            f"{feature_type}_count": firestore.Increment(1),
397:            "last_reset_utc": today_str
398:        })
399:        return True
400:
401:    target_ref = db.collection("users").document(user_identifier)
402:    last_date = user_profile.get("last_usage_date", "")
403:
404:    if last_date != today_str:
405:        target_ref.set({"last_usage_date": today_str, "deepdive_count": 0, "invoice_scan_count": 0}, merge=True)
406:        user_profile["deepdive_count"] = 0
407:        user_profile["invoice_scan_count"] = 0
408:
409:    allowance = TIER_DAILY_ALLOWANCES.get(tier, TIER_DAILY_ALLOWANCES["free"])
410:    limit = allowance.get(feature_type, 0)
411:    current_count = user_profile.get(f"{feature_type}_count", 0)
412:
413:    if limit is not None and current_count >= limit:
414:        return False
415:
416:    target_ref.update({
417:        f"{feature_type}_count": firestore.Increment(1),
418:        "last_usage_date": today_str
419:    })
420:    return True
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '367,420p' | sha256sum
a81cf759deabd049c44390170c5820c8beaca5de0b00bb7dda0a5311efd12e44  -
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '367,420p' | grep -c $'\r'
0
[exit 1]

### E4 O4 callers of check_and_* (production callers = none)
$ cd /workspace/net816-intake-20261110/repo && git grep -n -E 'check_and_(enforce_coin_limit|increment_daily_usage)' d132da60 -- numista_backend ':!numista_backend/_archive' ':!numista_backend/_legacy_quarantine'
d132da60:numista_backend/test_tier_gatekeeper.py:88:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:96:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:100:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:104:        allowed = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:121:        allowed_deepdive = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:122:        allowed_scan = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "invoice_scan")
d132da60:numista_backend/test_tier_gatekeeper.py:140:        allowed_deepdive = tier_gatekeeper.check_and_increment_daily_usage(self.test_email, "deepdive")
d132da60:numista_backend/test_tier_gatekeeper.py:179:    def test_check_and_enforce_coin_limit(self, mock_checkout_create):
d132da60:numista_backend/test_tier_gatekeeper.py:190:        allowed = tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/test_tier_gatekeeper.py:199:        allowed = tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/test_tier_gatekeeper.py:205:            tier_gatekeeper.check_and_enforce_coin_limit(self.test_email)
d132da60:numista_backend/tests/test_server_beta_allowance.py:60:    within_limit, check_and_enforce_coin_limit, check_and_increment_daily_usage,
d132da60:numista_backend/tests/test_server_beta_allowance.py:263:        assert check_and_enforce_coin_limit('u1') is True
d132da60:numista_backend/tests/test_server_beta_allowance.py:268:            check_and_enforce_coin_limit('u1')
d132da60:numista_backend/tests/test_server_beta_allowance.py:281:        assert check_and_increment_daily_usage('u1', 'deepdive') is True
d132da60:numista_backend/tier_gatekeeper.py:332:def check_and_enforce_coin_limit(user_identifier: str, success_url: str = "https://numista.ai/#/settings?stripe=success", cancel_url: str = "https://numista.ai/#/settings?stripe=cancel") -> bool:
d132da60:numista_backend/tier_gatekeeper.py:367:def check_and_increment_daily_usage(user_identifier: str, feature_type: str) -> bool:
[exit 0]

$ cd /workspace/net816-intake-20261110/repo && git grep -l -E 'check_and_(enforce_coin_limit|increment_daily_usage)\(' d132da60 -- numista_backend ':!numista_backend/tier_gatekeeper.py' ':!numista_backend/test_tier_gatekeeper.py' ':!numista_backend/tests' ':!numista_backend/_archive' ':!numista_backend/_legacy_quarantine'
[exit 1]

$ grep -n -E '^class (GoogleAPIError|RetryError|GoogleAPICallError|Aborted|ServiceUnavailable)\b' /workspace/server-beta/venv-allowance-ca4e3d33/lib/python3.11/site-packages/google/api_core/exceptions.py; grep -n '^Version' \/workspace/server-beta/venv-allowance-ca4e3d33/lib/python3.11/site-packages/google_api_core-*.dist-info/METADATA
63:class GoogleAPIError(Exception):
75:class RetryError(GoogleAPIError):
110:class GoogleAPICallError(GoogleAPIError, metaclass=_GoogleAPICallErrorMeta):
341:class Aborted(Conflict):
424:class ServiceUnavailable(ServerError):
3:Version: 2.30.2
[exit 0]

### E5 O3 P1 relock_after_revoke signature (L524-530) and the loose L168 cite
$ awk 'NR>=524 && NR<=530 {printf "L%d:%s\n", NR, $0}' /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
L524:def relock_after_revoke(
L525:    db,
L526:    handler_uid: Optional[str],
L527:    revoked_owner_keys: Iterable[str],
L528:    customer_ids: Optional[Iterable[str]],
L529:    now: float,
L530:) -> Dict[str, Any]:
[exit 0]

$ awk 'NR==168 {printf "L%d:%s\n", NR, substr($0,1,260)}' /workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
L168:    - `kind == "beta"` and `granted`: set `entitlements/{uid}.beta_special_until` to `now` (ends the Beta Special unlimited period), keep `beta_special_purchased = True`, **do not touch `stripe_tier`**; then run `relock_after_revoke(db, handler_uid=uid, revoke
[exit 0]

### E6 O7 Aug backfill writes stripe_tier family_estate
$ cd /workspace/net816-intake-20261110/repo && git grep -n -E "'(stripe_tier|tier|beta_tester)'" d132da60 -- numista_backend/upgrade_beta_testers_to_estate.py
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:134:                'stripe_tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:135:                'tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:137:                'beta_tester': True,
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:145:                'stripe_tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:146:                'tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:148:                'beta_tester': True,
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:156:                'stripe_tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:157:                'tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:159:                'beta_tester': True,
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:168:                'stripe_tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:169:                'tier': 'family_estate',
d132da60:numista_backend/upgrade_beta_testers_to_estate.py:170:                'beta_tester': True,
[exit 0]

```

### E-SCRIPT evidence_e.sh
```bash
#!/bin/bash
# Read-only evidence for NET-827 CORE v1.1.1 errata. git show/grep/rev-parse only, sha256sum, sed, grep. No writes to any repo.
R=/workspace/net816-intake-20261110/repo
P1=/workspace/net827-split/p1-argon/returned/PLAN_NET-827-P1_CANCEL-REFUND-RELOCK_v1.0_ARGON_20261112.md
AC=/workspace/server-beta/venv-allowance-ca4e3d33/lib/python3.11/site-packages/google/api_core/exceptions.py
run(){ echo "\$ $1"; bash -c "$1"; echo "[exit $?]"; echo; }
echo "### E0 inputs and tips"
run "sha256sum /workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1_CODE-WRITING_20261112.md /workspace/net827-core/COS_SCORE_NET827-CORE_v1.1_96_PASS_20261112.md $P1"
run "cd $R && git rev-parse ca4e3d33 d132da60"
echo "### E1 BC-1 daily-usage counter field names (backend writers/readers; no app writer; not in rules)"
run "cd $R && git grep -n -E 'deepdive_count|invoice_scan_count|last_usage_date|feature_type\}_count' ca4e3d33 -- numista_backend/tier_gatekeeper.py numista_backend/routes/payment_routes.py"
run "cd $R && git grep -n -E 'deepdive_count|invoice_scan_count|last_usage_date|feature_type\}_count' d132da60 -- numista_backend/tier_gatekeeper.py numista_backend/routes/payment_routes.py"
run "cd $R && git grep -n -E 'feature_type' d132da60 -- numista_backend/tier_gatekeeper.py"
run "cd $R && for B in ca4e3d33 d132da60; do echo \"\$B: \$(git grep -c -E 'deepdive_count|invoice_scan_count|last_usage_date' \$B -- numista_mobile/lib numista_mobile/firestore.rules numista_backend/firestore.rules | wc -l) files\"; done"
run "cd $R && git show d132da60:numista_mobile/firestore.rules | sed -n '85,88p'"
echo "### E2 BC-2 lifetime key in payment_routes.py today (must stay 0)"
run "cd $R && git grep -c 'is_lifetime_family_estate' d132da60 -- numista_backend/routes/payment_routes.py"
run "cd $R && git grep -n 'user_email = ' d132da60 -- numista_backend/routes/payment_routes.py"
echo "### E3 BC-3 verbatim source for T89: git show d132da60:numista_backend/tier_gatekeeper.py lines 367-420"
run "cd $R && git show d132da60:numista_backend/tier_gatekeeper.py | awk 'NR>=367 && NR<=420 {printf \"%d:%s\n\", NR, \$0}'"
run "cd $R && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '367,420p' | sha256sum"
run "cd $R && git show d132da60:numista_backend/tier_gatekeeper.py | sed -n '367,420p' | grep -c \$'\r'"
echo "### E4 O4 callers of check_and_* (production callers = none)"
run "cd $R && git grep -n -E 'check_and_(enforce_coin_limit|increment_daily_usage)' d132da60 -- numista_backend ':!numista_backend/_archive' ':!numista_backend/_legacy_quarantine'"
run "cd $R && git grep -l -E 'check_and_(enforce_coin_limit|increment_daily_usage)\(' d132da60 -- numista_backend ':!numista_backend/tier_gatekeeper.py' ':!numista_backend/test_tier_gatekeeper.py' ':!numista_backend/tests' ':!numista_backend/_archive' ':!numista_backend/_legacy_quarantine'"
run "grep -n -E '^class (GoogleAPIError|RetryError|GoogleAPICallError|Aborted|ServiceUnavailable)\b' $AC; grep -n '^Version' \/workspace/server-beta/venv-allowance-ca4e3d33/lib/python3.11/site-packages/google_api_core-*.dist-info/METADATA"
echo "### E5 O3 P1 relock_after_revoke signature (L524-530) and the loose L168 cite"
run "awk 'NR>=524 && NR<=530 {printf \"L%d:%s\n\", NR, \$0}' $P1"
run "awk 'NR==168 {printf \"L%d:%s\n\", NR, substr(\$0,1,260)}' $P1"
echo "### E6 O7 Aug backfill writes stripe_tier family_estate"
run "cd $R && git grep -n -E \"'(stripe_tier|tier|beta_tester)'\" d132da60 -- numista_backend/upgrade_beta_testers_to_estate.py"
```
<<<END ARTIFACT id=A1>>>


## A2 — CoS score v1.1.3 — 100/100 PASS (supplement; CoS only, NOT SAG; not binding)

<<<BEGIN ARTIFACT id=A2 sha256=fddff94059911b7c9906638f2c0a5800ec17bcc3b51385e517bd4f9aaba1e90c bytes=13389 lines=81 path=/workspace/net827-core/COS_SCORE_NET827-CORE_v1.1.3_100_PASS_20261115.md>>>
# CoS SCORE: NET-827 CORE (webhook / entitlement) v1.1.3 errata, diff-only re-check, Code Writing, 15 Nov 2026

**Score: 100/100. Verdict: PASS** (95 needed; no CRITICAL or MAJOR). Same attempt as v1.1 / v1.1.1 / v1.1.2 (Attempt 2 of 10, writer try 2 of 4). L5 is byte-identical to v1.1.2; errata are not a new attempt.

This is a CoS gate score of the v1.1.3 SHA. **A score authorizes nothing.** Building still needs Eric's own typed, scoped YES, after SAG 95+ on this same SHA (B3).

- v1.1.3 plan: `/workspace/net827-core/PLAN_NET827-CORE-WEBHOOK-ENTITLEMENT_v1.1.3_CODE-WRITING_20261115.md`
  SHA-256 `1dc3dfb00028194b56e5f508bdb52290a90e9b6578cd8ac837b8148fd9cacfa5`, **verified**. 334,673 B, 3,349 lines.
- v1.1.2 plan: SHA-256 `2eb8bec6b1c20ca29ee5eb20ca468dcda223e552869b7182c70c6ed999a13162`, **verified**. 321,640 B, 3,283 lines.
- Diff `/workspace/net827-core/DIFF_v1.1.2_to_v1.1.3.patch`: SHA-256 `3d83d815242764304c107f75e09a0850e3a36c6412752a5f1cfcd8a4701c022d`, **verified**. 24,587 B, 8 hunks (128 lines). After stripping only the unified-diff path prefix and timestamps, the patch body equals a fresh `diff -u` of the two plans. I applied the provided patch to a scratch copy of v1.1.2 (`/tmp`); the output SHA is `1dc3dfb0…cfa5`, byte-exact against v1.1.3.
- Code Reviewer MF-1 review `/workspace/net827-core/CODE_REVIEW_NET827-CORE_C1C2_64a7f110_20261115.md`: SHA-256 `3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559`, verified and read in full (MUST-FIX, 1 Major, 0 Blocker).
- Code: worktree `/workspace/net827-core/wt-core-d132da60`, branch `net827-core/v1.1.1-d132da60`, HEAD `64a7f11089b2670e870f87c5279beeea094ba857`, clean (0 porcelain lines). Base `ca4e3d33` is an ancestor. Holds `c547b7a0`, `c294fd3c`, `76ffca1a` and `a3d7dca2` are not ancestors of HEAD (all four `merge-base --is-ancestor` exit 1).
- Method: read-only `git show` / `git diff` / `git grep` (names-only, no `.env` or key files, no `GOOGLE_APPLICATION_CREDENTIALS`) / `merge-base` / `rev-parse`, `sha256sum`, `patch` on a /tmp copy, `diff`, and line-range reads of the cited sources. The full diff and every changed section were read. Unchanged sections were confirmed by `SequenceMatcher` (only the eight hunks below differ) plus exact-text checks of the MF-1 bodies. No edits to any repo or plan. No commits, pushes, builds, app tests, Stripe, Firebase, Firestore or gcloud. Flutter and Dart are not installed on this box (`command -v flutter` / `command -v dart` both empty), matching the plan's honest red-first note. No credentials read.
- Reviewer: Chief of Staff (CoS), Sun 15 Nov 2026, about 9:50 AM ET.

## 1. Hunk → E-table → finding map (scope check)

| Hunk (v1.1.3 lines) | E rows | Finding |
|---|---|---|
| L1 title | E-0 | header |
| L81–97 v1.1.3 block and E-table | E-0, E-CoS, E-scope, E-gate, E-allow, E-tests, E-commit, E-g1, E-mf1 | Estate decision, MF-1 accepted, G1 restated |
| L181 §2 IN item 6 | E-scope | C2-ESTATE is IN |
| L188 §2 OUT Dart bullet | E-scope | DART-ESTATE-GATE no longer sibling-only |
| L1063 §9.4 C2-ESTATE commit | E-commit | after C2-MF1, before C3 |
| L1070–1116 new §9.5 | E-gate, E-allow, E-tests | Dart gate, allowlist, T-ESTATE-1..8, sibling citations |
| L1301 §15 DART-ESTATE-GATE row | E-gate, E-scope | folded into C2-ESTATE; still a go-live STOP if the commit is missing from the deploy |
| L1387 §16 A-a row | E-gate / A-a | folded into C2-ESTATE |

Every hunk maps to a CoS item. **No out-of-scope edits.** Net +66 lines (3,283 → 3,349). The "left unchanged" claim holds: L5, §5.6 step 7, §6.2 rule 2, the T21b row, the §9.4 C2-MF1 bullet, and the v1.1.2 E-e / E-e2 / E-e3 / E-e4 / E-e-ev rows are byte-identical to v1.1.2. The frozen v1.1.2 G5 note (L79) is still present as historical text and is superseded by the new block immediately below it; that is expected for errata-on-prior-plan and is not a defect.

## 2. Closure table

| Item | Status | Verified against |
|---|---|---|
| **MF-1 still closed** | **CLOSED** (unchanged, accepted) | §6.2 rule 2, T21b, §5.6 step 7, and the §9.4 C2-MF1 bullet are byte-identical to v1.1.2. E-mf1 correctly says the MF-1 text is not rewritten. The account-level `entitlements/{uid}` guard, skip of every rule-1a doc plus matching sweep hits, `guard_skipped=True`, and `review_reasons` containing `revoke_skip_other_sub` all remain. C2-ESTATE is Dart-only and is slotted after C2-MF1 and before C3, so it does not widen or rewrite C1/C2/C3. |
| **Estate paid path: $500 Lifetime only** | **CLOSED** | §9.5: access is true only for `is_lifetime_family_estate == true` or an exact staff-allowlist hit. `hasEstateAccess` does not take `stripe_tier`, `beta_tester`, `is_ai_qc_account`, or an email domain. Screen grant path drops `:142-144` and `:146-148`. T-ESTATE-5 grants Lifetime even if `stripe_tier` is `"pro"` or `"estate"`. Extra assert: `family_estate` without the flag is denied. |
| **Copper / Silver / Platinum / Gold denied** | **CLOSED** | T-ESTATE-1..4. Citations at 64a7f110 (identical at ca4e3d33; `git diff` empty) match: Copper `:144` `_subscriptionTier == 'pro'`; Gold `:143` `'estate'`; Silver (`numismatist`) and Platinum (`dealer`) are not in today's getter, and the new tests still require they stay denied. My `git show 64a7f110:numista_mobile/lib/screens/estate_planning_screen.dart` lines 141–148 confirm all four clauses (plus `_isAiQc`, `_isBetaTester`, and the domain match). |
| **No `@numista.ai` domain match** | **CLOSED** | `:148` `_uid.endsWith('@numista.ai')` is dropped. T-ESTATE-7 denies `someone@numista.ai` even with `stripe_tier: "estate"` or `beta_tester: true`. `isEstateStaff` is exact membership only — never `endsWith`. Plan correctly forbids reuse of `AuthService.isAdmin` (`auth_service.dart:43`, confirmed: `jseaman1204@gmail.com` or `endsWith('@numista.ai')`, plus cached claim `:54-55`). Names-only grep at 64a7f110: the only Dart `endsWith('@numista.ai')` hits are this screen `:148` and `auth_service.dart:43`. No `estate_staff` (or similar) key exists. |
| **Fail closed** | **CLOSED** | Closes the fail-open at `:181-182` (confirmed: `onError` sets `_subscriptionTier = 'family_estate'`). New `onError` / timeout / null-or-missing profile path sets `_subscriptionTier = 'free'`, lifetime / AI-QC / beta flags false, `_tierLoaded = true`, plus a retry affordance. Empty Auth email `:158-161` already fail-closes; that is kept. T-ESTATE-8 forbids writing `'family_estate'` on error. The only other `_hasEstateAccess` use is the screen's lock / TabBarView branch at `:205`. |
| **T-ESTATE red-first honesty** | **CLOSED** | Plan states Flutter/Dart are not on the box, the tests were not run, and no throwaway Flutter run was started. I confirmed both commands are empty. The inspection calls for T-ESTATE-1, 4, 6, 7, and 8 (error path) would fail today, and 2, 3, and 5 would already pass unless another clause hits, all match the cited lines. Worktree left clean. |
| **C2-ESTATE slot** | **CLOSED** | After C2-MF1 and before C3. Dart-only (helper `numista_mobile/lib/services/estate_access.dart`, edits to `estate_planning_screen.dart`, tests in `numista_mobile/test/estate_access_test.dart` plus a required widget test for `onError` / timeout). Does not touch `payment_routes.py` or `tier_gatekeeper.py`. Already-landed C1/C2 are not rewritten. Justification is sound: MF-1 lands first; the Estate rule must not wait for C3; C3 does not depend on the Dart helper. |
| **G1 unchanged** | **CLOSED** (still a deploy gate, not in this commit) | E-g1 restates per-tier Price IDs plus a webhook price-ID-to-tier check as a deploy gate. Not implemented in C2-ESTATE. |

**Product decisions carried forward and not disturbed:** Lifetime one-time $500 (mode=payment, never expires, revoked only on full refund or lost dispute, sub cancel never drops Estate); guests sign in; non-US never blocked; no push, deploy, Stripe or main; holds stay in force.

## 3. Staff allowlist — required errata, not a defect

The CoS decision under t2734u is that the allowlist is **`eric@numista.ai` only**. The plan leaves membership as an open Eric decision and says the constant "can start empty until Eric names the staff accounts" (E-allow, §9.5). That is incomplete relative to the decision, but it is fail-closed (an empty list grants no staff access) and invents no client-writable field and no rules change. **It is a required errata line, not a scored defect.**

**Required errata (non-scoring):** `kEstateStaffAllowlist` is `eric@numista.ai` only. It does not start empty, and membership is not an open decision. Tests still inject their own set and must not depend on the production name. A later move to a custom claim or a server-only config doc would still need its own decision, and a config doc that denies client reads (or a new users-doc key) still needs Eric's own rules YES (GL-RX). `firestore.rules:85-87` (`_serverOnlyKeys` includes `admin`) and `:181-184` (`config/{document=**}` is readable by any signed-in client except docs that carry `cert_id`; writes are denied) were confirmed at 64a7f110 in `numista_mobile/firestore.rules`. `routes/deps.py:88-95` confirms the email allowlist was intentionally removed.

This errata can be closed in Eric's typed YES (recommended line in §6) without a v1.1.4, or in a one-line plan touch if one is filed before SAG.

## 4. Unchanged siblings — defer as named follow-ups

These are real product mismatches, already cited, and **not material for this Dart-gate plan**. They stay named follow-ups. They must still close before go-live.

| Sibling | What I confirmed at 64a7f110 | Judgment |
|---|---|---|
| `subaccount_routes.py:46-53` and `:74-85` (SUBACCOUNT-TIER-READER, §15 / R11) | `_get_parent_tier` returns `stripe_tier or tier or "free"` and does not read `is_lifetime_family_estate`. `create_subaccount` caps `free` at 1 and `pro` at 5, and treats every other tier as unlimited. | Fine to defer. Until this sibling ships, a Lifetime-only holder still looks like `free` (1-sub cap), and Gold / Silver / Platinum still look unlimited. The sibling must use the same predicate as §9.5 (lifetime flag or staff allowlist, never Gold, never a domain match). The current §15 row only mentions the lifetime-as-free side; the Gold/Silver/Platinum-unlimited side is already spelled out in §9.5 and should travel with that sibling. |
| `family_settings_screen.dart:122-125` | `userTier == 'estate'` is labeled "Unlimited Sub-Accounts (Estate Tier)". That is Gold, not the $500 Lifetime purchase. | Fine to defer, bundled with the same sibling in §9.5. It is a label, not the Estate screen gate. The follow-up should stop showing Gold as Estate and should use the same predicate. It does not need its own new go-live row if SUBACCOUNT-TIER-READER is written to include it. |

## 5. New findings

None material. Two unscored observations:

- **OBS-1 (builder test surface).** `hasEstateAccess` is a two-flag helper and does not take `stripe_tier`. T-ESTATE-1..4 and the extra "family_estate / AI-QC / beta alone are denied" asserts are only meaningful if they also exercise the screen getter (or a wrapper that still receives those profile fields), not only the two-flag helper. Otherwise a leftover `:142-148` grant could slip past a helper-only suite. The plan already requires dropping those lines and keeps a widget test for T-ESTATE-8. Builder instruction: wire 1–4, 7, and the extra asserts through a path that can still see the old clauses. No re-issue.
- **OBS-2 (clerical).** The unchanged DART-ENTITLEMENT §15 row still says `_hasEstateAccess` (`:141-148`) is "reviewed for `pro` vs Silver/Platinum (O1)" as part of a Dart sibling. C2-ESTATE now does that tightening. Harmless overlap. Timeout duration for the new fail-closed path is unspecified; any small finite window is fine.

Deductions: none → **100**.

## 6. Build conditions (carried; Estate YES line updated)

1. SAG scores **this SHA** `1dc3dfb0…cfa5` (B3). CoS 95+ is met on it. **Full-plan SAG is still needed.** The last filed SAG pass in this workspace is v1.1.1 (`73d55380…c229`) at 98. I found no SAG (or filed CoS score) for v1.1.2, so this SHA also carries the unscored MF-1 errata as well as C2-ESTATE. A v1.1.3-diff-only SAG would not cover MF-1.
2. Building needs Eric's own typed, scoped YES naming this SHA, after SAG 95+. Base is `ca4e3d33` via `d132da60`, branch `net827-core/v1.1.1-d132da60` from `64a7f110`. Never `a3d7dca2`. Never `c547b7a0`. Held commits `c294fd3c` and `76ffca1a` stay out.
3. Suggested Eric build YES (v1.1.2 line, updated; the last clause closes the allowlist errata):

   `YES build NET-827 v1.1.3 1dc3dfb0 commits C2-MF1, C2-ESTATE, C3, C4 on net827-core/v1.1.1-d132da60 from 64a7f110, tests only, no push, deploy, Stripe or main, staff allowlist eric@numista.ai only`

4. Go-live STOPs stay as listed in §15, including GL-RX (24 keys) with its own RX YES; GL-4 (P1 on the same branch); GL-503-CALLERS; **DART-ESTATE-GATE** (now built in C2-ESTATE, still a STOP if that commit is not in the deploy); DART-LIFETIME-NOTICE; STRIPE-PRICE-LIFETIME (Eric's Stripe YES); CONFIG-LIFETIME-PRICE; TIER-KEY-AUDIT; GL-SANDBOX; G1 per-tier Price IDs; and SUBACCOUNT-TIER-READER (including the Gold-as-Estate family-settings label).
5. Holds 41b8bd5f and 74611e05 stay in force. Main stays 9f04550a. No push or deploy. No Stripe live keys.
<<<END ARTIFACT id=A2>>>


## A3 — Code Reviewer MF-1 review of C1+C2 at 64a7f110 — MUST-FIX, 1 Major (supplement; not under review)

<<<BEGIN ARTIFACT id=A3 sha256=3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559 bytes=10406 lines=75 path=/workspace/net827-core/CODE_REVIEW_NET827-CORE_C1C2_64a7f110_20261115.md>>>
# CODE REVIEW: NET-827 CORE, C1 + C2 delta (d132da60..64a7f110), 15 Nov 2026

**Verdict: MUST-FIX. 1 Major, 0 Blocker.**

C1 and C2 follow the plan closely, and the money paths are mostly right. Signature checks, idempotency, uid-only identity,
the $500 one-time Lifetime purchase, refunds and disputes, fail-closed defaults and C-2 all pass. One defect would let a
paying Gold customer lose Estate access in the app. I reproduced it in a scratch copy. The fix is small and can go into
the v1.1.2 errata that C3 already needs.

## Must-Fix

| # | Severity | File:line | Issue | Fix |
|---|---|---|---|---|
| MF-1 | Major | `numista_backend/tier_gatekeeper.py:790-800` (guard in `revoke_paid_tier`), reached from `routes/payment_routes.py:569` | The "other subscription" guard looks up `entitlements/{D}` using each target doc's own id. But entitlements are keyed by uid only, so the email doc `users/{email}` never has an entitlements doc and is never protected. Example: a user has Copper (sub_1/cus_1) and then buys Gold through a second checkout (sub_2/cus_2). Checkout create has no "already subscribed" refusal, and Stripe makes a new customer for each session that uses `customer_email`. When sub_1 is later canceled, the uid doc is correctly skipped, but the email doc is nulled (`stripe_tier None`, `canceled`). The event still ends `done` with no review flag. That email doc is the one the app's Estate screen (`estate_planning_screen.dart:131,162-169`) and `subaccount_routes` read, so a paying Gold customer loses Estate and subaccount access. Later `invoice.paid` events for sub_2 don't fix it, because the merged profile still shows `estate` from the uid doc and re-affirm never runs. Repro (scratch copy `/tmp/cr827`, worktree untouched): after the cancel, uid doc = `estate`, email doc = `None`, event `done`. | Apply the guard per account, not per doc. When `uid` is valid, read `entitlements/{uid}` once. If its `stripe_subscription_id` is set and differs from `revoked_subscription_id`, skip **every** rule-1a target for that uid (uid, email_lc, raw email), plus any sweep hit whose id is one of those emails. Set `guard_skipped=True`, and add a `review_reasons` entry on the event. Add a test (T21b): uid doc + email doc, `entitlements.stripe_subscription_id=sub_2`, cancel sub_1 → neither doc changes. This differs from plan §6.2 rule 2 as written, so put it in errata v1.1.2 alongside the C3 fixture errata. |

## Inputs verified
- sha256: plan `73d55380…c229` ✔; build record `711ecc54…bec5` (12,444 B) ✔; diff `09a56c4e…d9bb` (125,567 B) ✔. `git diff d132da60..64a7f110` gives the same sha and size, so the patch file is the branch.
- Branch `net827-core/v1.1.1-d132da60`, HEAD `64a7f11089b2…` ✔. Two commits, cbf62aae then 64a7f110. Working tree is clean.
- Holds: `c547b7a0`, `c294fd3c` and `76ffca1a` all exist as commit objects, and `merge-base --is-ancestor` exits 1 for each, so none is an ancestor ✔.

## 1. Plan conformance and files
- 4 files changed, all allowed by plan §2: `tier_gatekeeper.py`, `routes/payment_routes.py`, new `tests/test_net827_core.py`, and `tests/test_server_beta_allowance.py`. The SA edits are exactly P1, P8, P9 and R12, as §9.3 allows. **No extra file.** Firestore rules, Dart, main and deploy config are untouched.
- `load_entitlement_profile`, `enforce_entitlement`, `_validate_relock_uid`, `effective_limit` and `to_epoch` are byte-identical to the plan §6.3 bodies (checked by script).
- At this tip, checkout create (`payment_routes.py:44-92`) is still the base code, because it belongs to C3. It sets no `purchase_kind`, so every subscription session it makes fails closed in the new webhook (`purchase_kind_unsupported`). Nothing can grant from this tip. That is the safe direction.

## 2. Money, access and data writes
| Check | Result |
|---|---|
| Webhook signature | ✔ Unchanged: prod with no secret → 400, bad signature → 400. `event.to_dict()` sits inside the verified try block (`:679-683`). |
| Idempotency on event id | ✔ `evt_` id is required, with no uuid fallback (`:694-696`). A transactional claim/lease on `stripe_events/{id}` (`:702-712`) gives done → skip and active lease → 500. The legacy `processed_at` docs are skipped. |
| uid resolution, no email keying | ✔ Grant uses `client_reference_id`/`metadata.user_uid` only, refuses `@` uids, and has no email fallback (`:431-433`). Later events use the `stripe_customers` map, then metadata, then None (`:267-276`). The `users/{email}` dual-write follows plan §4A.4: email comes from the token or Auth and is never the identity. MF-1 is the exception. |
| Tier from price ID | ✗ **Not in C1/C2, by plan.** The webhook takes the tier from server-set `metadata.target_tier`, checked against `PURCHASABLE_TIERS`/`PURCHASE_MODE` (so sovereign, power_user and founding_beta can't be bought). The paid price isn't cross-checked for subscriptions. See go-live gate G1. |
| Cancel/delete revokes, but spares Founding Beta and Lifetime | ✔ `stripe_tier` is nulled on uid and email docs plus the customer sweep. It never writes `beta_tester`, `tier`, `power_user` or the lifetime flag. The `:238` lock-to-Free line is gone (C-2 closed; T20/T71/T85/T86). Coin re-lock waits for P1 (`_relock_hook` is a no-op that under-locks). |
| Estate $500 one-time | ✔ Requires `mode=payment`, `paid`, `amount_total==50000`, `usd` and a `pi_`. All writes go through `grant_lifetime_purchase` in one transaction. No subscription event touches the flag (T72). Refunds are refused after a revoke (T73). Duplicate purchases go to review, with no auto-refund. |
| Refunds and disputes | ✔ A full refund revokes through the ledger. A partial refund changes nothing. With no ledger row it only flags. Dispute created → review flag. Dispute lost → revoke. Lifetime goes to `revoke_lifetime_purchase` and only clears flags the purchase created. |
| Fail-closed defaults | ✔ No tier default (the old `'pro'` default is gone). Unpaid or no-payment sessions are refused. Guests are refused. Auth and Firestore errors → retry/500. Coin count raises instead of returning 0. |
| Client-writable entitlement fields | ✔ for the new collections: `entitlements`, `stripe_payments`, `stripe_customers`, `locked_coins` and `stripe_events` all fall under deny-all (`numista_mobile/firestore.rules:335`). `power_user` and `family_group_id` are still client-writable on users docs: C-3 is open and goes to GL-RX. T55 documents it. |
| C-1 | **Open.** It is in C4, not built. |
| C-2 | **Closed** in C2. |
| C-3 | **Open.** Rules RX plus the C4 counter work. |

## 3. Tests
- Targeted run at tip, offline (`unshare -rn`, no GOOGLE_APPLICATION_CREDENTIALS): `test_net827_core.py` + `test_server_beta_allowance.py` → **155 passed** (102 + 53). There was no full-suite re-run (cost hold).
- The tests aren't mocked into meaninglessness:
  - Events are real `stripe.Event` StripeObjects, so a stray `.get` would fail.
  - The Firestore fake is versioned and transactional. It raises if a read follows a write and retries on `Aborted`.
  - Auth is faked per uid, and the Stripe-call spies fail loudly on any unexpected call.
- Gap: T21 covers only the uid doc, which is how MF-1 got through.
- The 4 failures are base failures:
  - The same 4 test IDs are in `pytest_baseline_d132da60.log` and `pytest_C2.log`, and neither test file is touched by the range.
  - Spot-run at tip: the three `test_v8_18_15e_regression` tests fail with "async def functions are not natively supported", because pytest-asyncio isn't in the venv. `test_load_local_catalog` fails with `assert 0 > 0` at `:41`, an empty local catalog. Both are environmental and the same at base.

## 4. Record §10 interpretations
All 10 are accepted.
- (1) The handler calls `_relock_hook` after `revoke_lifetime_purchase`. This is equivalent to the plan.
- (2) The Q7 overlap write happens outside the helper and outside a transaction. It's audit-only, harmless and doesn't touch the T72 gate.
- (3) The extra `event_type` kwarg is fine.
- (4) Passing `_fresh_email` to cancel and refund follows F3, which overrides the §5.6 sketch.
- (5), (6) and (7) are fine. (6) is the safe default.
- (8) and (9) are fine.
- (10) The test-only narrowing still asserts no customer sweep.

## Go-live gates (not gating this delta; must close before any deploy)
- **G1, pricing:** at tip, checkout create still charges $4.99/mo for any tier, or $29/yr for estate and family_estate. C3 as planned keeps 499/2900 for subscriptions. Don't deploy C1-C4 until the checkout-create sibling uses per-tier server-side Stripe Price IDs. Recommendation: the webhook (or `decide_grant`) should also check that the session's price ID maps to `target_tier`, so a wrong price can never grant a higher tier.
- **G2:** C-1 (C4). **G3:** C-3 / GL-RX (`power_user`, `family_group_id` and daily counters are client-writable). **G4:** P1 re-lock is not built, so cancel never locks overflow coins yet.
- **G5:** Dart Estate gate. `estate_planning_screen.dart` `onError` still sets `family_estate`, so it fails open (A-a, Dart sibling). Separately, `_hasEstateAccess` also grants access for `pro` (Copper) and any `@numista.ai` email. Eric should confirm Copper is meant to get Estate.

## Non-gating notes
- N1: `invoice.paid` with no subscription id still writes ledger rows with `kind:"subscription"`. If `invoice_creation` were ever turned on for the Lifetime checkout, this would overwrite the lifetime ledger row, and a later refund would not clear the lifetime flag. Keep invoice_creation off, or return `done` early when the `sub_` id is missing.
- N2: `_fresh_email` raises if the Firebase user was deleted, so that user's cancel or refund retries until Stripe gives up, and the email doc keeps `stripe_tier`. Someone who later signs up with the same email would get that tier. This follows plan F3. Suggested fix: on UserNotFound, fall back to `entitlements.email`.
- N3, non-US buyers: there's no country logic anywhere (T49/T77). With Adaptive Pricing on the pinned API version, the session's `currency`/`amount_total` stay in USD (local amounts are in `presentment_details`), so the $500 check still works. Don't add `currency_options` to the Lifetime Price.

Laptop copy: **pending** (EDS_Laptop offline). No push, deploy, worktree edit or live-service call was made. The scratch repro lives only in `/tmp/cr827`.

Code Reviewer
<<<END ARTIFACT id=A3>>>


## A4 — Change summary v1.1.1 → v1.1.3, including that there was no SAG on v1.1.2 (supplement; not under review)

<<<BEGIN ARTIFACT id=A4 sha256=83acda0ef2caf566e46db20d04bf7abcabb46ab4ac985a1e6533cee83ee0720f bytes=11261 lines=82 path=/workspace/net827-core/CHANGE_SUMMARY_NET827-CORE_v1.1.1_to_v1.1.3_20261115.md>>>
# CHANGE SUMMARY — NET-827 CORE webhook / entitlement plan, v1.1.1 → v1.1.3

Prepared 2026-11-15 (America/New_York) for the v1.1.3 full-plan SAG packet. This is a documentation-only summary of already-written errata. It is not a new plan, not a score, and it authorizes no build, deploy, merge, live keys, Stripe, or other execution.

## Why this is a full-plan review, not a diff-only review

The last filed SAG pass in this line is **v1.1.1**, plan SHA-256 `73d55380277a5328b3acde22280a37fd9c6421586a32549fd998c1832723c229` (308,497 B, 3,224 lines), **98/100 PASS** (Eric's own paste in the CoS chat, message t2767u, 12 Nov 2026, 12:10 PM ET). CoS also scored that same v1.1.1 SHA **100/100 PASS** (`ed4acda059aa4bd6930995abb7a9c402591b8ccbd20753964fda7115460498bc`).

**There was no SAG on v1.1.2.** No SAG review, and no filed CoS score, was found for v1.1.2 (plan SHA-256 `2eb8bec6b1c20ca29ee5eb20ca468dcda223e552869b7182c70c6ed999a13162`, 321,640 B, 3,283 lines). v1.1.2 is the errata that accepted and wrote the Code Reviewer MUST-FIX **MF-1** (account-level revoke guard). Because that SHA was never independently reviewed, the v1.1.3 SHA under review also carries the unscored MF-1 errata as well as the new C2-ESTATE work. A v1.1.3-diff-only SAG would not cover MF-1. Review the whole v1.1.3 plan (A1).

v1.1.3 and v1.1.2 are errata on the same attempt as v1.1 / v1.1.1 (Attempt 2 of 10, writer try 2 of 4). L5 is byte-identical from v1.1.2 to v1.1.3. Errata are not a new attempt.

## Artifact SHAs in this chain (verified when this summary was written)

| Item | SHA-256 | Size | Lines |
|---|---|---|---|
| Plan v1.1.1 (last SAG'd SHA; 98 PASS) | `73d55380277a5328b3acde22280a37fd9c6421586a32549fd998c1832723c229` | 308,497 B | 3,224 |
| Plan v1.1.2 (no SAG) | `2eb8bec6b1c20ca29ee5eb20ca468dcda223e552869b7182c70c6ed999a13162` | 321,640 B | 3,283 |
| Plan v1.1.3 (A1, under review) | `1dc3dfb00028194b56e5f508bdb52290a90e9b6578cd8ac837b8148fd9cacfa5` | 334,673 B | 3,349 |
| Unified diff v1.1.1 → v1.1.2 | `49c7780c18b02be2db6b3e8659664b525d4566db1f7594e966b83a5b72d0a350` | 22,502 B | 125 |
| Unified diff v1.1.2 → v1.1.3 (8 hunks) | `3d83d815242764304c107f75e09a0850e3a36c6412752a5f1cfcd8a4701c022d` | 24,587 B | 128 |
| Code Reviewer MF-1 review (A3) | `3f0da99689276531bf3c0aa2a2d50e59c45a4e829b06231f33b93346df347559` | 10,406 B | 75 |
| CoS score v1.1.3, 100/100 PASS (A2) | `fddff94059911b7c9906638f2c0a5800ec17bcc3b51385e517bd4f9aaba1e90c` | 13,389 B | 81 |
| CoS score v1.1.1, 100/100 PASS (prior) | `ed4acda059aa4bd6930995abb7a9c402591b8ccbd20753964fda7115460498bc` | 8,873 B | 74 |
| v1.1.1 build record (C3-stop context) | `711ecc5416c8bbf625ad3b53e33fa64d578899fabf9f6ce4d294b1046470bec5` | 12,444 B | — |

Worktree context recorded in A2/A3 (not re-opened here): branch `net827-core/v1.1.1-d132da60`, HEAD `64a7f11089b2670e870f87c5279beeea094ba857`, base `ca4e3d33` is an ancestor. Holds `c547b7a0`, `c294fd3c`, `76ffca1a` and `a3d7dca2` are not ancestors of HEAD. The plans are plan-only; the worktree was left clean at `64a7f110`.

## Part 1 — v1.1.1 → v1.1.2 (no SAG)

v1.1.2 is errata only on v1.1.1. Net +59 lines (3,224 → 3,283). Every line not named in the v1.1.2 E-table is byte-identical to v1.1.1. It was written after the C3 stop in the v1.1.1 build record and after Code Reviewer MUST-FIX MF-1 (A3: 1 Major, 0 Blocker).

### C3 fixture / R7 (so C3 can land later)

- **E-a.** The Server Allowance `fake_db` fixture must also patch `routes.payment_routes.db`, not only `tier_gatekeeper.db`. Applied in C3 with the §7 own lookup, not by rewriting already-landed C1.
- **E-b.** R7 (`test_R7_loader_raises_503`) injects the fault on the new §7 helper `_own_status`, not on `get_user_profile`. Still expects 503. Applied in C3 because the patch target must exist.
- **E-ev.** Evidence: throwaway runs showed the unchanged fixture failing 7 of 53 SA tests; a dual-patch fixture passed 53; a throwaway R7 proof passed 503 from `_own_status`. Worktree left at `64a7f110`, clean.

### MF-1 (Code Reviewer MUST-FIX, Major) — must be reviewed in this full-plan pass

The defect: the "other subscription" guard in `revoke_paid_tier` looked up `entitlements/{D}` using each target doc's own id. Entitlements are keyed by uid only, so the email doc `users/{email}` was never protected. After a Copper-then-Gold overlap, cancel of the first subscription could null the email doc that the Estate screen and subaccount routes read, leaving a paying Gold customer without Estate / subaccount access. The event still ended `done` with no review flag. Reproduced by Code Reviewer in a scratch copy; worktree untouched. Red-first T21b against `64a7f110` confirmed the email doc was nulled while existing T21 (uid-only) still passed.

v1.1.2 plan changes (accepted unchanged in v1.1.3; E-mf1):

- **E-e / §6.2 rule 2.** The guard runs once per account, not per doc. When `uid` is valid, read `entitlements/{uid}` once. If it holds a non-empty `stripe_subscription_id` that is not the subscription being revoked, skip every rule-1a doc of that uid (`users/{uid}`, `users/{email_lc}`, `users/{raw}`) and any rule-1c sweep hit whose id is one of those emails; log `revoke_skip_other_sub`; set `guard_skipped=True`.
- **E-e2.** New test **T21b**: uid doc + email doc present; `entitlements/{uid}.stripe_subscription_id="sub_2"`; cancel / revoke sub_1 → neither doc changes; event `done` with `review_required` and `review_reasons` containing `revoke_skip_other_sub`. Red-first against `64a7f110`.
- **E-e3 / §5.6 step 7.** If `res.guard_skipped`, set `review_required=True` and append `revoke_skip_other_sub` to `review_reasons` (same on full-refund / lost-dispute paths that call `revoke_paid_tier`).
- **E-e4.** New follow-up commit **C2-MF1** on `64a7f110`, before C3: the rule-2 guard, the §5.6 review flag, and T21b (unit + webhook). Already-landed C1/C2 are not rewritten.

Non-gating notes recorded in v1.1.2 and not fixed there: **G1** (per-tier Stripe Price IDs remain a deploy gate); **C-3 / GL-RX** (client-writable `power_user`, `family_group_id`, and the daily counters); **G5 / Dart Estate gate** (fail-open `onError`, and `_hasEstateAccess` also granting Copper / Gold / `@numista.ai`). The Dart Estate items are what v1.1.3 addresses. G1 and GL-RX stay deploy / go-live gates.

## Part 2 — v1.1.2 → v1.1.3 (C2-ESTATE)

v1.1.3 is errata only on v1.1.2. Net +66 lines (3,283 → 3,349). Eight hunks. Every line not named in the v1.1.3 E-table is byte-identical to v1.1.2, including L5, §5.6 step 7, §6.2 rule 2, the T21b row, the §9.4 C2-MF1 bullet, and the v1.1.2 E-e / E-e2 / E-e3 / E-e4 / E-e-ev rows. MF-1 text is not rewritten; CoS accepts the approach (E-mf1). Flutter and Dart are not installed on the box; the new T-ESTATE tests were not run; the plan states that honestly.

Written per a CoS decision in the scope Eric delegated (t2734u):

- In the app, Estate access goes only to accounts that bought the $500 Lifetime Family Estate (`is_lifetime_family_estate == true`) or an exact hit on the staff allowlist.
- Copper (`pro`), Silver (`numismatist`), Platinum (`dealer`) and Gold (`estate`) do not get Estate.
- `@numista.ai` staff may keep it only via an explicit staff allowlist, never a domain match. Do not reuse `AuthService.isAdmin` (that helper is still a domain match).
- The Dart Estate gate must fail closed on error, timeout, null or missing profile, or unknown state. Today's fail-open (`estate_planning_screen.dart` `onError` sets `_subscriptionTier = 'family_estate'`) is closed.
- Domain match, Gold, Copper, beta and AI-QC no longer grant.

Plan changes:

- **E-scope.** **C2-ESTATE** is IN this piece: new helper `numista_mobile/lib/services/estate_access.dart` (`hasEstateAccess`, exact staff allowlist), edits to `estate_planning_screen.dart`, and tests in `numista_mobile/test/estate_access_test.dart` plus a required widget test for the error / timeout path. `refreshEntitlement`, DART-LIFETIME-NOTICE and the `stripe_service.dart:11` comment stay OUT. C2-ESTATE is Dart-only and does not touch `payment_routes.py` or `tier_gatekeeper.py`.
- **E-commit.** C2-ESTATE is slotted after C2-MF1 and before C3.
- **E-tests.** Red-first tests T-ESTATE-1..8: Copper, Silver, Platinum and Gold denied; $500 Lifetime granted (even if `stripe_tier` is `"pro"` or `"estate"`); staff allowlist hit granted; an `@numista.ai` email not on the allowlist denied even with `stripe_tier: "estate"` or `beta_tester: true`; error, timeout or null profile denied; writing `'family_estate'` on error is forbidden. Extra assert: `family_estate` without the lifetime flag is denied.
- **E-g1.** G1 per-tier Price IDs, plus a webhook check that the price ID matches the tier, remain a deploy gate. Not implemented in C2-ESTATE.
- **E-allow (plan text).** The plan leaves allowlist membership as an open Eric decision and says the constant "can start empty until Eric names the staff accounts." No existing Estate staff field is invented; no client-writable users-doc key; no rules YES for a code constant of exact lower-cased emails and/or Firebase uids, injected in tests.

Named follow-ups, not in C2-ESTATE: SUBACCOUNT-TIER-READER (server family-subaccount limit still reads `stripe_tier or tier` and treats anything other than `free`/`pro` as unlimited, so a Lifetime-only holder can look like Free, and Gold / Silver / Platinum can look unlimited); the family-settings label that still calls Gold "Estate." C-3 / GL-RX is unchanged.

## Required errata (non-scoring; close in Eric's YES)

The CoS decision under t2734u is that the staff allowlist is **`eric@numista.ai` only**. The v1.1.3 plan leaves membership as an open decision and says the constant can start empty. That is incomplete relative to the decision, but it is fail-closed (an empty list grants no staff access) and invents no client-writable field and no rules change. **It is a required errata line, not a scored defect.** It does not start empty, and membership is not an open decision. Tests still inject their own set and must not depend on the production name. A later move to a custom claim or a server-only config doc would still need its own decision, and a config doc that denies client reads (or a new users-doc key) still needs Eric's own rules YES (GL-RX).

This errata is to be stated in Eric's typed YES. CoS's recommended build-YES clause (A2; a SAG pass still authorizes no build) includes: `staff allowlist eric@numista.ai only`.

## What did not change in this chain (still binding)

Lifetime Family Estate remains a one-time $500 purchase (`mode=payment`), never expires, and is revoked only on a full refund or a lost dispute. Cancelling a subscription never drops Estate. After a Lifetime purchase the existing subscription stays active; never auto-cancel or auto-refund. Guests must sign in before buying. Non-US buyers are not blocked. No push to `main` (`9f04550a`). Holds `41b8bd5f` and `74611e05` stay in force. Never use `a3d7dca2`. Never deploy `c547b7a0`. Held commits `c294fd3c` and `76ffca1a` stay out. The clean base is `ca4e3d33` via `d132da60`. A SAG pass on this SHA authorizes no execution. Building still needs Eric's own typed, scoped YES after CoS and SAG pass on this same plan SHA.
<<<END ARTIFACT id=A4>>>
