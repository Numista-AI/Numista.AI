# SAG MANUAL FULL-PLAN REVIEW PACKET — MICROSCOPE-P0 v1.0.2

Prepared 2026-11-15 (America/New_York) by a documentation-only packet preparer. The preparer is not a plan writer, not a gate and not a scorer. This is a local file for manual upload by the owner into a fresh chat; nothing has been submitted anywhere. No installer, `.env`, or key file is attached or needed.

## 1. Purpose and exact artifact under review
- **Purpose:** an independent full-plan SAG review of the MICROSCOPE-P0 plan v1.0.2.
- **Exact artifact under review:** A1, `PLAN_MICROSCOPE-P0_v1.0.2_CODE-WRITING_20261115.md`, SHA-256 `78944c581a98780c8e13f20e8d2cfe1ca8e4b7190873299bf5f4a4109873641f`, 70681 bytes, 415 lines. Line anchors (L#) refer to A1's own lines (line 1 = first line after A1's BEGIN marker).
- **Review type:** a fresh, independent FULL-PLAN review of A1 as a whole. It is not a review of only the v1.0.1→v1.0.2 diff, and not a confirmation of any earlier score. v1.0.2 is a diff-only errata on v1.0.1 (CoS 98 PASS, SAG Grok 97 PASS, SAG Gemini 88 REVISE). This pass must also cover the rest of the plan, not only the errata.
- **Pass bar:** an explicit PASS requires a score ≥95 AND no CRITICAL finding. A score ≥95 is not automatically a PASS; a REVISE at any score is acceptable if you find a material defect. Any CRITICAL finding means REVISE, whatever the arithmetic says. No score or outcome is expected.
- **Material defects only** (correctness, safety, permissions, execution). Cosmetic or presentation points are non-scoring. List them separately if at all; they are not grounds for REVISE.

## 2. Context note — 14 Nov 2026 microscope beta (binding context; do not reopen the facts)
These are the facts of Eric's failed 14 Nov test of v8.18.16. Judge whether the plan under review addresses them; do not dispute or rewrite what happened.
- Eric ran a microscope beta test of **v8.18.16** (build 8.18.16 / 81819, tip `f684c3cf`) on 14 Nov 2026. The test **failed**.
- **Steps 1–3 were OK.**
- There was **no green pill**, and the setting was **off**. It worked only after he **re-downloaded the installer**.
- **Step 7** opened the **phone camera** instead of the microscope. **No coin was saved.** He stopped there.

## 3. Fixed product decisions (binding context; do not reopen)
These are already decided by the founder, or by CoS in the scope Eric delegated (t2734u). Judge whether the plan under review honors them; do not propose changing them.
- The clean research base is commit `ca4e3d33`. The **code-writing / Monday build base is `f684c3cf37a50bd79ae15f95cd2e6331b3e94509` (Q1)**. `f684c3cf` is a descendant of `ca4e3d33` (15 commits) and does **not** contain held commit `c547b7a0`. Every later Y-hosting card must state that it ships all 15 commits in `ca4e3d33..f684c3cf`.
- Never use `a3d7dca2` (it contains held commits `c547b7a0`, `c294fd3c` and `76ffca1a`). Hold `74611e05`: never deploy `c547b7a0`. Held commits `c294fd3c` and `76ffca1a` stay out.
- Hold `41b8bd5f`: no go-live, main merge, live keys or backend deploy without Eric's scoped YES.
- No push to `main`. `main` stays at `9f04550a`.
- **Q2:** agent-only adapter first. Any backend change needs its own YES. A save-only identify path would need a later backend YES. The second Gemini pass on save is accepted, with the residual that only existing `override_*` fields are forced to match the review.
- **Q3:** a new non-public prefix plus a time-limited signed URL. Never the old public object. Exact bucket and expiry go on the Y-upload card.
- **Q4:** the app version for this work is `8.18.17+81820`.
- **Q5:** a read-only check at Y-hosting time.
- **Q6:** uninstall of the old agent is a separate later YES (as already planned).
- **Q7:** autostart on, with the tray toggle kept.
- The public installer was taken down on 14 Nov (with Eric's YES) and now returns 404. Until a clean installer exists, in-app download buttons say **"coming soon"** and must not point at the old public link. A clean installer must not bundle `.env`, `serviceAccountKey*.json`, or `localhost.key`.
- **This packet is PLAN ONLY.** A SAG pass authorizes no build, deploy, merge, live keys, installer upload, hosting publish, or other execution. Building still needs Eric's own typed, scoped YES after CoS and SAG pass on this same plan SHA. Every mutating step also needs its own exact YES line.

## 4. How v1.0.1 review findings were answered (context; verify in A1; do not treat this note as evidence by itself)
CoS independently re-read the cited code at `f684c3cf` this turn. The file:line citations below are from that inspection, and they are also written into A1 §4.3 C2 and A1 §11 (E48–E50). Judge A1 itself.

**SAG Gemini 88 REVISE (A4):**
- **CRITICAL (timeouts).** Gemini assumed that switching `startScan` / `confirmFlip` / `addToCollection` to the local HTTPS routes, while keeping the 2s/3s Flutter timeouts, would wait synchronously for Gemini (up to 28s) and so fail every scan. **Closed by evidence, not by raising timeouts.** At `f684c3cf`, `/start-scan` (`auto_capture.py:708-718`) starts `capture_worker` in a daemon thread (`:715-716`) and returns immediately (`:718`). Identify (`run_numista_report` today; this plan's review `POST /api/identify_coin_photo`) runs later in that worker's `finally` at `:648`, after `"ANALYZING IMAGES..."` at `:636`. `/confirm-flip` (`:720-735`) only clears flags and returns. `/add-to-collection` (`:737-747`) starts `_process_coin_save` in a thread (`:746`) and returns immediately. `_process_coin_save` (`:841-943`) does not call identify today; A1 requires the second identify to stay inside that background thread, not the Flask handler. The website already polls `/get-status` every 500ms (`microscope_scan_screen.dart:126-128`). `HardwareService` has no synchronous wait for identify; current `startScan` / `confirmFlip` / `addToCollection` are Firestore writes (`hardware_service.dart:141-185, :240-255`). A1 keeps the 2s/3s kick-off timeouts, forbids raising them to 35–45s, keeps the fire-and-return contract, and adds T-P0-27 plus an in-flight guard.
- **MODERATE (token test seam).** Closed in A1 §4.2 and T-P0-24: widening `HttpAuthClient.tokenProviderOverride` to `Future<String?> Function({bool forceRefresh})` (or a thin wrapper) is authorized; the test asserts the flag. Confirmed at `http_auth_client.dart:15, :22-23`.
- **MINOR (port collision).** Folded into A1 §4.4: check which process owns TCP 8443 and 5000 and who answers `GET /` and `GET /get-status`; stop the old process first if both could run; bump the advertised agent `version` in the clean exe (today `"2.0"` at `auto_capture.py:701-706`).
- **MINOR (VID/PID).** Named follow-up **FOLLOW-UP-VIDPID** in A1 §4.1 and §12 item 5; not in this P0.

**SAG Grok 97 PASS (A3):**
- **MINOR (token test seam).** Closed as above (§4.2, T-P0-24).
- **MINOR (FT-B old-agent case).** A1 §2 and §4.4 now state that the Monday path with the new web and the old 14 Nov agent is a **manual-pick fallback**, and that the FT-B script update must say so plainly.
- **Cosmetic (§1 table).** The leftover rows after the 15-commit list now have a header.

## 5. Supplements (they do not bind you)
- **A2** is the Chief of Staff's v1.0.2 score: 100/100 PASS on this same A1 SHA (writer try 3; diff-only errata on v1.0.1). SHA-256 `0adaccf89d3fc30bfa5ff53023e97a87b207d6fb9c658c8d14e517c6f1b9f7e9`, 11682 bytes, 83 lines. It is a CoS score only. It is NOT a SAG score, not a terminal dual pass, and it does not bind you. A2 also lists non-scoring advisories; those do not bind you either.
- **A3** and **A4** are the prior SAG reviews of v1.0.1, included so you can see what was raised and check the answers in A1. They are not the artifact under review, and they do not bind you.
Score independently. Do not adopt or average the CoS score or the prior SAG scores. Your review is not a new plan attempt and grants no execution, build, deploy or other permission.

## 6. Requested output (concise)
1. Integer score /100 and an explicit disposition: PASS or REVISE.
2. Findings by severity (CRITICAL / MAJOR / MODERATE / MINOR), each with A1 line numbers (L#), why it is material if it counts, and the minimal fix. Only material defects count toward the score. List any CRITICAL findings.
3. Confirmation that you reviewed the full A1, with the exact A1 SHA-256 you reviewed.

## 7. Byte-exact embedding and extraction rule
Each artifact appears between a line `<<<BEGIN ARTIFACT id=… sha256=… bytes=… lines=… path=…>>>` and a line `<<<END ARTIFACT id=…>>>`. The artifact's exact bytes begin immediately after the newline that ends the BEGIN line and run for exactly `bytes` bytes; the END line begins immediately after them. No escaping or transformation was applied (UTF-8, LF). `lines` counts newline characters. There are exactly 4 artifacts.

| ID | Role | Source path | SHA-256 | Bytes | Lines |
|---|---|---|---|---|---|
| A1 | Plan v1.0.2 — EXACT ARTIFACT UNDER REVIEW | `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.2_CODE-WRITING_20261115.md` | `78944c581a98780c8e13f20e8d2cfe1ca8e4b7190873299bf5f4a4109873641f` | 70681 | 415 |
| A2 | CoS score v1.0.2 — 100/100 PASS (supplement; CoS only, NOT SAG; not binding) | `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.2_100_PASS_20261115.md` | `0adaccf89d3fc30bfa5ff53023e97a87b207d6fb9c658c8d14e517c6f1b9f7e9` | 11682 | 83 |
| A3 | SAG Grok review of v1.0.1 — 97/100 PASS (prior review; not the artifact under review; context for how findings were answered) | `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GROK_97_PASS_20261115.md` | `9d6309029b5d96bfea039d28dec5e20086407d47211ccc39029a936041eaba06` | 4742 | 91 |
| A4 | SAG Gemini review of v1.0.1 — 88/100 REVISE (prior review; not the artifact under review; context for how findings were answered) | `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GEMINI_88_REVISE_20261115.md` | `dc816ee8a9a58ab538260cdae4cbc2bf0de036f8e978331355a15348b96d40f8` | 3677 | 31 |

## A1 — Plan v1.0.2 — EXACT ARTIFACT UNDER REVIEW

<<<BEGIN ARTIFACT id=A1 sha256=78944c581a98780c8e13f20e8d2cfe1ca8e4b7190873299bf5f4a4109873641f bytes=70681 lines=415 path=/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.2_CODE-WRITING_20261115.md>>>
# PLAN — MICROSCOPE-P0 v1.0.2 — Code Writing — 15 Nov 2026

**Status: PLAN ONLY.** No code was edited, no branches were created, no commits, pushes or deploys were made. Firestore, rules, Stripe, Cloud Run, GCS and Firebase/gcloud were not touched. Research used a detached, read-only worktree at `ca4e3d33` (`/workspace/microscope-p0/wt-ca4e3d33`). The main checkout `/workspace/net816-intake-20261110/repo` was not used as a working tree (it has staged deletions). No `.env`, key or secret file contents were opened, printed or copied; only names were listed (`grep -o`, `git ls-files`, `git ls-tree`). The public certificate `numista_hardware/localhost.crt` was read for metadata only (`openssl x509 -noout -subject -issuer -dates -ext subjectAltName`), never the private key.

**Revision v1.0.2 (writer try 3, diff-only errata on v1.0.1):** Closes SAG Gemini 88 REVISE CRITICAL (timeouts) with file:line evidence that the local `/start-scan`, `/confirm-flip` and `/add-to-collection` routes return immediately and do not wait for Gemini; authorizes widening `tokenProviderOverride` so T-P0-24 can assert `forceRefresh`; states that the old-agent Monday path is a manual-pick fallback; adds a port-collision / old-agent interception check, a named VID/PID follow-up, and the three CoS 98 advisories (new-branch source onto the laptop; do not run the 14 Nov `build_agent.ps1`; “forced to match the review” covers `override_*` only); and repairs the broken §1 table rows after the 15-commit list. Parent plan `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md`, SHA-256 `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432` (re-hashed this turn, matches). Reviews read in full this turn: SAG Grok 97 PASS `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GROK_97_PASS_20261115.md` (SHA-256 `9d6309029b5d96bfea039d28dec5e20086407d47211ccc39029a936041eaba06`); SAG Gemini 88 REVISE `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GEMINI_88_REVISE_20261115.md` (SHA-256 `dc816ee8a9a58ab538260cdae4cbc2bf0de036f8e978331355a15348b96d40f8`, starts `dc816ee8`, ends `40f8`); CoS 98 PASS `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.1_98_PASS_20261115.md` (SHA-256 `53d2a2c76856d7d85a31110817083756c2ab4d9be9060f24d9a3067d60f533cb`). All other v1.0.1 text is unchanged. Diff: `/workspace/microscope-p0/DIFF_v1.0.1_to_v1.0.2.patch`.

**Revision v1.0.1 (writer try 2, diff-only errata):** Closes CoS score `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0_90_REVISE_20261115.md` (90 REVISE; SHA-256 `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7`, re-hashed this turn, matches). Closes MF-1 through MF-4 and folds in advisories A1–A5. Q1–Q7 are CoS decisions under t2734u as written in that score. Parent plan `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0_CODE-WRITING_20261115.md`, SHA-256 `243098cf0f4b0d7f56bb71409020785f3061ae46bc86c35bbbe0dd48ca853317`. All other v1.0 text is unchanged. Diff: `/workspace/microscope-p0/DIFF_v1.0_to_v1.0.1.patch`.

**Gates:** Chief of Staff ≥ 95, then SAG ≥ 95, then Eric's typed build YES. Every mutating step below also needs its own exact YES line (§10). Holds stay in force: hosting deploy **41b8bd5f**; never ship **c547b7a0** (hold **74611e05**); no push to **main** (`9f04550a`).

**Line-number convention.** Research base is `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307` (3 Nov 2026, 6:00 PM ET). Eric's failed 14 Nov run was build **8.18.16 / 81819**, tip `f684c3cf37a50bd79ae15f95cd2e6331b3e94509` (12 Nov 2026, 10:32 AM ET), which is a descendant of `ca4e3d33` (15 commits) and does **not** contain held commit `c547b7a0` (`git merge-base --is-ancestor` exit 1). Citations are at `ca4e3d33` unless marked `@f684`. **Code-writing base is `f684c3cf` (Q1, CoS decision).** Monday's retry keeps the USB-microscope restore, melt fix and beta3 work already in 8.18.16. Every later Y-hosting card must state that it ships all 15 commits in `ca4e3d33..f684c3cf` (list in §1 and §10).

---

## 0. Plain-English summary for Eric

Your 14 Nov microscope beta on version 8.18.16 did not pass. Field Tester rated the camera problem P0 (must-fix). You have a retry on Monday 16 Nov. This is a plan only. Nothing in the live app changes until you type YES, and Chief of Staff and a second reviewer have to pass this plan first.

**What went wrong, in order:**

1. **The scanner opened the wrong camera (P0).** The "USB Microscope Scanner" page has two camera paths, and neither one actually picks the microscope by name.
   - The Desktop Agent, which talks to the USB microscope, only knows cameras as numbers 0, 1, 2 and 3. The website labels number 0 as "Built-in Webcam" and numbers 1 and 2 as "USB Microscope" — that is a guess, not a real name. If your microscope is not on 1 or 2, or a phone/webcam sits on an earlier number, the wrong camera is used. The agent also starts by trying 1, then 2, then 0, and it does not remember your choice after a restart.
   - There is also a "Use Web Browser Camera" button on the same page, shown when the agent is not connected. That button asks the browser for a camera and always prefers the phone's back camera (`facingMode: environment`). It never shows a device list, and it never remembers a choice. A refresh after that can look like "nothing."
2. **The Desktop Agent looked missing, and the setting was off, until you re-downloaded the installer (P1).** The on/off switch in Settings starts as **off** if you have never touched it. While it is off, the website will not even look for the agent, except for one automatic check on the Scanner and Desktop Agent pages — and that automatic check only runs if you have never set the switch. Settings does not do that check, so it just shows off. The status messages also cannot tell "the agent is not running" from "Chrome does not trust the local certificate" from "the switch is off." They just say the agent is disconnected and point you at a download. Autostart after a Windows restart is not turned on by the installer (that line is commented out), so the agent can be installed and still not be running until you open it or re-run setup. Re-downloading the installer starts the agent and trusts the certificate, which matches what you saw.
3. **The public installer download was taken down on 14 Nov (with your YES) and now returns 404.** Monday's retry needs a safe new path. The old installer packed in secrets it should never have shipped: the desktop agent's settings file (`.env`, with API key names `GOOGLE_API_KEY` and `PCGS_ACCESS_TOKEN`) and, when present on the build machine, a project master key file named `serviceAccountKey.json.json`. Until a clean installer exists, the download buttons in the app should say **"coming soon"** and must not point at the old public link.

**What the fix will do:**

- Prefer a USB microscope by its real name when Windows or the browser can provide one, show you a device list you can choose from, and remember the choice.
- In the browser camera tool, ask permission first (labels are empty before that), then list devices, then pick the microscope, and never default to the phone camera when a microscope is available.
- Detect the agent more clearly, retry, and show a plain-language status. If the switch is off, it says so. If the agent does not answer, one combined message covers “not running” and “the browser doesn’t trust the local certificate yet,” because the website cannot tell those two apart, plus a link to test the agent in a new tab. Chrome’s local-device prompt is still mentioned separately.
- Hide the old download and show "coming soon" until a clean installer exists.
- Rebuild the installer with no `.env` and no master key inside it. The agent will get what it needs from your sign-in and from the existing server photo-identify endpoint, not from files baked into the download. A build check will fail if any key or `.env` file is in the bundle. The new file will go to a non-public or signed location, not the old public link.

**What you will be asked to approve, one at a time, in writing:** a local build and tests only; a clean installer rebuild; uploading that installer to a new private or signed location; and a website publish (this lifts hold 41b8bd5f for that one publish only). None of those is a push to main, and none may include the held 8 Nov commit `c547b7a0`.

---

## 1. Where the code is (verified)

| Item | Value | How verified |
|---|---|---|
| Research worktree | `/workspace/microscope-p0/wt-ca4e3d33`, detached `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307` | `git rev-parse HEAD`, `git log -1` (E0) |
| 8.18.16 tip (what Eric ran) | `f684c3cf37a50bd79ae15f95cd2e6331b3e94509`, 12 Nov 2026 10:32 AM ET, `chore(release): notes 8.18.16 (usb-microscope + silver-eagle-melt + beta3)` | `git log -1 f684c3cf` (E6, E28) |
| `ca4e3d33` ancestor of `f684c3cf`? | Yes (exit 0), 15 commits | `git merge-base --is-ancestor` (E28) |
| `c547b7a0` ancestor of `f684c3cf`? | **No** (exit 1). Safe vs hold 74611e05 | E28 |
| App version at `f684c3cf` | `pubspec.yaml` `8.18.16+81819`; `kAppVersion = 'v8.18.16'` (`constants.dart:28`) | `git show` |
| Q1 build base (CoS decision) | `f684c3cf37a50bd79ae15f95cd2e6331b3e94509`. A Y-hosting card ships this tip **and all 15 commits since `ca4e3d33`** listed below (E42) | score file §1 / §5; `git log --reverse ca4e3d33..f684c3cf` |

**The 15 commits in `ca4e3d33..f684c3cf` (oldest first; times ET, UTC−5):**

1. `df4eb7d896757685d3de92f6f1badb90f5e9bfa5` — 12 Nov 2026, 8:57 AM ET — feat(catalog): public catalog browse screen and PII-clean asset v1 (NET-747/NET-768)
2. `2a7317e120d98aa08dcffd25a15b3239b5ed693e` — 12 Nov 2026, 9:12 AM ET — chore(base): restore 4 Nov live working-tree file(s)
3. `d587d025ef2d4416d048112843556d155a3c2231` — 12 Nov 2026, 9:33 AM ET — fix(microscope): restore USB microscope scanner (never blank, one-shot probe, Add-hub tile, CSP 8443) + agent log rotation; 8.18.16+81819
4. `21bde531c0f63ec77ad251b59201f2403a334527` — 12 Nov 2026, 9:35 AM ET — fix(melt): decide metal by composition, not the word 'eagle' (SILVER-EAGLE-MELT)
5. `4eebc0ac5559a5b2cae3feb9d1f3686956ea9f85` — 12 Nov 2026, 9:37 AM ET — beta3: B4 contrast port
6. `e53b550dc9cd3055b7b5742e6a9b57282f6ba3f1` — 12 Nov 2026, 9:38 AM ET — beta3: B7 mint-mark format
7. `4f7386549ba5d4b4437767344e179ff6d4fcf673` — 12 Nov 2026, 9:39 AM ET — beta3: B6 obverse card
8. `03b5559942a9f1f535474bc482a64f1d9fe6128d` — 12 Nov 2026, 9:42 AM ET — beta3: B3 cards default kept + safe metrics + one rich view (E2/M2)
9. `f13cd3692bce06c5014ca19af6da6812de51960a` — 12 Nov 2026, 9:44 AM ET — beta3: B5 enlarge
10. `a1f520cc06eddc59b467246021e5301d718f8560` — 12 Nov 2026, 9:56 AM ET — beta3: B2 sidebar (+ spacer)
11. `9eb22eded407f26f86f697d3517c1e39dbad2fda` — 12 Nov 2026, 10:01 AM ET — beta3: B1 Morgan microscope tile (+ test 2115-2120 change)
12. `c35bd3ed981249b8b682046329999a9cd8e53b7e` — 12 Nov 2026, 10:03 AM ET — beta3: B8 melt payload + year rule
13. `c05a5e7bfcd46a3d389647842166e405c6b503e0` — 12 Nov 2026, 10:29 AM ET — beta3: B9 history/legislation honest states
14. `4de7adf3d4585b85cbed491e5baa005d42b6579f` — 12 Nov 2026, 10:30 AM ET — beta3: B12 AI-estimate labels
15. `f684c3cf37a50bd79ae15f95cd2e6331b3e94509` — 12 Nov 2026, 10:32 AM ET — chore(release): notes 8.18.16 (usb-microscope + silver-eagle-melt + beta3)

| Item | Value | How verified |
|---|---|---|
| FT-B fail record | `/workspace/combined-release/FT-B_RESULT_COMBINED_8.18.16_FAIL_20261115.md`, filed Sun 15 Nov 2026 ~9:40 AM ET | read |
| Public installer URL in the app | `https://storage.googleapis.com/studio-9101802118-8c9a8-uploads/downloads/NumistaAgentSetup.exe` | `desktop_agent_download_screen.dart:19-21` at both SHAs |
| Code Reviewer installer report | Path given as `/workspace/idor-review-20261112/AGENT_INSTALLER_EXPOSURE_CHECK_20261112.md` **is not on this box**. Bundling is independently confirmed in the specs (E22, E23). See §12. | `find` / `ls` |

Microscope-related files already changed between `ca4e3d33` and `f684c3cf` (the 11 Nov restore, commit `d587d025`): `hardware_service.dart` 307→359 lines, `microscope_scan_screen.dart` 1811→1923, `desktop_agent_download_screen.dart` 912→973, `firebase.json` CSP adds `https://localhost:8443`. `camera_capture_service_web.dart` is **unchanged** (283 lines). Specs are unchanged. `build_agent.ps1` only adds `agent_logging.py` as a required source file (E6, E6b, E24).

Existing tests at `f684c3cf` only: `numista_mobile/test/usb_microscope_restore_test.dart` T1–T16 (not present at `ca4e3d33`). Those must stay green. This plan adds new tests T-P0-1… and does not weaken T9 (Add-hub load makes zero localhost calls).

---

## 2. What failed on 14 Nov (Field Tester)

Source: FT-B result, Sun 15 Nov 2026 ~9:40 AM ET. Setup: EDS_Laptop, `http://localhost:8080`, build 8.18.16 / 81819 tip `f684c3cf`, account `grokbot@numista.ai`. Laptop notes folder was not opened here (laptop offline).

| Step (FT-B result numbering) | Result |
|---|---|
| 1–3 Getting in, version, What's New | PASS (per Eric) |
| 4–5 Green microscope pill, setting toggle | FAIL. No pill. Setting was off. Worked only after Eric re-downloaded `NumistaAgentSetup.exe` |
| 6 | PASS (per Eric) |
| 7 USB Microscope Scanner opens the microscope | **FAIL (P0).** It opened the phone camera. A refresh showed nothing. Eric: "I STOPPED HERE" |
| 8–33 | NOT RUN |

Defects filed: P0 wrong camera; P1 agent not detected until reinstall; P1 environment — public installer now 404 after the 14 Nov quarantine.

The FT-B script expected a green "microscope" pill within a few seconds of plugging the scope in. In the 8.18.16 code, detection runs only on the Microscope Scanner page and the Desktop Agent page (`autoEnableIfAgentFound` at `hardware_service.dart:102-112` @f684). Add New Coins is forbidden from probing (existing T9). There is no app-wide pill that appears just from plugging the device in. The script should be updated after this fix; the product fix is a clear status on the Scanner and Agent pages, not a probe on every page load. **The Monday path that uses the new web with the old 14 Nov agent is a manual-pick fallback:** Eric chooses the microscope by hand from the numbered list; it is not the full label / remember / autostart fix. The FT-B script update must say that plainly (§4.4).

---

## 3. Root causes and evidence

### 3.1 P0 — camera picker defaults to the wrong device

**A. Agent path (what "Start Microscope Scan" uses once the agent is online).**

- `/list-cameras` (`auto_capture.py:799-824`) probes only indices `range(4)` with `cv2.VideoCapture(idx, cv2.CAP_DSHOW)`, and returns `{"cameras": [ints], "active": active_camera_idx}`. No device names, no USB identifiers.
- `active_camera_idx` starts at `-1`. `/set-camera` (`:826-838`) writes only the in-memory `preferred_camera_idx`. It is not saved to `agent_config.json` (that file has email and device name only, no camera field — `agent_config.py:27, 78-88`). A restart forgets the choice. After a refresh, `active` is still `-1`, so the dropdown shows "Select Camera" even if a preference was set in this session.
- Default capture order when nothing is preferred: `[1, 2, 0]` (`auto_capture.py:268-269`), comment "Try USB indices (1, 2) before the integrated webcam (0)". This is an index heuristic, not a name match.
- The website dropdown hard-codes labels (`microscope_scan_screen.dart:665-669` @f684; same rule at `:566-569` @ca4e): index 0 → "Built-in Webcam"; 1 or 2 → "USB Microscope"; anything else → "Camera $idx". That can label the wrong device.
- `find_camera.py:24` says "Your Jiusion microscope is the NON-webcam entry above," but that script also does not print names. Header copy mentions "Jiusion / Tomlov" (`microscope_scan_screen.dart:308` @f684 / `:287` @ca4e). **No VID/PID or official device-name table exists in the repo** (E21b). Preference by label is supported only as a new, documented name list, not as existing hardware IDs.

**B. Browser path (`CameraCaptureService`, "Use Web Browser Camera (WebRTC)").**

- `camera_capture_service_web.dart:33-42` (identical at both SHAs) calls `getUserMedia` with `{width: ideal 1280, height: ideal 720, facingMode: 'environment'}` only. There is no `deviceId`, no `enumerateDevices`, no list, no remembered choice.
- `facingMode: 'environment'` is the phone's back camera. On a laptop the browser typically falls through to the default/first video device. The dialog title is "Quick Webcam Capture" (`:90`).
- This button is on the Microscope Scanner's **offline** card, next to "Download Desktop Agent" (`microscope_scan_screen.dart:533-560` @f684; `:430-432` @ca4e). If the agent was not detected, this is the obvious "take a picture" control. That alone can produce "it opened the phone camera." After a cancelled or stuck permission dialog, a refresh can look empty; the page must never go blank (the 11 Nov restore already added a checking card; this plan extends that to the webcam-dialog path).

**C. Why both must be fixed.** The FT result says the camera picker "defaults to the first video device" and asks for a list, a microscope preference (by label or known USB identifiers if the code supports that), a remembered choice, and coverage of the getUserMedia / enumerateDevices permission flow (labels are empty before permission). Both paths are in the product Eric used.

### 3.2 P1 — agent not detected; setting off until reinstall

Several defects stack. Any one of them is enough to hide the green pill and show the setting as off.

1. **Default off, and Settings does not probe.** `isMicroscopeConfigured()` is `prefs.getBool('microscope_enabled') ?? false` (`hardware_service.dart:30-33`, both SHAs). Settings loads that and shows the switch off (`settings_screen.dart:69-74, 594-599`). It never calls `autoEnableIfAgentFound`. A first-time visitor, or anyone who opens Settings first, sees "off."
2. **Auto-enable is narrow.** At `f684c3cf` only, `autoEnableIfAgentFound` (`:102-112`) runs on the Scanner and Agent pages. It returns immediately if `isNativePhone`, if the preference is already true or false, or if the two-second probe of `https://localhost:8443` then `:5000` fails. It never writes `false`. After a failed probe, `isMicroscopeConfigured()` is still false, so every gated call (`getStatus`, `isServerRunning`, `listCameras`, `pairAgent`, `fetchFrame`) returns without contacting the agent.
3. **Diagnostics then lie.** `_runDiagnostics` (`desktop_agent_download_screen.dart:85` @f684) calls `isServerRunning()`, which is gated. After a failed auto-enable (preference still null), it reports "🔴 Desktop Agent Disconnected" / "NumistaAgent executable is not running on this PC. Download setup below" (`:398-400`). The SSL row uses `_sslTrustOk = isRunning && status != null` (`:106`), so a failed fetch is also labeled "SSL handshake error — run install_cert.py or setup installer" (`:496`). The UI cannot tell "not running" from "certificate" from "Chrome blocked local-device access" from "switch off."
4. **The installer does not enable Windows autostart.** `NumistaAgentSetup.nsi:86-88` has the HKCU Run key write **commented out** ("disabled by default"), even though the file header (`:11`) still claims it sets autostart. The installer does `Exec` the exe once at the end (`:111-113`). Autostart after a reboot is only a tray-menu toggle (`tray_agent.py:119-156, 267-268`), off until the user turns it on. If the agent was not running, a re-download that launches it would "fix" detection.
5. **Certificate and ports.** The tray serves HTTPS on 8443 then 5000 (`tray_agent.py:401-414`) and trusts a cert via `install_cert.ensure_ssl_cert()` (`:381-382`, `install_cert.py:116-135`). The bundled public cert is valid 14 Jun 2026–11 Jun 2036, SAN `DNS:localhost, IP:127.0.0.1` (E27b). Flutter web uses the browser's TLS: an untrusted cert fails the probe and looks like "disconnected." Re-running the installer runs `certutil -user -addstore Root` (`NumistaAgentSetup.nsi:80-82`). CORS already allows `http://localhost:*` and `allow_private_network=True` (`auto_capture.py:95-101`). The 14 Nov test was `http://localhost:8080` with no CSP header (local static server). Live `numista.ai` needs `https://localhost:8443` in CSP; that is already present at `f684c3cf` (`firebase.json:284`) but **not** at `ca4e3d33` (`:276`, only `:5000`). The online pill still hard-codes "localhost:5000" even when the probe succeeded on 8443 (`microscope_scan_screen.dart:424` @f684).
6. **`/pair-v2` is unused.** The agent can accept `{uid, email, firebase_token}` (`tray_agent.py:335-377`), but `get_session_token()` is never called (E35, E37). The website only posts `{email}` to `/pair` (`hardware_service.dart:41-52` @ca4e / `:115-125` @f684).

### 3.3 P1 environment — quarantined installer, bundled secrets, no clean path

- Download URL is hard-coded at `desktop_agent_download_screen.dart:19-21` (both SHAs). The Scanner's "Download Desktop Agent" button opens that screen (`microscope_scan_screen.dart:404-415` @ca4e, which is the `:409` cited in the brief; at `@f684` the same button is `:507-518`).
- `NumistaAgent.spec:27-34` always bundles `numista_hardware/.env` and, if the file exists on the build machine, `numista_backend/serviceAccountKey.json.json`. Comment at `:6-7` states this. `numista-agent.spec:19-24` does the same for `.env` and the key. `build_agent.ps1:29-31, 44-48` **requires** `.env` to be present, and only warns if the key is missing. There is no gate that fails when a secret is inside the bundle — the opposite.
- Those files are not tracked in git (`.gitignore` has `**/.env`, `*.key`; `numista_backend/serviceAccountKey.json` is ignored — the double-suffix name is referenced only as a path). Contents were not opened. Names used by the agent: `GOOGLE_API_KEY` (`identify_coin.py:16-18`, raises `EnvironmentError` at import if missing), `PCGS_ACCESS_TOKEN` (`pcgs_service.py:25`). `tray_agent.py:74-93` loads a bundled `.env` before importing `identify_coin` for that reason. Firestore and GCS in the agent use `serviceAccountKey.json.json` via `sys._MEIPASS` (`auto_capture.py:47-68, 141-158`) and upload to bucket `studio-9101802118-8c9a8-uploads` under `microscope/{USER_EMAIL}/` (`:857-881`).
- `NumistaAgent.spec` also bundles `localhost.key` (`:25-26`). A public installer should not ship a shared private key. `install_cert.py` already generates a machine-local cert and key under `%LOCALAPPDATA%\NumistaAI\certs` (`:24-32, 116-135`).
- A replacement path already exists in the product and should be used instead of new backend surface where possible: `POST /api/identify_coin_photo` (`main.py:6233-6269`) is authenticated (`Depends(get_current_user)`, `_authenticate_request`), can `save_to_collection=True`, and already uploads images and writes the coin. Local HTTPS routes `/start-scan`, `/confirm-flip`, `/add-to-collection` still exist (`auto_capture.py:708-747`). The website currently writes Firestore commands instead, with a comment about mixed content (`hardware_service.dart:12-14`, `auto_capture.py:685-688`). From `https://numista.ai` to `https://localhost:8443` that reason does not apply (both HTTPS; CSP at `f684c3cf` already allows it).

---

## 4. Fix design

Work is in three workstreams. Code-writing base: `f684c3cf` (Q1, CoS decision). No push to main. Do not include `c547b7a0`.

### 4.1 Workstream A — camera picker (P0)

**Agent list and preference**

- Extend `/list-cameras` to keep the existing `{cameras, active}` keys and add `devices: [{index, label, backend}]`. Labels come from a Windows DirectShow device enumeration using a **version-pinned** helper, written into `numista_hardware/requirements.txt` at implementation (candidate: `pygrabber`; the version is pinned on the first build with `==`, no unpinned `>=`). Assumption, stated and tested: the helper’s device `index` is the same index passed to `cv2.VideoCapture(idx, cv2.CAP_DSHOW)` (`auto_capture.py:278, 812`). If names and indexes do not line up, the UI must still use the `index` field from `devices[]`, not list order (T-P0-26). If names cannot be read, `label` is an empty string and the UI says "Camera N (name not available)." This is not a guess at VID/PID. **Named follow-up (not in this P0):** a Windows VID/PID fallback for camera names when labels are empty or OEM descriptor strings change. No VID/PID table exists in the repo today (E21b). Track as **FOLLOW-UP-VIDPID** after this ticket.
- Build a prefer-microscope ranking from **labels**, not from index:
  1. Name contains `jiusion` or `tomlov` or `microscope` (case-insensitive).
  2. Else name looks like an external USB capture device (`usb video`, `usb camera`, `usb`) and does **not** match an exclude list (`integrated`, `infrared`, ` ir `, `face`, `iphone`, `continuity`, `phone camera`).
  3. Else do **not** auto-select index 0. Leave the dropdown on a required choice with the hint "Choose your USB microscope."
- On first online load, if no saved preference exists, apply that ranking once and call `/set-camera`. Persist `{index, label}` in `agent_config` (new fields — do not invent env vars) and in Flutter `SharedPreferences` under a new key `microscope_preferred_device_label` (and index). On later loads, restore by **label first**, then index, then re-rank. Never silently relabel a saved "Integrated Webcam" as a microscope.
- Replace the hard-coded "Camera 0 (Built-in Webcam)" / "Camera 1 (USB Microscope)" strings with the real labels. Keep a manual dropdown, enabled when not scanning, plus Refresh.
- After `/set-camera`, set `active_camera_idx` as well as `preferred_camera_idx`, and include `active` in the response so a refresh shows the choice.

**Browser getUserMedia path**

- Rewrite `capturePhotoPlatform` in `camera_capture_service_web.dart` (mobile implementation unchanged except a no-device-list skip):
  1. If a saved `deviceId` exists, try `getUserMedia({ video: { deviceId: { exact: saved } } })`. On failure, drop the saved id and continue.
  2. Otherwise request permission with `getUserMedia({ video: true })` — **not** `facingMode: 'environment'` as the first constraint when a list will be shown.
  3. Then `enumerateDevices()`, filter `kind == 'videoinput'`. Labels are expected to be empty before step 2; after permission they should be populated. If they are still empty, show "Allow camera access in the browser address bar, then retry" and a Retry button. Never invent names.
  4. Rank devices with the same label rules as the agent path. Open the preferred device with `deviceId: { exact }` (a second `getUserMedia` if needed).
  5. Show a device `<select>` (or Flutter dropdown) in the dialog, remember `deviceId` + label in `SharedPreferences` (`webcam_preferred_device_id`), and allow a manual pick.
- On the Scanner offline card, retitle the button so it is not easy to mistake for the USB microscope ("Use this computer's camera instead") and keep it from auto-starting a camera on page load. Cancel and errors must return to the status card; a refresh must show checking or the status card, never a blank body.

### 4.2 Workstream B — detection, retry, friendly status (P1)

- Keep the "never probe on Add-hub load" rule (T9). Probe only on Scanner, Desktop Agent, and **Settings**.
- Settings switch becomes three-state in copy: never chosen ("Not set up yet" + "Look for the Desktop Agent" button), on, off. Opening Settings with a null preference runs the same one-shot `autoEnableIfAgentFound` as the Scanner. Do not write `false` just because a probe failed.
- Diagnostics and the Scanner status use **ungated** `probeAgent()` (already exists @f684 `:84-97`), then a Retry (keep the existing button) and two automatic retries at 2 seconds. Signals the website **can** actually tell apart in Flutter web:
  - Agent answered (HTTP 200 from `/get-status`): green status, show the **actual** base URL (`_activeBaseUrl`), not a hard-coded `:5000`.
  - Preference explicitly off (the `microscope_enabled` pref is `false`): existing "Microscope is turned off" + "Turn on microscope."
  - Chrome’s local-device / private-network prompt: keep the existing sentence "If Chrome asks to let this site connect to devices on your network, choose Allow" (`microscope_scan_screen.dart:357` @f684) and a Retry. This sentence stays visible on the turned-off and offline cards; it is not a detected error code.
  - **Limit (MF-1):** on Flutter web, a certificate failure, “agent not running” (connection refused), and a Chrome private-network *block* all arrive as the same generic `ClientException` / "Failed to fetch". The browser does not give Dart an error code that can split them. **Do not promise distinct cert vs not-running messages in the real browser.** Use one combined friendly message with the steps for both causes, for example: "We can’t reach the Desktop Agent on this computer. It may not be running, or this browser may not trust the local security certificate yet. Open 'Numista.AI Desktop Agent' from the Start menu (gold coin icon) — it does not start by itself after a restart unless you turn that on in the tray menu. Then open https://localhost:8443/get-status in a new tab: if the tab warns about the certificate, proceed once or re-run the installer and restart Chrome; if the tab won’t connect, the agent is not running. Then come back and press Retry." The "Open https://localhost:8443/get-status in a new tab" control is a real link (or a button that opens that URL). T-P0-12 is **mock-only** and checks this combined copy plus the link, not a split that the browser cannot perform.
- Pairing and token refresh (MF-2): Firebase ID tokens expire after about 60 minutes. Do **not** pair once and reuse the in-memory token for the life of the tray process. On every Scanner (and Desktop Agent) load, and again immediately before each local `/start-scan` and `/add-to-collection` call, obtain a fresh token with the existing helper `HttpAuthClient.getIdToken(forceRefresh: false)` (`http_auth_client.dart:21-31`; this calls `user.getIdToken(forceRefresh)`). If the server (or a later `/api/identify_coin_photo` call) returns 401, call `getIdToken(forceRefresh: true)`, POST `/pair-v2` again, and retry the failed call once. POST `/pair-v2` with `{uid, email, firebase_token}` when a token is available, and fall back to `/pair` only if `/pair-v2` is missing (old agent). Do not log the token (assert keys only in tests). The agent still keeps the token in memory only (`tray_agent.py:305-314`) and overwrites it on each `/pair-v2`. This plan **explicitly authorizes** widening `HttpAuthClient.tokenProviderOverride` (`http_auth_client.dart:15`, today typed `Future<String?> Function()` and invoked as `tokenProviderOverride!()` with no arguments at `:22-23`) to `Future<String?> Function({bool forceRefresh})`, or adding a thin wrapper with that signature, so the test can observe the flag. `getIdToken` must pass `forceRefresh` into the override. T-P0-24 asserts that the flag is passed.
- Installer (clean build, workstream C): turn on the HKCU autostart write that is currently commented out, or default the tray toggle to on after first install, with a one-line note in the finish page.

### 4.3 Workstream C — coming soon + clean installer

**C0. Download buttons (website, can ship without a new exe).**

- Add a single const, e.g. `kCleanDesktopAgentInstallerUrl` nullable, default `null`.
- When null: the Windows download button on `desktop_agent_download_screen.dart` (`:19-21` URL, button copy around `:724` @f684 / `:663` @ca4e) and the Scanner "Download Desktop Agent" button (`:409` @ca4e / `:507-518` @f684) are disabled and show **"A safer installer is coming soon. The old download has been turned off."** Do not launch the quarantined URL.
- When a later YES sets the const to the new signed or non-public URL, the button downloads that URL only.

**C1. Specs and build gate (no secrets in the bundle).**

- `NumistaAgent.spec` and `numista-agent.spec`: remove `.env` and `serviceAccountKey.json.json` from `_datas`. Do not bundle `localhost.key`. Keep `install_cert.py` (already in `numista-agent.spec:17`) and generate certs at first run into `%LOCALAPPDATA%\NumistaAI\certs`.
- `build_agent.ps1`: stop requiring `.env` or a pre-built `localhost.key`. Add a **fail-closed gate** on the spec datas **before** PyInstaller and again on the collected datas and built exe **after**. If either pass matches a path or embedded name `.env`, `.env.*`, `serviceAccountKey*.json`, `credentials*.json`, `*.pem`, or a packaged `localhost.key`, **exit 1**. Check names only; do not print file contents. On gate failure, **delete** `dist\NumistaAgent.exe` (and any `NumistaAgentSetup.exe` already sitting in the script directory) so it cannot be packaged by hand. `build_agent.ps1:110` only *prints* the `makensis` step; the gate must have passed before anyone runs it. A red test must fail the gate when a dummy `.env` or key-named file is planted in `_datas`, and must confirm the exe is gone (A1, T-P0-20).
- `NumistaAgentSetup.nsi`: do not `File` a private key. Autostart on (Q7): enable the commented HKCU Run write (`:86-88`). First launch still `Exec`s the exe (`:113`). Finish-page text already says the agent has been started. **A5:** the old public installer put the shared `CN=localhost` cert (private key shipped in the exe) into the Windows user Root store. The new installer must run `certutil -user -delstore Root "localhost"` *before* trusting a freshly generated machine-local cert (same store operation already used at uninstall, `NumistaAgentSetup.nsi:128`). Do not add the repo’s bundled `localhost.crt` as the trust root. Tie this to Q6 and to SECRETS (rotation of the exposed key stays there).
- **A2:** a second script, `numista_hardware/installer.nsi`, also has `OutFile "NumistaAgentSetup.exe"` (`:20`) and no autostart write (identical at `ca4e3d33` and `f684c3cf`, E45). It packages `dist\numista-agent.exe` (`:11, :61`). Retire it so it cannot emit that public-named exe: add an early `!error` (or rename `OutFile` away from `NumistaAgentSetup.exe` and comment that it is retired). Cover it in the T-P0-22 source audit.

**C2. Agent fetches what it needs via sign-in + existing server endpoint (no bundled credentials).**

- `identify_coin.py` must not raise at import when `GOOGLE_API_KEY` is absent. After pairing, the capture path calls `POST /api/identify_coin_photo` **once** with the user's Firebase Bearer token, required Form field `user_email` (`main.py:6235`), `image_a` / `image_b`, and `save_to_collection=False`, then maps the JSON coin document into `last_report` for the existing Scanner review UI (`:6233-6269`).
- **On confirm / save (MF-3):** call the same endpoint a second time with `save_to_collection=True`, the same `user_email`, a fresh Bearer token (see 4.2), and the reviewed values sent in the existing optional Form fields already on that function — do not invent names: `override_year`, `override_denom`, `override_series`, `override_theme`, `override_mint`, `override_grade`, `override_metal`, `override_cost`, `override_storage`, `override_notes`, `override_grading_service`, `override_cert_number` (`main.py:6239-6251`). The server applies those over the model output when it builds the saved document (`:6432-6435, :6441-6444, :6491, :6502-6512`). Mapping from `last_report` uses the fields the Scanner already shows (year, denomination, program/series, theme, mint mark, grade, metal, cost, storage, notes, grading service, cert number) onto those `override_*` keys; omit a Form field only when the reviewed report has no value for it. **The second request still runs the endpoint’s two-pass Gemini** (`:6255-6260`, Pass 1 at `:6323`, Pass 2 at `:6380`, then overrides, then `if save_to_collection` at `:6529`). That second Gemini cost is accepted for v1.0.1 so the existing `override_*` fields on the saved document are forced to match the review, with no backend change (Q2: agent-only adapter first; a later save-only path that skips Gemini would need its own YES). That claim covers only those Form fields (year, denom, series, theme, mint, grade, metal, cost, storage, notes, grading service, cert). `Variety` is written at `main.py:6508` with no override Form field; `AI Estimated Value` (`:6509`) and `Numismatic Report` (`:6510`) also come from the second Gemini pass and can still change. T-P0-25 asserts `user_email` is present and each sent `override_*` equals the reviewed report.
- Switch `HardwareService.startScan`, `confirmFlip` and `addToCollection` to the existing local HTTPS routes (`/start-scan`, `/confirm-flip`, `/add-to-collection`) on `_activeBaseUrl`, **keeping the existing 2s/3s kick-off timeouts** (`probeTimeout` and pair are 2s at `hardware_service.dart:54, :125`; list/set-camera are 3s at `:264, :280` @f684). **Those routes are not synchronous through Gemini** (this answers the SAG Gemini CRITICAL on v1.0.1). At `f684c3cf`: `/start-scan` (`auto_capture.py:708-718`) starts `capture_worker` in a daemon thread (`:715-716`) and returns `{"status": "success"}` immediately; Gemini (`run_numista_report` today; this plan’s review `POST /api/identify_coin_photo` with `save_to_collection=False`) runs later in that worker’s `finally` (`:635-677`, call at `:648`), after the HTTP response has already been sent, while `status_message` is `"ANALYZING IMAGES..."` (`:636`). `/confirm-flip` (`:720-735`) only clears the flip flags and returns; it does not call identify. `/add-to-collection` (`:737-747`) starts `_process_coin_save` in a daemon thread (`:746`) and returns immediately `{"status": "success", "message": "Saving coin..."}`. Today `_process_coin_save` (`:841-846`) uploads to GCS and writes Firestore; this plan’s second identify (`save_to_collection=True` plus `override_*`) must also run **inside that background thread**, not inside the Flask handler. Implementation must **keep** this fire-and-return contract: do not wait for Gemini in the Flask handlers, and do not raise the Flutter HTTP timeouts to 35–45s. The 2s/3s timeouts only need to cover the kick-off POST. The website already polls `/get-status` every 500ms (`microscope_scan_screen.dart:126-128` @f684) and already disables Start while `isScanning` (`:648`) and Add to Collection while `_isSaving || _savedOk` (`:1176`). Keep those busy states. After the save kick-off’s immediate 200, leave `_isSaving` true until a later `/get-status` shows the background save finished (have `_process_coin_save` update the existing `capture_status["status_message"]` and put the saved id on the existing get-status / `last_report` payload; do not invent a new public route). Also add an in-flight guard in `startScan` / `addToCollection` so a second click cannot send a second POST while a scan or save is running (the agent already rejects a second `/start-scan` when `is_active` at `:713-714`). T-P0-27 covers this contract. Stop using the service-account Firestore command watcher as the **required** path. The watcher may remain as a fallback only if a key is present in a **dev** tree; production clean builds have no key, so the watcher must no-op without it (log a names-only warning, do not crash).
- Do not bundle or read `PCGS_ACCESS_TOKEN` or `GOOGLE_API_KEY` on the agent. PCGS enrichment stays on the server if that endpoint already does it; do not invent a new PCGS env var.
- `/pair-v2` is the production pair method, with a fresh token on each Scanner load and before each start-scan and save as specified in §4.2. The agent still keeps the token in memory only (`tray_agent.py:305-314`) and overwrites it on each `/pair-v2`.

**C3. New download location.**

- Do not reuse `gs://studio-9101802118-8c9a8-uploads/downloads/NumistaAgentSetup.exe`. Q3 (CoS): a **new non-public prefix** plus a **time-limited signed URL**. Exact bucket/prefix, the signed URL, and its expiry (date and time, America/New_York) are written on the Y-upload card. No upload happens in this plan. Setting `kCleanDesktopAgentInstallerUrl` after Y-upload is a new web commit and is **not** covered by Y-build; it takes **Y-build-2** (const only). Y-hosting, if used, deploys that Y-build-2 artifact.

### 4.4 Monday runbook (MF-4)

Monday 16 Nov can be a **local laptop preview** at `http://localhost:8080`. It does not need Y-upload or Y-hosting. Each mutating step still has its own YES in §10.

**Where the Windows exe is built.** This box is Linux. PyInstaller does not cross-compile `NumistaAgent.exe` / `NumistaAgentSetup.exe` for Windows. The clean installer is built on a **Windows** machine, running the same `build_agent.ps1` gate (before and after PyInstaller; delete the exe on failure) and then `makensis NumistaAgentSetup.nsi`. **Named host:** Eric’s EDS_Laptop, the same Windows laptop that served 8.18.16 from `C:\Users\ericd\Documents\Numista-Release-8.18.16` and ran FT-B. **Unverified this turn:** whether Python, PyInstaller, and NSIS (`makensis`) are installed there today. If Y-rebuild finds any of them missing, stop and report; do not try to build the exe on this Linux box. Other Windows hosts (a VM or CI runner) are possible and also unverified.

**How the web build gets onto the laptop.** The Flutter web build for `8.18.17+81820` can be made on this Linux box after Y-build (that is how 8.18.16 was produced and copied; the box Flutter toolchain was not re-checked this turn — unverified today). After Y-copy-preview, copy the verified `build/web` tree into a **new, empty** folder on EDS_Laptop (name written on that card; do not reuse the 8.18.16 folder), re-hash `main.dart.js` against the card, and serve it with a local static server at `http://localhost:8080`. This is a laptop file copy only: no GCS, no hosting deploy, no push to main.

**How the new source gets onto the laptop (before Y-rebuild).** Y-rebuild must copy the verified microscope-P0 branch (the new branch with the clean specs and the new `build_agent.ps1` gate; tree or tip SHA-256 written on that card) onto EDS_Laptop, and must run **only** that new `build_agent.ps1` from the copied tree. Do **not** run the old 14 Nov `build_agent.ps1` (that script still requires `.env` and has no fail-closed gate). Do not build from the 14 Nov tree.

**How the new exe gets onto the laptop.** If Y-rebuild runs on EDS_Laptop, the exe is already there. Install it only after **Y-install-local** (a local install, not Y-upload). If the exe were ever built on another Windows host, copy the hashed `NumistaAgentSetup.exe` onto EDS_Laptop as part of that same Y-install-local card. Do not use the quarantined public URL.

**Port-collision / old-agent interception check.** Before a Monday retry, and always before Y-install-local, check which process owns TCP 8443 and 5000 (process path, e.g. via `Get-NetTCPConnection`) and who answers `GET https://localhost:8443/` and `GET https://localhost:8443/get-status`. Today `/` returns `{"status": "online", "agent": "Numista.AI Hardware Agent", "version": "2.0", ...}` (`auto_capture.py:701-706` @f684). HardwareService probes 8443 then 5000, so an old listener on 8443 will intercept the new web. If both the old 14 Nov agent and a new exe could run, stop the old process first (do not uninstall it unless Y-uninstall-old is given) so the new web is not talking to the old agent. For Monday with the old agent only, confirm the running process is the 14 Nov install; that is expected. In the clean exe, bump the advertised `version` string so `/` or `/get-status` can tell the two apart (today both would say `"version": "2.0"`).

**Monday with the old 14 Nov agent still installed.** That agent has no device labels, does not persist `preferred_camera_idx`, does not autostart, and may still carry bundled secrets (Q6 / Y-uninstall-old is a later, separate YES; do not uninstall it on Monday without that YES). With **only the new web build** (workstreams A, B, C0) plus the old agent, this is explicitly a **manual-pick fallback**, not the full camera fix:

- The picker shows real names if the new agent is installed; with the old agent it shows "Camera N (name not available)" and Eric must pick the microscope by hand (T-P0-3 style). The new web still saves the chosen **index** in `SharedPreferences` and re-sends `/set-camera` on Scanner load, so a manual pick can survive a page refresh even with the old agent. It will not survive an agent restart until the new exe exists.
- Detection and the combined “can’t reach the agent” message (MF-1), Settings three-state, retries, and coming-soon download buttons all work in the new web against the old agent. The green pill still requires the old agent process to be running (Start menu; autostart is still off).
- FT-B: steps 1–3 unchanged; steps 4–5 depend on the agent process and the new status copy; step 7 (P0) is a **manual pick** of the microscope unless the new exe is installed; do not expect remembered labels or autostart. The FT-B script update must call out this old-agent manual-pick fallback explicitly.

With **new web + new exe** (Y-rebuild + Y-install-local): labels, prefer-microscope, remembered choice, autostart, combined status, and coming-soon (until Y-build-2 + a signed URL) all apply. Field Tester updates the FT-B script for whichever of those two setups is actually staged, after PREVIEW_READY, and must state when the staged setup is the manual-pick fallback.

---

## 5. Numbered tests (red-first)

Write the test first, see it fail on current `f684c3cf` / `ca4e3d33` behavior, then implement. Keep T1–T16 and the p7 microscope guard tests green. Use the existing `HardwareService.httpClientOverride` seam (`:47-52` @f684); no new dev dependencies for Flutter tests. Do not hit live Firestore, GCS, Stripe or network.

| ID | Name | Setup (red on current code) | Pass when |
|---|---|---|---|
| T-P0-1 | `list_cameras_includes_device_labels` | Agent fixture returns two devices, labels "Integrated Webcam" and "Jiusion USB Microscope" | JSON has `devices[].label`; Flutter dropdown shows those strings, not "Camera 1 (USB Microscope)" |
| T-P0-2 | `prefers_jiusion_label_over_index_zero` | Devices at 0="Integrated Webcam", 1="Jiusion …"; no saved pref | Auto-selects index 1 and POSTs `/set-camera` with `{"index": 1}` |
| T-P0-3 | `does_not_autoselect_index_zero_when_labels_ambiguous` | Only "Integrated Webcam" and "USB 2.0 Camera" with no brand | Dropdown required; no auto `/set-camera` to 0 |
| T-P0-4 | `remembers_choice_by_label_after_restart` | User picked "Tomlov …"; agent restart, indices swapped | Restores the Tomlov by label, not the old index |
| T-P0-5 | `set_camera_updates_active_in_list_response` | POST `/set-camera` index 2 | Subsequent `/list-cameras` has `active: 2` |
| T-P0-6 | `web_capture_requests_permission_before_relying_on_labels` | Fake `enumerateDevices` returns empty labels until a `getUserMedia` grant, then named devices | No `facingMode: 'environment'` on the first grant; after grant, microscope label is selected; saved `deviceId` reused next time |
| T-P0-7 | `web_capture_empty_labels_shows_allow_and_retry` | `enumerateDevices` stays label-less after grant | Shows the allow/retry copy; no crash; no invented names |
| T-P0-8 | `web_capture_cancel_or_refresh_never_blank` | Open Scanner offline card, open then cancel the webcam dialog; or `pumpWidget` a fresh Scanner | `microscope_checking` or a status/off/offline card is visible; body is not title-only |
| T-P0-9 | `settings_null_pref_runs_auto_enable` | Prefs without `microscope_enabled`; mock `/get-status` 200 | After opening Settings (or its loader), pref is true; switch on |
| T-P0-10 | `settings_null_pref_failed_probe_does_not_write_false` | Probe fails | Pref stays null; copy is "Not set up yet", not a silent off that blocks later auto-enable |
| T-P0-11 | `explicit_off_still_skips_probe` | Pref false | No localhost calls from Settings or Agent page (extends T13) |
| T-P0-12 | `diagnostics_unreachable_shows_combined_message` (**mock-only**) | MockClient raises a generic `ClientException` / "Failed to fetch" (the only failure Flutter web actually surfaces for cert, not-running, or a Chrome block). Do not inject a fake distinct TLS code and claim the browser can see it. | Combined unreachable copy is shown, including both causes (not running, or the browser doesn’t trust the local certificate yet), plus a control that opens `https://localhost:8443/get-status`. No assertion that cert and not-running are split. Preference-off and HTTP 200 remain separately tested by T-P0-11 and T-P0-13. |
| T-P0-13 | `online_pill_shows_active_base_url` | Probe succeeds on 8443 | Text contains `localhost:8443`, not a hard-coded `:5000` only |
| T-P0-14 | `retry_and_two_auto_retries` | First two probes fail, third succeeds | Three GETs to `/get-status`; then green status |
| T-P0-15 | `pair_uses_pair_v2_when_token_available` | Fake token; Agent online | POST `/pair-v2` body has `email` and `firebase_token` keys (assert keys only; do not print the token). Fallback to `/pair` if `/pair-v2` 404 |
| T-P0-24 | `fresh_token_sent_on_load_and_before_scan_or_save` (MF-2) | `HttpAuthClient.tokenProviderOverride` is widened (this plan authorizes it) to `Future<String?> Function({bool forceRefresh})`, or a thin wrapper of that type (`http_auth_client.dart:15, 21-31`). The mock first returns token A, then token B (rotated / expired), and records the `forceRefresh` flag. Load Scanner, then start-scan, then a 401 on save. | `/pair-v2` (or the Bearer on `/api/identify_coin_photo`) is sent again with token B after rotation; the mock was called with `forceRefresh: false` on load and before the first start-scan, and with `forceRefresh: true` after the 401; the token value is never logged or printed (assert keys / header presence only). |
| T-P0-16 | `download_button_coming_soon_when_url_null` | Default const null | "coming soon" copy visible; the quarantined `storage.googleapis.com/.../NumistaAgentSetup.exe` URL is not launched (widget test + source audit) |
| T-P0-17 | `start_scan_uses_local_https_not_firestore` | MockClient; no Firestore fake | `startScan()` POSTs `/start-scan` on `_activeBaseUrl`; no `commands/` write in this method |
| T-P0-18 | `identify_coin_import_does_not_raise_without_google_api_key` | Agent unit test with those env names unset | Import of `identify_coin` does not raise `EnvironmentError` |
| T-P0-19 | `agent_save_posts_identify_coin_photo_with_bearer` | Fake local images; fake token | Review call (`save_to_collection=False`) and save call both include `Authorization`; no `from_service_account_file` / `from_service_account_json` in that path |
| T-P0-25 | `save_sends_user_email_and_reviewed_overrides` (MF-3) | Review report has year, denom, series, theme, mint, grade, metal, cost, storage, notes | The `save_to_collection=True` request includes Form `user_email` and `override_year`, `override_denom`, `override_series`, `override_theme`, `override_mint`, `override_grade`, `override_metal`, `override_cost`, `override_storage`, `override_notes` equal to the reviewed report (plus `override_grading_service` / `override_cert_number` when those reviewed values exist). |
| T-P0-20 | `build_gate_fails_if_env_or_key_in_datas` (red first on today's spec) | Plant a dummy `.env` or `serviceAccountKey.json.json` in a temp spec / datas list; a dummy `dist\NumistaAgent.exe` exists | Gate exit 1; output lists **names only**; the dummy exe has been deleted |
| T-P0-21 | `build_gate_passes_clean_datas` | Spec without those files; dummy exe | Gate exit 0 |
| T-P0-22 | `specs_and_ps1_no_longer_require_env` | Source audit of both specs, `build_agent.ps1`, and `installer.nsi` | No `_datas` entry for `.env` or `serviceAccountKey.json.json`; `.env` not in `$required`; `installer.nsi` can no longer emit `OutFile "NumistaAgentSetup.exe"` |
| T-P0-26 | `camera_index_not_list_order_when_labels_misaligned` (A3) | `devices[]` list order is not CAP_DSHOW index order (e.g. list item 0 has `index: 2`, label "Jiusion …") | The UI and `/set-camera` use `index: 2`, not `0`. |
| T-P0-27 | `local_start_and_save_return_before_identify_ui_stays_busy` (Gemini CRITICAL) | Mock agent: `/start-scan` and `/add-to-collection` return 200 immediately; `/get-status` stays `is_active` / analyzing, then later complete; a second Start or Save click is attempted while busy | The kick-off POST finishes inside the existing 2s/3s timeout and is not left open for Gemini; the UI stays in a busy/progress state and the Start / Add buttons stay disabled; no second POST is sent until status shows complete. |
| T-P0-23 | `T1_T16_and_p7_guards_still_pass` | Full existing microscope test files | All previously passing cases stay green |

Python tests for the agent live next to the hardware tree (new file, e.g. `numista_hardware/tests/test_microscope_p0.py`) and must not import or open a real `.env`.

---

## 6. Commits, branch, rollout

Recommended branch (local only, after the build YES): `hotfix/microscope-p0` from `f684c3cf`. Never push to `main` (`9f04550a`).

| Commit | Scope |
|---|---|
| C1 | Workstream A: agent labels + preference + web enumerateDevices picker + tests T-P0-1…8 |
| C2 | Workstream B: detection, Settings three-state, combined unreachable message, retries, `/pair-v2` with fresh token, pill URL + T-P0-9…15, T-P0-24 |
| C3 | Workstream C0: coming-soon download buttons + T-P0-16 |
| C4 | Workstream C1–C2: specs, build gate (delete exe on fail), retire `installer.nsi`, no import crash, local HTTPS start/save, identify + reviewed `override_*` + T-P0-17…22, T-P0-25, T-P0-26 |
| C5 | Workstream C3 packaging only after the rebuild YES: NSI autostart, remove old `CN=localhost` cert, installer version bump, release notes. No upload in the commit. |

Rollout is the Monday runbook in §4.4: (1) Y-build local web of C1–C3; (2) Y-copy-preview onto EDS_Laptop at `http://localhost:8080`; (3) optional Y-rebuild on Windows + Y-install-local; (4) later Y-upload (signed URL + expiry on the card); (5) Y-build-2 sets the const; (6) Y-hosting only if the retry must be on the live site, and that card lists all 15 commits since `ca4e3d33`. Field Tester updates FT-B after PREVIEW_READY for the setup actually staged.

Version: `8.18.17+81820` (Q4, CoS decision), and keep the "version in constants matches pubspec" test (T16 style).

---

## 7. Rollback

- **Website:** revert the hosting release to the previously live Hosting version (the 11 Nov microscope plan used live version `a6229510a8ccfce6` as the rollback target; confirm the then-current ID at deploy time — Q5). Coming-soon const can be re-nulled without restoring the quarantined URL.
- **Installer:** leave the new object in place but unused; do not restore public access to the quarantined `downloads/NumistaAgentSetup.exe`. Uninstall is already in the NSI (`NumistaAgentSetup.nsi:118-146`).
- **Agent on a machine:** Start-menu Uninstall; user config under `%APPDATA%\NumistaAI\` is kept by design (`:142-144`).
- **Git:** delete the local branch; nothing was pushed to main.

---

## 8. Risks

- Label lists can mis-rank unusual devices. Mitigation: never auto-pick index 0 when the name is unclear; always offer a list; remember a manual choice by label.
- Windows device names may be empty or locale-specific. Mitigation: T-P0-1/3/7; user-visible "name not available."
- Switching start/save off the Firestore watcher is a behavior change. Mitigation: local routes already exist and are CORS-enabled; tests T-P0-17; keep a dev-only watcher fallback.
- `/api/identify_coin_photo` timeout (existing 28s cap in `main.py:6271`) may feel slower than a local key. Mitigation: keep the existing Scanner progress copy (`ANALYZING IMAGES...` at `auto_capture.py:636`) and the 500ms `/get-status` poll; do **not** raise the Flutter kick-off timeouts to 35–45s — those routes return before Gemini runs (§4.3 C2, E48). A confirm-save still makes a second request to that endpoint, so Gemini may run twice; `override_*` keeps those reviewed fields matched to the review (MF-3). `Variety` (`main.py:6508`), AI estimated value (`:6509`) and the numismatic report (`:6510`) have no `override_*` field and can still change on the second pass. A save-only path that skips the second Gemini run needs its own backend YES (Q2).
- Chrome private-network permission on **live** `numista.ai` (the 14 Nov run was localhost). Mitigation: keep the Allow sentence and Retry; CSP already has `:8443` at `f684c3cf`.
- Monday 16 Nov is the next calendar day after this plan date (15 Nov). CoS + SAG + YES + build may not all fit. Mitigation: the §4.4 runbook allows a local 8.18.17 preview with the new web and, if needed, the old 14 Nov agent (manual camera pick); do not re-open the quarantined public URL as a shortcut.
- Overlap with paused SECRETS v1.0.1 (installer, key rotation). This ticket owns the clean installer and coming-soon buttons. Secret **rotation** of already-exposed keys stays on SECRETS (names only there too) and is not performed by this plan.
- The old installer Eric already ran on 14 Nov may still be on the laptop and still contains bundled secrets. This plan does not uninstall it without a YES. Q6.

---

## 9. Open questions — decided (CoS, under t2734u)

None of these is a build, deploy, spend or post. They are closed for this plan.

| ID | Decision |
|---|---|
| Q1 | Build base = `f684c3cf37a50bd79ae15f95cd2e6331b3e94509`. Every Y-hosting card must state that it ships all 15 commits since `ca4e3d33` (list in §1 and on the card in §10). |
| Q2 | Agent-only adapter first. Any backend change needs its own YES. |
| Q3 | New non-public prefix plus a time-limited signed URL. Never the old object. Exact bucket, signed URL and expiry go on the Y-upload card. |
| Q4 | `8.18.17+81820`. |
| Q5 | Read-only check of the live Hosting version ID at Y-hosting time. |
| Q6 | A separate later YES (Y-uninstall-old), as planned. The new installer also removes the old `CN=localhost` Root cert (A5). |
| Q7 | Autostart on, with the tray toggle kept. |

---

## 10. Exact Eric YES lines (one per mutating step)

No YES is requested by this document itself. When a step is actually ready, the ask must be this text (or CoS's tightened wording), one card at a time.

**Y-build (local only):**
> YES build microscope-P0 locally from tip f684c3cf37a50bd79ae15f95cd2e6331b3e94509, on a local branch, run the planned tests, and make a local web build of version 8.18.17+81820 for a laptop preview. No push, no deploy, no Firestore/rules/Stripe/GCS/Firebase changes, no push to main 9f04550a, and do not include c547b7a0 (hold 74611e05).

**Y-copy-preview (laptop file copy only):**
> YES copy the already-built microscope-P0 web folder (SHA and main.dart.js hash on the card) to a new empty folder on my EDS_Laptop and serve it at http://localhost:8080 for the Monday retry. Do not reuse the 8.18.16 folder. No hosting deploy, no GCS upload, no push to main.

**Y-rebuild (clean installer exe, on Windows):**
> YES copy the verified microscope-P0 branch source (clean specs and the new build_agent.ps1, SHA-256 of the copied tree or the branch tip written on the card) onto my Windows EDS_Laptop (not the 14 Nov tree, and not the Linux box), then rebuild NumistaAgentSetup.exe from that copied source with the clean specs and the build-time secret gate (fail and delete the exe if any .env or key file is in the bundle). Do not run the 14 Nov build_agent.ps1 (that script still requires .env and has no fail-closed gate). Generate the localhost certificate on first run; remove the old CN=localhost cert from the Windows user Root store before trusting the new one; do not bundle .env, serviceAccountKey*.json, or localhost.key. If Python, PyInstaller or NSIS is missing on that laptop, stop and report. No upload and no public link yet.

**Y-install-local (laptop only, no upload):**
> YES install the clean NumistaAgentSetup.exe (SHA-256 on the card), built under Y-rebuild, onto my EDS_Laptop for the Monday retry. Do not upload it and do not publish a public link.

**Y-upload (new location only):**
> YES upload the clean NumistaAgentSetup.exe (SHA-256 to be written on the card) to the agreed new non-public prefix (exact bucket and object path to be written on this card). Mint a time-limited signed download URL, and write the exact URL and its expiry (date and time, America/New_York) on this card. Do not restore public access to gs://studio-9101802118-8c9a8-uploads/downloads/NumistaAgentSetup.exe. This YES does not change the in-app download button (that is Y-build-2). No website deploy in this YES.

**Y-build-2 (const only):**
> YES rebuild the microscope-P0 web app only to set kCleanDesktopAgentInstallerUrl to the signed URL from Y-upload (expiry as written on that card). Local web build only. No other feature changes, no push to main 9f04550a, no hosting deploy in this YES.

**Y-hosting (optional, only if the retry is on the live site):**
> YES deploy hosting of the already-built microscope-P0 web build (SHA and main.dart.js hash on the card; this is the Y-build-2 artifact if a signed installer URL is in the app) to Firebase Hosting. This build is from tip f684c3cf37a50bd79ae15f95cd2e6331b3e94509 and ships all 15 commits since ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307: df4eb7d8 (catalog NET-747/768), 2a7317e1 (restore 4 Nov live files), d587d025 (microscope restore), 21bde531 (SILVER-EAGLE-MELT), 4eebc0ac (B4), e53b550d (B7), 4f738654 (B6), 03b55599 (B3), f13cd369 (B5), a1f520cc (B2), 9eb22ede (B1), c35bd3ed (B8), c05a5e7b (B9), 4de7adf3 (B12), f684c3cf (8.18.16 release notes). This YES lifts hold 41b8bd5f for this one Hosting deploy only. Firestore, rules, backend, Stripe and main stay held. Hold 74611e05 stays in force: never deploy c547b7a0. No push to main 9f04550a. If a post-deploy check fails, roll back at once to the then-current live version (Q5, read-only check at this time).

**Y-uninstall-old (later, Q6):**
> YES uninstall the 14 Nov Numista Agent on my laptop and install only the clean build.

---

## 11. Evidence appendix

Worktree: `/workspace/microscope-p0/wt-ca4e3d33` at `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307`. Evidence files: `/workspace/microscope-p0/evidence/E0`…`E50`. Commands were read-only `git worktree add --detach`, `git show`, `git log`, `git grep`, `git diff`, `git ls-tree`, `git merge-base`, `openssl x509 -noout` on the public cert, and name-only greps. The main checkout was not used as a working tree.

| ID | Command (short) | Result |
|---|---|---|
| E0 | `git rev-parse` / `git log -1` in the worktree | `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307`, 3 Nov 2026 6:00:05 PM ET, `chore: auto-backup 2026-11-03 18:00` |
| E1–E2 | `git ls-tree` name inventory | Agent/camera files as listed in §1; tests at `numista_mobile/test/usb_microscope_restore_test.dart` only on `f684c3cf` |
| E3, E25 | Names-only list of secret-shaped paths and `os.getenv` / `load_dotenv` names | Tracked in git under `numista_hardware`: `localhost.crt` only. Env **names** in agent code: `GOOGLE_API_KEY`, `PCGS_ACCESS_TOKEN`, plus `APPDATA` / `LOCALAPPDATA` / `OPENCV_VIDEOIO_LOG_LEVEL`. `.env`, `localhost.key`, `serviceAccountKey.json.json` are not tracked |
| E4–E7 | greps and entry points | Web `getUserMedia` only in `camera_capture_service_web.dart:42`; Scanner also calls `CameraCaptureService.capturePhoto`; hub "USB Microscope Scanner" tile is `@f684` `add_coins_hub.dart:801-824` |
| E8, E8c | `hardware_service.dart` at both SHAs | Default pref false; @f684 adds `probeAgent` / `autoEnableIfAgentFound`; guarded methods still short-circuit when pref is off/null |
| E10–E11 | Scanner init/build and web capture | Offline card WebRTC button; hard-coded camera labels; `facingMode: 'environment'` |
| E15–E16 | Agent download diagnostics and Settings | Disconnected copy; SSL inferred from a successful GET; Settings uses `isMicroscopeConfigured` only |
| E17–E20 | `auto_capture.py`, `find_camera.py`, `tray_agent.py` | CORS list + `allow_private_network=True`; search order `[1,2,0]`; list-cameras indices only; bundled `.env` and SA key paths; ports 8443 then 5000 |
| E21b | Tight identifier grep | Brand names only in comments/UI; no VID/PID table |
| E22–E24 | Both specs and `build_agent.ps1` | `.env` and `serviceAccountKey.json.json` bundled/required; no fail-if-present gate |
| E26, E35, E37 | `/pair-v2` and autostart | Token accepted and stored, never used; NSI autostart commented out; tray toggle only |
| E27, E27b | `install_cert.py` / public cert metadata | Generates 10-year localhost cert with SAN; bundled cert 14 Jun 2026–11 Jun 2036, `CN=localhost`, SAN DNS:localhost + IP:127.0.0.1 |
| E28 | Ancestry | `ca4e3d33` ⊂ `f684c3cf`; `c547b7a0` ⊄ `f684c3cf` |
| E29, E36 | Tests | T1–T16 @f684; p7 guards at ca4e when pref is false |
| E30 | `firebase.json` CSP | ca4e connect-src has `https://localhost:5000` only; f684 also has `https://localhost:8443` |
| E31, E38–E41 | identify + routes | `identify_coin.py:16-18` raises without `GOOGLE_API_KEY`; `POST /api/identify_coin_photo` at `main.py:6233`; local `/start-scan` etc. still present |
| FT-B | Result + script files under `/workspace/combined-release/` | Overall FAIL, P0 camera, P1 detection, installer 404 |
| E42 | `git log --reverse --format='%H %ci %s' ca4e3d33..f684c3cf` | 15 commits, listed in §1; count 15 |
| E43–E44 | `git show ca4e3d33:numista_backend/main.py` (same Form fields at f684c3cf) | `user_email` at `:6235`; `override_year`, `override_denom`, `override_series`, `override_theme`, `override_mint`, `override_grade`, `override_metal`, `override_cost`, `override_storage`, `override_notes`, `override_grading_service`, `override_cert_number` at `:6239-6251`, applied at `:6432-6512`; Gemini Pass 1/2 still run before that; `save_to_collection` at `:6529` |
| E45 | `git show f684c3cf:numista_hardware/installer.nsi`; diff vs ca4e3d33 is empty | `OutFile "NumistaAgentSetup.exe"` at `:20`; `PRODUCT_EXE` is `numista-agent.exe`; no autostart write |
| E46 | `build_agent.ps1:88-116` | Line 110 only prints `makensis NumistaAgentSetup.nsi`; output exe is `dist\NumistaAgent.exe` |
| E47 | `git grep getIdToken` @f684; `http_auth_client.dart:21-31` | Existing `HttpAuthClient.getIdToken({bool forceRefresh = false})` calls `user.getIdToken(forceRefresh)`; `tokenProviderOverride` at `:15` is `Future<String?> Function()` and is called as `tokenProviderOverride!()` with no arguments at `:22-23` |
| E48 | `git show f684c3cf:numista_hardware/auto_capture.py` lines 708–747 | `/start-scan` starts `capture_worker` in a thread and returns immediately (`:715-718`); `/confirm-flip` only clears flags (`:720-735`); `/add-to-collection` starts `_process_coin_save` in a thread and returns immediately (`:746-747`) |
| E48b | same file `:635-677`, `:841-846` | Gemini `run_numista_report` is inside `capture_worker`’s `finally` at `:648`, after `"ANALYZING IMAGES..."` at `:636`. `_process_coin_save` docstring (`:841-846`) is GCS upload + Firestore write, not identify |
| E49 | `hardware_service.dart` @f684 | `probeTimeout` 2s at `:54`; pair 2s at `:125`; list/set-camera 3s at `:264, :280`. Current `startScan` / `confirmFlip` / `addToCollection` (`:141-185, :240-255`) are Firestore writes and have no HTTP timeout |
| E50 | `microscope_scan_screen.dart` @f684 | `_startPolling` every 500ms at `:126-128`; Start disabled while `isScanning` at `:648`; Add disabled while `_isSaving` or `_savedOk` at `:1176` |

v1.0.1 also re-hashed the CoS score file this turn: `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7`.

v1.0.2 re-hashed the parent v1.0.1 plan this turn (`a9b16e31…f36432`), the SAG Grok review (`9d630902…eaba06`), the SAG Gemini review (`dc816ee8…40f8`), and the CoS 98 score (`53d2a2c7…f533cb`).

### v1.0.2 closure (review item → section → evidence)

| Item | Closed in | Evidence |
|---|---|---|
| Gemini CRITICAL (timeouts): routes synchronous? | §4.3 C2, T-P0-27, §8 | E48, E48b, E49, E50. Routes return immediately; keep 2s/3s kick-off timeouts; do not raise to 35–45s |
| `tokenProviderOverride` / `forceRefresh` seam | §4.2, T-P0-24 | E47. Widening to `Future<String?> Function({bool forceRefresh})` (or a thin wrapper) is authorized; T-P0-24 asserts the flag |
| FT-B old-agent case is a manual-pick fallback | §2, §4.4 | FT-B result file; script update must say so plainly |
| Port-collision / old-agent interception check | §4.4 | E17–E20 (8443 then 5000); `/` version at `auto_capture.py:701-706` @f684 (E48 context) |
| VID/PID fallback as a named follow-up | §4.1, §12 item 5 | E21b. Tracked as FOLLOW-UP-VIDPID; not in this P0 |
| CoS 98: new-branch source onto the laptop; do not run the 14 Nov `build_agent.ps1` | §4.4, Y-rebuild card in §10 | CoS 98 A1 |
| CoS 98: “forced to match the review” covers `override_*` only | §4.3 C2, §8 | E43–E44; `Variety` / AI value / report at `main.py:6508-6510` |
| Broken §1 table rows after the 15-commit list | §1 | CoS 98 A6 / SAG Grok cosmetic note |

---

## 12. Blockers and limits

1. **The cited Code Reviewer report was not on this box** (`/workspace/idor-review-20261112/AGENT_INSTALLER_EXPOSURE_CHECK_20261112.md`). Bundling is confirmed directly from `NumistaAgent.spec:32-34`, `numista-agent.spec:22-24`, `build_agent.ps1`, and `tray_agent.py` / `auto_capture.py` path names. CoS's earlier summary (public ~140 days, possible key `7af45f7e`, active key `f2eb11c2`) was not re-verified here; rotation of those keys is out of scope for this plan (SECRETS).
2. **GCS was not queried**, per the plan-only rule, so the 404 on the public installer is taken from the FT-B result and Eric's 14 Nov quarantine YES, not re-checked.
3. **Eric's 14 Nov notes folder** on the laptop was not opened (laptop offline; FT already relayed the outcome).
4. **Monday's calendar risk** is real: this plan still needs CoS ≥ 95, SAG ≥ 95, and Eric's Y-build before any compile. A local preview of workstreams A, B and C0 can proceed without Y-upload or Y-hosting, including against the old 14 Nov agent with a manual camera pick (§4.4). Re-publishing the quarantined exe is not an allowed shortcut. Building the Windows exe on this Linux box is not possible.
5. **No USB VID/PID data in the repo.** Preference is by label heuristics plus a user-visible list (Q-level honesty in §3.1). A Windows VID/PID fallback is the named follow-up **FOLLOW-UP-VIDPID** in §4.1, not part of this P0.

---

*End of PLAN MICROSCOPE-P0 v1.0.2. Plan only.*
<<<END ARTIFACT id=A1>>>

## A2 — CoS score v1.0.2 — 100/100 PASS (supplement; not binding)

<<<BEGIN ARTIFACT id=A2 sha256=0adaccf89d3fc30bfa5ff53023e97a87b207d6fb9c658c8d14e517c6f1b9f7e9 bytes=11682 lines=83 path=/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.2_100_PASS_20261115.md>>>
# CoS SCORE — MICROSCOPE-P0 v1.0.2 — 100/100 — PASS — 15 Nov 2026

**Scored:** `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.2_CODE-WRITING_20261115.md`, SHA-256 `78944c581a98780c8e13f20e8d2cfe1ca8e4b7190873299bf5f4a4109873641f` (re-hashed this turn, matches the writer's figure), 70,681 B, 415 lines, read in full.
**Diff:** `/workspace/microscope-p0/DIFF_v1.0.1_to_v1.0.2.patch`, SHA-256 `e829d9b876dc8496f9442758353ca90c64d14fe21ef6481f43f426d20d338348` (re-hashed, matches), 39,494 B, 14 hunks, read in full.
**Parent plan:** `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md`, SHA-256 `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432` (re-hashed, matches).
**Prior CoS score:** `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.1_98_PASS_20261115.md`, SHA-256 `53d2a2c76856d7d85a31110817083756c2ab4d9be9060f24d9a3067d60f533cb` (re-hashed, matches).
**v1.0.1 SAG reviews (read in full):** Grok 97 PASS `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GROK_97_PASS_20261115.md`, SHA-256 `9d6309029b5d96bfea039d28dec5e20086407d47211ccc39029a936041eaba06`; Gemini 88 REVISE `/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GEMINI_88_REVISE_20261115.md`, SHA-256 `dc816ee8a9a58ab538260cdae4cbc2bf0de036f8e978331355a15348b96d40f8`.
**Gate:** PASS needs 95 or higher. Only material defects count. **Result: 100, PASS.** No material defects. The v1.0.1 residuals that kept the prior CoS score at 98 are closed. Gemini's CRITICAL timeout finding is **closed by evidence**, not by raising Flutter timeouts. Plan only. Nothing was built, pushed, deployed or uploaded.
**Security:** No `.env`, key or service-account file was opened. Greps were names-only. The installer was not downloaded or opened. `GOOGLE_APPLICATION_CREDENTIALS` was not read. Research was read-only `git show` / `git log` / `git merge-base` / `git ls-tree` against `/workspace/microscope-p0/wt-ca4e3d33` (HEAD still `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307`).

## 1. Verification

**Patch reproduces v1.0.2 from v1.0.1.** In a temp directory, `patch -p0` applied all 14 hunks to a copy of the v1.0.1 plan (exit 0). The patched file is byte-identical to the submitted v1.0.2 plan (same SHA-256 `78944c58…73641f`, `cmp` identical).

**f684c3cf exists and the holds stay out.** Ancestry, checked with `git merge-base --is-ancestor X f684c3cf37a50bd79ae15f95cd2e6331b3e94509`:

| Commit | Ancestor of f684c3cf? |
|---|---|
| ca4e3d33 | YES (exit 0), 15 commits in `ca4e3d33..f684c3cf` |
| c547b7a0 | NO (exit 1) |
| a3d7dca2 | NO (exit 1) |
| c294fd3c | NO (exit 1) |
| 76ffca1a | NO (exit 1) |

The 15 commits in §1 still match `git log --reverse --format='%H' ca4e3d33..f684c3cf`. Code-writing base remains `f684c3cf` (Q1). No push, deploy or main. Held commits stay out.

**Parent and review hashes cited in the v1.0.2 header all re-hash this turn and match.**

## 2. Timeout verdict (Gemini CRITICAL) — closed by evidence

Gemini's 88 REVISE turned on one CRITICAL: that switching `HardwareService.startScan`, `confirmFlip` and `addToCollection` to the local HTTPS routes, while keeping the existing 2s/3s Flutter timeouts and while identify can take up to 28s, would make every production scan fail, because the routes were assumed to wait synchronously for Gemini. The recommended fix was to raise those timeouts to 35–45s.

**That assumption is wrong.** Independent read-only inspection of `numista_hardware/auto_capture.py` and `numista_mobile/lib/services/hardware_service.dart` at `f684c3cf` confirms the routes are fire-and-return, and that no Flutter code waits synchronously for identify.

**Agent routes at `f684c3cf` (`auto_capture.py`):**

- `/start-scan` (`:708-718`) starts `capture_worker` in a daemon thread (`:715-716`) and returns `{"status": "success"}` immediately (`:718`). It does not call identify.
- Identify runs later, after both sides are captured, in that worker's `finally`: `status_message` is set to `"ANALYZING IMAGES..."` at `:636`, and `run_numista_report` is called at `:648` (block `:635-677`). That work happens after the HTTP response has already been sent.
- `/confirm-flip` (`:720-735`) only clears `waiting_for_flip` and `flip_timer_start_ts` and returns. It does not call identify.
- `/add-to-collection` (`:737-747`) starts `_process_coin_save` in a daemon thread (`:746`) and returns immediately `{"status": "success", "message": "Saving coin..."}` (`:747`).
- `_process_coin_save` (`:841-943`, docstring `:841-846`) uploads to GCS and writes Firestore. There is no `identify`, `run_numista_report`, or Gemini call in that function today.
- `/get-status` (`:761-783`) returns a `capture_status` snapshot. Its docstring says it is polled every 500ms by the Flutter app.

**Flutter at `f684c3cf`:**

- `HardwareService.startScan` (`:141-156`), `confirmFlip` (`:240-255`) and `addToCollection` (`:162-185`) are Firestore command writes today and have no HTTP timeout (E49 is accurate). The plan switches those three methods to the local HTTPS routes and applies the existing short kick-off timeouts (`probeTimeout` and pair are 2s at `:54, :125`; list/set-camera are 3s at `:264, :280`).
- No method in `HardwareService` waits on identify. Live progress is `getStatus()` (`:190-209`), a 2s GET of `/get-status`.
- The Scanner already polls that status every 500ms (`microscope_scan_screen.dart:126-128`), disables Start while `isScanning` (`:648`), and disables Add to Collection while `_isSaving || _savedOk` (`:1176`).

**What v1.0.2 requires, and why it is sufficient:** keep the 2s/3s kick-off timeouts; do **not** raise them to 35–45s; keep the fire-and-return contract in the Flask handlers; run this plan's review identify (`POST /api/identify_coin_photo`, `save_to_collection=False`) in the worker's `finally`, as today; run the second identify (`save_to_collection=True` plus `override_*`) **inside** the `_process_coin_save` background thread, not in the Flask handler; after the save kick-off's immediate 200, leave `_isSaving` true until a later `/get-status` shows the save finished; add an in-flight guard so a second Start or Save click cannot POST again while busy; cover this with **T-P0-27**. That is the correct close. Raising the kick-off timeouts would have been the wrong fix.

## 3. Required checks

| Check | Result |
|---|---|
| Seam widening and T-P0-24 | PASS. §4.2 explicitly authorizes widening `HttpAuthClient.tokenProviderOverride` (`http_auth_client.dart:15`, today `Future<String?> Function()`, invoked as `tokenProviderOverride!()` with no arguments at `:22-23`) to `Future<String?> Function({bool forceRefresh})`, or a thin wrapper. `getIdToken` must pass `forceRefresh` into the override. T-P0-24 asserts `forceRefresh: false` on load and before the first start-scan, and `forceRefresh: true` after a 401. Closes Gemini's MODERATE, Grok's MINOR 1, and CoS 98 A3. |
| T-P0-27 and the in-flight guard | PASS. The test and the §4.3 C2 prose require an immediate 200 inside the 2s/3s timeout, a busy UI until `/get-status` shows complete, disabled Start / Add buttons, and no second POST while busy. The agent already rejects a second `/start-scan` when `is_active` (`:713-714`). See advisory A1 on an extra agent-side unit test. |
| FT-B manual-pick note | PASS. §2 and §4.4 state that the Monday path with the new web and the old 14 Nov agent is a **manual-pick fallback**, not the full label / remember / autostart fix. The FT-B script update must say that plainly. Closes Grok's MINOR 2. |
| :8443 collision and old-agent check | PASS. §4.4 requires a check of which process owns TCP 8443 and 5000, and who answers `GET /` and `GET /get-status`, before a Monday retry and always before Y-install-local. If both the old and new agents could run, stop the old process first (do not uninstall it without Y-uninstall-old). For Monday with the old agent only, confirm the running process is the 14 Nov install. Addresses Gemini's port-collision MINOR. |
| Version bump | PASS. The clean exe must bump the advertised `version` string so `/` or `/get-status` can tell the two agents apart (today `/` returns `"version": "2.0"` at `auto_capture.py:701-706`). See advisory A2: the new string is not named. |
| FOLLOW-UP-VIDPID | PASS. Named in §4.1 and §12 item 5. Not part of this P0. Closes Gemini's VID/PID MINOR. |
| §1 table | PASS. The leftover rows after the 15-commit list now have a header (`Item / Value / How verified`). Closes CoS 98 A6 and Grok's cosmetic note. |
| Folded CoS 98 advisories | PASS. Y-rebuild now copies the verified new-branch source onto EDS_Laptop and forbids running the 14 Nov `build_agent.ps1` (§4.4 and the tightened §10 card). “Forced to match the review” is limited to the existing `override_*` fields; `Variety` (`main.py:6508`), `AI Estimated Value` (`:6509`) and `Numismatic Report` (`:6510`) have no override Form field and can still change. Independently confirmed at `f684c3cf`. |

**Prior MF closures and other v1.0.1 design are unchanged** (diff-only errata; remaining v1.0.1 text was not rewritten). MF-1 (combined unreachable message, T-P0-12 mock-only), MF-2 (fresh token on load and before start/save, 401 re-pair), MF-3 (second identify with `user_email` and `override_*`, no backend YES), and MF-4 (Monday runbook) all still hold and are strengthened where the errata touches them. Holds, Q1–Q7, coming-soon buttons, and the fail-closed installer gate are unchanged.

## 4. Material findings

None.

## 5. Advisories (non-scoring; do not require REVISE)

- **A1.** T-P0-27 is specified against a **mock agent** that already returns 200 immediately. That covers the Flutter kick-off timeout, the busy UI, and the in-flight guard. The fire-and-return contract for the real Flask handlers is required in §4.3 C2 prose, but is not also a named agent-side unit test. At implementation, add one in `numista_hardware/tests/` that the real `/start-scan` and `/add-to-collection` handlers return before identify runs (for example, a slow fake identify still yields an immediate 200, with identify observed only in the worker / save thread). Also add T-P0-27 to the C4 test list in §6 (C4 already owns local HTTPS start/save; the table currently lists T-P0-17…22, T-P0-25, T-P0-26 and omits T-P0-27).
- **A2.** The clean-exe version bump is required, but the new advertised string is not named (today `"2.0"`). Pick a value at implementation (for example `2.1` or a string that includes `8.18.17`) and assert it in the port-collision check. `/get-status` does not return `version` today; bumping `/` is enough under the plan's “`/` or `/get-status`” wording.
- **A3.** Pre-existing, unchanged, and still non-scoring: `tray_agent.py:305-314` is exact at `ca4e3d33` and a few lines earlier at `f684c3cf` (CoS 98 A4); leftover `load_dotenv()` / quiet `PCGSService` no-op (CoS 98 A5); the Chrome Allow sentence at `microscope_scan_screen.dart:357` @f684 actually says “let numista.ai connect…”, not “this site” (CoS 98 A7). One leftover phrase in §4.3 C2 still says the second Gemini cost is “accepted for v1.0.1.”

## 6. SAG before the first build YES

**Yes. A full-plan SAG of v1.0.2 is required before any Y-build (or later) YES.** v1.0.1 already had SAG Grok 97 PASS, but SAG Gemini scored 88 REVISE on a finding that would have been material if it had been true. This errata answers that finding with evidence and closes the other review items, so both reviewers should re-score the whole v1.0.2 plan, not only the diff. Do not present Y-build until SAG scores 95 or higher, with no CRITICAL finding.

---

*End of CoS SCORE MICROSCOPE-P0 v1.0.2. 100 PASS. Plan only.*
<<<END ARTIFACT id=A2>>>

## A3 — SAG Grok review of v1.0.1 — 97/100 PASS (prior review; context only)

<<<BEGIN ARTIFACT id=A3 sha256=9d6309029b5d96bfea039d28dec5e20086407d47211ccc39029a936041eaba06 bytes=4742 lines=91 path=/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GROK_97_PASS_20261115.md>>>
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
<<<END ARTIFACT id=A3>>>

## A4 — SAG Gemini review of v1.0.1 — 88/100 REVISE (prior review; context only)

<<<BEGIN ARTIFACT id=A4 sha256=dc816ee8a9a58ab538260cdae4cbc2bf0de036f8e978331355a15348b96d40f8 bytes=3677 lines=31 path=/workspace/microscope-p0/sag/SAG_REVIEW_MICROSCOPE-P0_v1.0.1_GEMINI_88_REVISE_20261115.md>>>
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
I confirm I have read and evaluated the entirety of artifact A1 (386 lines, 59765 bytes), independently of the previous v1.0 score and v1.0.1 diff. The fixed product decisions and context from the 14 Nov test were strictly honored. No execution, build, or deploy permission is granted by this review.<<<END ARTIFACT id=A4>>>
