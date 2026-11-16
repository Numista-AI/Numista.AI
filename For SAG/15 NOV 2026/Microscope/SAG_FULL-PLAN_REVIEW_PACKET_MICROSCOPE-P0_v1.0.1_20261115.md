# SAG MANUAL FULL-PLAN REVIEW PACKET — MICROSCOPE-P0 v1.0.1

Prepared 2026-11-15 (America/New_York) by a documentation-only packet preparer. The preparer is not a plan writer, not a gate and not a scorer. This is a local file for manual upload by the owner into a fresh chat; nothing has been submitted anywhere. No installer, `.env`, or key file is attached or needed.

## 1. Purpose and exact artifact under review
- **Purpose:** an independent full-plan SAG review of the MICROSCOPE-P0 plan v1.0.1.
- **Exact artifact under review:** A1, `PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md`, SHA-256 `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432`, 59765 bytes, 386 lines. Line anchors (L#) refer to A1's own lines (line 1 = first line after A1's BEGIN marker).
- **Review type:** a fresh, independent FULL-PLAN review of A1 as a whole. It is not a review of only the v1.0→v1.0.1 diff, and not a confirmation of any earlier score. **v1.0 never reached SAG** (CoS 90/100 REVISE on SHA-256 `243098cf0f4b0d7f56bb71409020785f3061ae46bc86c35bbbe0dd48ca853317`; that score is A3). This is the first SAG of this plan line. A1 is a diff-only errata on v1.0 that closes MF-1 through MF-4 and folds in advisories A1–A5. A v1.0.1-diff-only review would not cover the rest of the plan.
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
- **Q2:** agent-only adapter first. Any backend change needs its own YES. A save-only identify path would need a later backend YES. The second Gemini pass on save is accepted for v1.0.1.
- **Q3:** a new non-public prefix plus a time-limited signed URL. Never the old public object. Exact bucket and expiry go on the Y-upload card.
- **Q4:** the app version for this work is `8.18.17+81820`.
- **Q5:** a read-only check at Y-hosting time.
- **Q6:** uninstall of the old agent is a separate later YES (as already planned).
- **Q7:** autostart on, with the tray toggle kept.
- The public installer was taken down on 14 Nov (with Eric's YES) and now returns 404. Until a clean installer exists, in-app download buttons say **"coming soon"** and must not point at the old public link. A clean installer must not bundle `.env`, `serviceAccountKey*.json`, or `localhost.key`.
- **This packet is PLAN ONLY.** A SAG pass authorizes no build, deploy, merge, live keys, installer upload, hosting publish, or other execution. Building still needs Eric's own typed, scoped YES after CoS and SAG pass on this same plan SHA. Every mutating step also needs its own exact YES line.

## 4. Supplements (they do not bind you)
- **A2** is the Chief of Staff's v1.0.1 score: 98/100 PASS on this same A1 SHA (writer try 2; diff-only errata on v1.0 after the 90 REVISE). SHA-256 `53d2a2c76856d7d85a31110817083756c2ab4d9be9060f24d9a3067d60f533cb`, 14887 bytes, 102 lines. It is a CoS score only. It is NOT a SAG score, not a terminal dual pass, and it does not bind you. A2 also lists non-scoring advisories; those do not bind you either.
- **A3** is the prior CoS score of v1.0: 90/100 REVISE, SHA-256 `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7`, 9568 bytes, 71 lines. It required MF-1 through MF-4 to be closed in v1.0.1. It is regression / errata context only, not the artifact under review.
Score independently. Do not adopt or average the CoS score. Your review is not a new plan attempt and grants no execution, build, deploy or other permission.

## 5. Requested output (concise)
1. Integer score /100 and an explicit disposition: PASS or REVISE.
2. Findings by severity (CRITICAL / MAJOR / MODERATE / MINOR), each with A1 line numbers (L#), why it is material if it counts, and the minimal fix. Only material defects count toward the score. List any CRITICAL findings.
3. Confirmation that you reviewed the full A1, with the exact A1 SHA-256 you reviewed.

## 6. Byte-exact embedding and extraction rule
Each artifact appears between a line `<<<BEGIN ARTIFACT id=… sha256=… bytes=… lines=… path=…>>>` and a line `<<<END ARTIFACT id=…>>>`. The artifact's exact bytes begin immediately after the newline that ends the BEGIN line and run for exactly `bytes` bytes; the END line begins immediately after them. No escaping or transformation was applied (UTF-8, LF). `lines` counts newline characters. There are exactly 3 artifacts.

| ID | Role | Source path | SHA-256 | Bytes | Lines |
|---|---|---|---|---|---|
| A1 | Plan v1.0.1 — EXACT ARTIFACT UNDER REVIEW | `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md` | `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432` | 59765 | 386 |
| A2 | CoS score v1.0.1 — 98/100 PASS (supplement; CoS only, NOT SAG; not binding) | `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.1_98_PASS_20261115.md` | `53d2a2c76856d7d85a31110817083756c2ab4d9be9060f24d9a3067d60f533cb` | 14887 | 102 |
| A3 | Prior CoS score v1.0 — 90/100 REVISE (supplement; not under review; context for the v1.0.1 errata) | `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0_90_REVISE_20261115.md` | `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7` | 9568 | 71 |

## A1 — Plan v1.0.1 — EXACT ARTIFACT UNDER REVIEW

<<<BEGIN ARTIFACT id=A1 sha256=a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432 bytes=59765 lines=386 path=/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md>>>
# PLAN — MICROSCOPE-P0 v1.0.1 — Code Writing — 15 Nov 2026

**Status: PLAN ONLY.** No code was edited, no branches were created, no commits, pushes or deploys were made. Firestore, rules, Stripe, Cloud Run, GCS and Firebase/gcloud were not touched. Research used a detached, read-only worktree at `ca4e3d33` (`/workspace/microscope-p0/wt-ca4e3d33`). The main checkout `/workspace/net816-intake-20261110/repo` was not used as a working tree (it has staged deletions). No `.env`, key or secret file contents were opened, printed or copied; only names were listed (`grep -o`, `git ls-files`, `git ls-tree`). The public certificate `numista_hardware/localhost.crt` was read for metadata only (`openssl x509 -noout -subject -issuer -dates -ext subjectAltName`), never the private key.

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

The FT-B script expected a green "microscope" pill within a few seconds of plugging the scope in. In the 8.18.16 code, detection runs only on the Microscope Scanner page and the Desktop Agent page (`autoEnableIfAgentFound` at `hardware_service.dart:102-112` @f684). Add New Coins is forbidden from probing (existing T9). There is no app-wide pill that appears just from plugging the device in. The script should be updated after this fix; the product fix is a clear status on the Scanner and Agent pages, not a probe on every page load.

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

- Extend `/list-cameras` to keep the existing `{cameras, active}` keys and add `devices: [{index, label, backend}]`. Labels come from a Windows DirectShow device enumeration using a **version-pinned** helper, written into `numista_hardware/requirements.txt` at implementation (candidate: `pygrabber`; the version is pinned on the first build with `==`, no unpinned `>=`). Assumption, stated and tested: the helper’s device `index` is the same index passed to `cv2.VideoCapture(idx, cv2.CAP_DSHOW)` (`auto_capture.py:278, 812`). If names and indexes do not line up, the UI must still use the `index` field from `devices[]`, not list order (T-P0-26). If names cannot be read, `label` is an empty string and the UI says "Camera N (name not available)." This is not a guess at VID/PID.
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
- Pairing and token refresh (MF-2): Firebase ID tokens expire after about 60 minutes. Do **not** pair once and reuse the in-memory token for the life of the tray process. On every Scanner (and Desktop Agent) load, and again immediately before each local `/start-scan` and `/add-to-collection` call, obtain a fresh token with the existing helper `HttpAuthClient.getIdToken(forceRefresh: false)` (`http_auth_client.dart:21-31`; this calls `user.getIdToken(forceRefresh)`). If the server (or a later `/api/identify_coin_photo` call) returns 401, call `getIdToken(forceRefresh: true)`, POST `/pair-v2` again, and retry the failed call once. POST `/pair-v2` with `{uid, email, firebase_token}` when a token is available, and fall back to `/pair` only if `/pair-v2` is missing (old agent). Do not log the token (assert keys only in tests). The agent still keeps the token in memory only (`tray_agent.py:305-314`) and overwrites it on each `/pair-v2`.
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
- **On confirm / save (MF-3):** call the same endpoint a second time with `save_to_collection=True`, the same `user_email`, a fresh Bearer token (see 4.2), and the reviewed values sent in the existing optional Form fields already on that function — do not invent names: `override_year`, `override_denom`, `override_series`, `override_theme`, `override_mint`, `override_grade`, `override_metal`, `override_cost`, `override_storage`, `override_notes`, `override_grading_service`, `override_cert_number` (`main.py:6239-6251`). The server applies those over the model output when it builds the saved document (`:6432-6435, :6441-6444, :6491, :6502-6512`). Mapping from `last_report` uses the fields the Scanner already shows (year, denomination, program/series, theme, mint mark, grade, metal, cost, storage, notes, grading service, cert number) onto those `override_*` keys; omit a Form field only when the reviewed report has no value for it. **The second request still runs the endpoint’s two-pass Gemini** (`:6255-6260`, Pass 1 at `:6323`, Pass 2 at `:6380`, then overrides, then `if save_to_collection` at `:6529`). That second Gemini cost is accepted for v1.0.1 so the saved document is forced to match the review, with no backend change (Q2: agent-only adapter first; a later save-only path that skips Gemini would need its own YES). T-P0-25 asserts `user_email` is present and each sent `override_*` equals the reviewed report.
- Switch `HardwareService.startScan`, `confirmFlip` and `addToCollection` to the existing local HTTPS routes (`/start-scan`, `/confirm-flip`, `/add-to-collection`) on `_activeBaseUrl`, with the same 2s/3s timeouts. Stop using the service-account Firestore command watcher as the **required** path. The watcher may remain as a fallback only if a key is present in a **dev** tree; production clean builds have no key, so the watcher must no-op without it (log a names-only warning, do not crash).
- Do not bundle or read `PCGS_ACCESS_TOKEN` or `GOOGLE_API_KEY` on the agent. PCGS enrichment stays on the server if that endpoint already does it; do not invent a new PCGS env var.
- `/pair-v2` is the production pair method, with a fresh token on each Scanner load and before each start-scan and save as specified in §4.2. The agent still keeps the token in memory only (`tray_agent.py:305-314`) and overwrites it on each `/pair-v2`.

**C3. New download location.**

- Do not reuse `gs://studio-9101802118-8c9a8-uploads/downloads/NumistaAgentSetup.exe`. Q3 (CoS): a **new non-public prefix** plus a **time-limited signed URL**. Exact bucket/prefix, the signed URL, and its expiry (date and time, America/New_York) are written on the Y-upload card. No upload happens in this plan. Setting `kCleanDesktopAgentInstallerUrl` after Y-upload is a new web commit and is **not** covered by Y-build; it takes **Y-build-2** (const only). Y-hosting, if used, deploys that Y-build-2 artifact.

### 4.4 Monday runbook (MF-4)

Monday 16 Nov can be a **local laptop preview** at `http://localhost:8080`. It does not need Y-upload or Y-hosting. Each mutating step still has its own YES in §10.

**Where the Windows exe is built.** This box is Linux. PyInstaller does not cross-compile `NumistaAgent.exe` / `NumistaAgentSetup.exe` for Windows. The clean installer is built on a **Windows** machine, running the same `build_agent.ps1` gate (before and after PyInstaller; delete the exe on failure) and then `makensis NumistaAgentSetup.nsi`. **Named host:** Eric’s EDS_Laptop, the same Windows laptop that served 8.18.16 from `C:\Users\ericd\Documents\Numista-Release-8.18.16` and ran FT-B. **Unverified this turn:** whether Python, PyInstaller, and NSIS (`makensis`) are installed there today. If Y-rebuild finds any of them missing, stop and report; do not try to build the exe on this Linux box. Other Windows hosts (a VM or CI runner) are possible and also unverified.

**How the web build gets onto the laptop.** The Flutter web build for `8.18.17+81820` can be made on this Linux box after Y-build (that is how 8.18.16 was produced and copied; the box Flutter toolchain was not re-checked this turn — unverified today). After Y-copy-preview, copy the verified `build/web` tree into a **new, empty** folder on EDS_Laptop (name written on that card; do not reuse the 8.18.16 folder), re-hash `main.dart.js` against the card, and serve it with a local static server at `http://localhost:8080`. This is a laptop file copy only: no GCS, no hosting deploy, no push to main.

**How the new exe gets onto the laptop.** If Y-rebuild runs on EDS_Laptop, the exe is already there. Install it only after **Y-install-local** (a local install, not Y-upload). If the exe were ever built on another Windows host, copy the hashed `NumistaAgentSetup.exe` onto EDS_Laptop as part of that same Y-install-local card. Do not use the quarantined public URL.

**Monday with the old 14 Nov agent still installed.** That agent has no device labels, does not persist `preferred_camera_idx`, does not autostart, and may still carry bundled secrets (Q6 / Y-uninstall-old is a later, separate YES; do not uninstall it on Monday without that YES). With **only the new web build** (workstreams A, B, C0) plus the old agent:

- The picker shows real names if the new agent is installed; with the old agent it shows "Camera N (name not available)" and Eric must pick the microscope by hand (T-P0-3 style). The new web still saves the chosen **index** in `SharedPreferences` and re-sends `/set-camera` on Scanner load, so a manual pick can survive a page refresh even with the old agent. It will not survive an agent restart until the new exe exists.
- Detection and the combined “can’t reach the agent” message (MF-1), Settings three-state, retries, and coming-soon download buttons all work in the new web against the old agent. The green pill still requires the old agent process to be running (Start menu; autostart is still off).
- FT-B: steps 1–3 unchanged; steps 4–5 depend on the agent process and the new status copy; step 7 (P0) is a **manual pick** of the microscope unless the new exe is installed; do not expect remembered labels or autostart.

With **new web + new exe** (Y-rebuild + Y-install-local): labels, prefer-microscope, remembered choice, autostart, combined status, and coming-soon (until Y-build-2 + a signed URL) all apply. Field Tester updates the FT-B script for whichever of those two setups is actually staged, after PREVIEW_READY.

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
| T-P0-24 | `fresh_token_sent_on_load_and_before_scan_or_save` (MF-2) | `HttpAuthClient.tokenProviderOverride` (`http_auth_client.dart:15, 21-31`) first returns token A, then token B (rotated / expired). Load Scanner, then start-scan, then a 401 on save. | `/pair-v2` (or the Bearer on `/api/identify_coin_photo`) is sent again with token B after rotation; `getIdToken(forceRefresh: true)` is used after 401; the token value is never logged or printed (assert keys / header presence only). |
| T-P0-16 | `download_button_coming_soon_when_url_null` | Default const null | "coming soon" copy visible; the quarantined `storage.googleapis.com/.../NumistaAgentSetup.exe` URL is not launched (widget test + source audit) |
| T-P0-17 | `start_scan_uses_local_https_not_firestore` | MockClient; no Firestore fake | `startScan()` POSTs `/start-scan` on `_activeBaseUrl`; no `commands/` write in this method |
| T-P0-18 | `identify_coin_import_does_not_raise_without_google_api_key` | Agent unit test with those env names unset | Import of `identify_coin` does not raise `EnvironmentError` |
| T-P0-19 | `agent_save_posts_identify_coin_photo_with_bearer` | Fake local images; fake token | Review call (`save_to_collection=False`) and save call both include `Authorization`; no `from_service_account_file` / `from_service_account_json` in that path |
| T-P0-25 | `save_sends_user_email_and_reviewed_overrides` (MF-3) | Review report has year, denom, series, theme, mint, grade, metal, cost, storage, notes | The `save_to_collection=True` request includes Form `user_email` and `override_year`, `override_denom`, `override_series`, `override_theme`, `override_mint`, `override_grade`, `override_metal`, `override_cost`, `override_storage`, `override_notes` equal to the reviewed report (plus `override_grading_service` / `override_cert_number` when those reviewed values exist). |
| T-P0-20 | `build_gate_fails_if_env_or_key_in_datas` (red first on today's spec) | Plant a dummy `.env` or `serviceAccountKey.json.json` in a temp spec / datas list; a dummy `dist\NumistaAgent.exe` exists | Gate exit 1; output lists **names only**; the dummy exe has been deleted |
| T-P0-21 | `build_gate_passes_clean_datas` | Spec without those files; dummy exe | Gate exit 0 |
| T-P0-22 | `specs_and_ps1_no_longer_require_env` | Source audit of both specs, `build_agent.ps1`, and `installer.nsi` | No `_datas` entry for `.env` or `serviceAccountKey.json.json`; `.env` not in `$required`; `installer.nsi` can no longer emit `OutFile "NumistaAgentSetup.exe"` |
| T-P0-26 | `camera_index_not_list_order_when_labels_misaligned` (A3) | `devices[]` list order is not CAP_DSHOW index order (e.g. list item 0 has `index: 2`, label "Jiusion …") | The UI and `/set-camera` use `index: 2`, not `0`. |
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
- `/api/identify_coin_photo` timeout (existing 28s cap in `main.py:6271`) may feel slower than a local key. Mitigation: keep the existing Scanner progress copy; do not invent a new timeout. A confirm-save still makes a second request to that endpoint, so Gemini may run twice; `override_*` keeps the saved document matched to the review (MF-3). A save-only path that skips the second Gemini run needs its own backend YES (Q2).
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
> YES rebuild NumistaAgentSetup.exe from the microscope-P0 branch on my Windows EDS_Laptop (not the Linux box) with the clean specs and the build-time secret gate (fail and delete the exe if any .env or key file is in the bundle). Generate the localhost certificate on first run; remove the old CN=localhost cert from the Windows user Root store before trusting the new one; do not bundle .env, serviceAccountKey*.json, or localhost.key. If Python, PyInstaller or NSIS is missing on that laptop, stop and report. No upload and no public link yet.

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

Worktree: `/workspace/microscope-p0/wt-ca4e3d33` at `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307`. Evidence files: `/workspace/microscope-p0/evidence/E0`…`E47`. Commands were read-only `git worktree add --detach`, `git show`, `git log`, `git grep`, `git diff`, `git ls-tree`, `git merge-base`, `openssl x509 -noout` on the public cert, and name-only greps. The main checkout was not used as a working tree.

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
| E47 | `git grep getIdToken` @f684; `http_auth_client.dart:21-31` | Existing `HttpAuthClient.getIdToken({bool forceRefresh = false})` calls `user.getIdToken(forceRefresh)`; `tokenProviderOverride` at `:15` |

v1.0.1 also re-hashed the CoS score file this turn: `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7`.

---

## 12. Blockers and limits

1. **The cited Code Reviewer report was not on this box** (`/workspace/idor-review-20261112/AGENT_INSTALLER_EXPOSURE_CHECK_20261112.md`). Bundling is confirmed directly from `NumistaAgent.spec:32-34`, `numista-agent.spec:22-24`, `build_agent.ps1`, and `tray_agent.py` / `auto_capture.py` path names. CoS's earlier summary (public ~140 days, possible key `7af45f7e`, active key `f2eb11c2`) was not re-verified here; rotation of those keys is out of scope for this plan (SECRETS).
2. **GCS was not queried**, per the plan-only rule, so the 404 on the public installer is taken from the FT-B result and Eric's 14 Nov quarantine YES, not re-checked.
3. **Eric's 14 Nov notes folder** on the laptop was not opened (laptop offline; FT already relayed the outcome).
4. **Monday's calendar risk** is real: this plan still needs CoS ≥ 95, SAG ≥ 95, and Eric's Y-build before any compile. A local preview of workstreams A, B and C0 can proceed without Y-upload or Y-hosting, including against the old 14 Nov agent with a manual camera pick (§4.4). Re-publishing the quarantined exe is not an allowed shortcut. Building the Windows exe on this Linux box is not possible.
5. **No USB VID/PID data in the repo.** Preference is by label heuristics plus a user-visible list (Q-level honesty in §3.1).

---

*End of PLAN MICROSCOPE-P0 v1.0.1. Plan only.*
<<<END ARTIFACT id=A1>>>


## A2 — CoS score v1.0.1 — 98/100 PASS (supplement; CoS only, NOT SAG; not binding)

<<<BEGIN ARTIFACT id=A2 sha256=53d2a2c76856d7d85a31110817083756c2ab4d9be9060f24d9a3067d60f533cb bytes=14887 lines=102 path=/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0.1_98_PASS_20261115.md>>>
# CoS SCORE — MICROSCOPE-P0 v1.0.1 — 98/100 — PASS — 15 Nov 2026

**Scored:** `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0.1_CODE-WRITING_20261115.md`, SHA-256 `a9b16e315933d273c9b43fbe72123a05cde6064262933e549eb7149383f36432` (re-hashed this turn, matches the writer's figure), 59,765 B, 386 lines, read in full.
**Diff:** `/workspace/microscope-p0/DIFF_v1.0_to_v1.0.1.patch`, SHA-256 `50dd712306825161aedbe65eb81579a35f2dcfd832f6341d26090e71582679c9` (re-hashed, matches), 47,605 B, 13 hunks, read in full.
**Parent plan:** `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0_CODE-WRITING_20261115.md`, SHA-256 `243098cf0f4b0d7f56bb71409020785f3061ae46bc86c35bbbe0dd48ca853317` (re-hashed, matches).
**Prior CoS score:** `/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0_90_REVISE_20261115.md`, SHA-256 `a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7` (re-hashed, matches).
**Gate:** PASS needs 95 or higher. Only material defects count. **Result: 98, PASS.** No material defects remain. Two non-blocking residuals are listed as advisories and kept this from 100. Plan only. Nothing was built, pushed, deployed or uploaded.
**Security:** No `.env`, key or service-account file was opened. Greps were names-only. The installer was not downloaded or opened. `GOOGLE_APPLICATION_CREDENTIALS` was not read. Research was read-only `git show` / `git log` / `git merge-base` / `git diff` against `/workspace/microscope-p0/wt-ca4e3d33` (HEAD still `ca4e3d33c20f8084e27b0d2fb7159f8ea01bd307`).

## 1. Verification

**Patch reproduces v1.0.1 from v1.0.** In a temp directory, `patch -p0` applied all 13 hunks to a copy of the v1.0 plan (exit 0). The patched file is byte-identical to the submitted v1.0.1 plan (same SHA-256 `a9b16e31…f36432`, `cmp` identical). A recomputed `diff -u` of the two plans matches the provided patch body; the only header difference is that the provided patch uses basenames and timestamps, while the recomputed diff used absolute paths.

**f684c3cf exists.** Ancestry, checked with `git merge-base --is-ancestor X f684c3cf37a50bd79ae15f95cd2e6331b3e94509`:

| Commit | Ancestor of f684c3cf? |
|---|---|
| ca4e3d33 | YES (exit 0), 15 commits in `ca4e3d33..f684c3cf` |
| c547b7a0 | NO (exit 1) |
| a3d7dca2 | NO (exit 1) |
| c294fd3c | NO (exit 1) |
| 76ffca1a | NO (exit 1) |

**The 15 commits in §1 and on the Y-hosting card match** `git log --reverse --format='%H %ci %s' ca4e3d33..f684c3cf` and evidence E42 (count 15). Times in the plan are America/New_York (UTC−5) and match the `%ci` offsets. Short hashes on the Y-hosting card are the correct leading 8 characters.

**New and previously passed citations, spot-checked at f684c3cf (and ca4e where the plan's default convention applies), all accurate enough to rely on:**

- `main.py` @f684: `user_email` Form required at 6235; `override_year` … `override_cert_number` at 6239–6251; docstring two-pass Gemini at 6255–6260; Pass 1 call at 6323; Pass 2 call at 6380; overrides applied at 6432–6435, 6441–6444, 6491, 6502–6512; `if save_to_collection` at 6529; 28s-budget comment at 6271. Same Form fields at ca4e3d33 (E43).
- `http_auth_client.dart` @f684: `tokenProviderOverride` at 15; `getIdToken({bool forceRefresh = false})` at 21–31 calls `user.getIdToken(forceRefresh)` (E47, E47b).
- `auto_capture.py` 278 and 812 are `cv2.VideoCapture(idx, cv2.CAP_DSHOW)` at both SHAs.
- `NumistaAgentSetup.nsi` 86–88 (autostart commented out), 113 (`Exec` the exe), 128 (`certutil -user -delstore Root "localhost"`) at ca4e, as cited.
- `installer.nsi` @f684: `PRODUCT_EXE` `numista-agent.exe` at 11, `OutFile "NumistaAgentSetup.exe"` at 20, `File "dist\${PRODUCT_EXE}"` at 61. `git diff --exit-code ca4e3d33 f684c3cf -- numista_hardware/installer.nsi` is exit 0 (identical). The E45 evidence line “diff exit=129” is wrong; the plan text is right.
- `build_agent.ps1:110` only prints `makensis NumistaAgentSetup.nsi` at both SHAs (E46).
- Previously passed spots still match: `hardware_service.dart` @f684 30–33 (`?? false`), 47–52 (`httpClientOverride`), 84–97 (`probeAgent`), 102–112 (`autoEnableIfAgentFound`), 115–125 (current `/pair`). `camera_capture_service_web.dart` 33–42 (`facingMode: 'environment'`) and 90. `microscope_scan_screen.dart` @f684 357 (Chrome Allow sentence), 424 (hard-coded `localhost:5000`), 507–518 (Download button), 665–669 (index-based labels).

`tray_agent.py:305-314` is exact at ca4e (in-memory token dict and `_session_pair`). At the build base f684 those lines have drifted by a few lines; the same rule still exists at 295–308. See advisory A4.

## 2. Required checks and MF closures

| Check | Result |
|---|---|
| Camera fix prefers the microscope, lets the user pick, remembers the choice | Still PASS in design. A3 folded in: version-pinned helper, stated DirectShow index assumption, T-P0-26 uses `devices[].index` not list order. |
| Detection handles a never-set switch and re-probes | Still PASS in design (Settings one-shot probe on null, never writes false, Retry plus 2 auto-retries, ungated `probeAgent`). |
| Build gate fails on `.env` or key, and no secrets bundled | Still PASS, strengthened: gate runs before and after PyInstaller, deletes `dist\NumistaAgent.exe` and any sitting `NumistaAgentSetup.exe` on failure (A1), same script on the laptop, T-P0-20 confirms the exe is gone. A2: `installer.nsi` retired or renamed, covered by T-P0-22. A5: new installer removes the old `CN=localhost` Root cert before trusting a machine-local cert. |
| Coming-soon buttons | Still PASS (nullable const, both buttons, quarantined URL never launched, T-P0-16). |
| Each mutating step has its own Eric YES line | PASS. New scoped lines: Y-copy-preview, Y-install-local, Y-build-2. Y-upload now names signed-URL minting and expiry (A4 from v1.0). Y-hosting lists all 15 commits. No deploy, no public upload, and no secrets bundled in any Monday line. |
| Monday local preview needs no deploy or upload | PASS. See MF-4 below. A local `http://localhost:8080` retry uses Y-build + Y-copy-preview only. |
| Tests exist | PASS: prior 23 tests kept and extended (T-P0-12 rewritten, T-P0-24, T-P0-25, T-P0-26). T1–T16 and p7 guards kept. T9 not weakened. |

**MF-1 — CLOSED.** §4.2 states the Flutter-web limit (cert failure, connection refused, and a Chrome private-network block all arrive as the same `ClientException` / “Failed to fetch”). One combined message covers both causes, plus a real control that opens `https://localhost:8443/get-status`. Switch-off and HTTP 200 stay distinct. T-P0-12 is labeled **mock-only** and must not invent a TLS split the browser cannot perform. Plain-English summary in §0 matches this.

**MF-2 — CLOSED.** A fresh ID token is obtained with `HttpAuthClient.getIdToken(forceRefresh: false)` on every Scanner and Desktop Agent load, and again immediately before each local `/start-scan` and `/add-to-collection`. On 401, `getIdToken(forceRefresh: true)`, re-POST `/pair-v2`, and retry once. Token is not logged (assert keys only). The agent still keeps the token in memory only and overwrites it on each `/pair-v2`. T-P0-24 covers rotation and the 401 path. See advisory A3 on the test seam.

**MF-3 — CLOSED, with a stated residual that is not material.** Review calls `/api/identify_coin_photo` once with `user_email`, `save_to_collection=False`. Confirm/save calls it again with `save_to_collection=True`, the same `user_email`, a fresh Bearer token, and the existing `override_*` Form fields (names not invented) mapped from the reviewed report. T-P0-19 and T-P0-25 cover both calls, `user_email`, and override equality. The second request still runs two-pass Gemini; that double cost is explicitly accepted for v1.0.1 so the saved identity fields match the review, with no backend change (Q2). For a Monday local test that cost is test-only unless a later Y-hosting YES is given, and the risk section says a save-only path needs its own backend YES. That disclosure is acceptable and is not a material defect. See advisory A2: variety, AI estimated value, and the report text have no `override_*` field and can still change on the second pass.

**MF-4 — CLOSED.** §4.4 is a Monday runbook. The Windows exe is built on EDS_Laptop (Linux cannot cross-compile). Tools (Python, PyInstaller, NSIS) are unverified today; if any are missing, stop and report. The same `build_agent.ps1` gate runs on that laptop and must fail closed (delete the exe on failure) before anyone runs `makensis`. The Flutter web build can be made on this box after Y-build, then copied after Y-copy-preview into a new empty laptop folder, re-hash `main.dart.js`, and served at `http://localhost:8080` — no GCS, no hosting, no push. If the exe is built on the laptop it is already there; install only after Y-install-local. The old 14 Nov agent behavior is stated: no labels (“Camera N (name not available)”), manual pick, index remembered in the new web across a page refresh but not across an agent restart, no autostart, may still carry bundled secrets, and Y-uninstall-old is a later YES. FT-B steps for old-agent vs new-exe setups are described. See advisory A1: the runbook does not yet spell out how the new branch source (not the old 14 Nov tree) gets onto the laptop before Y-rebuild. That belongs on the Y-rebuild card; it does not reopen the Monday web path.

**Advisories A1–A5 from the v1.0 score are folded in** (gate delete and pre-PyInstaller pass; retire `installer.nsi`; pinned helper + T-P0-26; Y-build-2 and signed-URL expiry on Y-upload; remove the old `CN=localhost` Root cert). A6 from v1.0 was not required for PASS and is only partly restated; see advisory A5 below.

## 3. Material findings

None.

## 4. Advisories (non-scoring; do not require REVISE)

- **A1.** The Y-rebuild card must also name how the verified microscope-P0 source (the new branch with the clean specs and the new `build_agent.ps1` gate, with hashes on the card) gets onto EDS_Laptop, and must forbid running the old 14 Nov `build_agent.ps1` (that script still requires `.env` and has no fail-closed gate). CoS may tighten that into the Y-rebuild wording when the card is presented. Monday can still proceed with the new web and the old agent.
- **A2.** Do not over-claim that “the saved document is forced to match the review.” That is true for the existing `override_*` fields (year, denom, series, theme, mint, grade, metal, cost, storage, notes, grading service, cert). `Variety` is written at `main.py:6508` with no override Form field; AI estimated value and the numismatic report also come from the second Gemini pass. State that residual, or leave those fields to a later backend YES (Q2). For a Monday camera retry this is acceptable.
- **A3.** `HttpAuthClient.tokenProviderOverride` (`:15`) is `Future<String?> Function()` and does not receive `forceRefresh`. T-P0-24 can still check that token B is sent after a 401, but asserting `getIdToken(forceRefresh: true)` needs a richer test seam added at implementation.
- **A4.** `tray_agent.py:305-314` is exact at ca4e3d33. At f684c3cf the in-memory token dict is at 295–298 and `_session_pair` is at 302–308. Meaning is unchanged.
- **A5.** Leftover `load_dotenv()` calls and a quiet `PCGSService` no-op when the token is missing (v1.0 advisory A6) were not re-written as a named implementation step. The plan already says not to bundle or read `PCGS_ACCESS_TOKEN` or `GOOGLE_API_KEY`, and T-P0-18 covers the identify import. Keep the quiet no-op as an implementation caution.
- **A6.** After the 15-commit list, the leftover §1 table rows start with `||` and are broken markdown. Cosmetic.
- **A7.** The Chrome Allow sentence at `microscope_scan_screen.dart:357` @f684 actually says “let numista.ai connect…”, not “this site”. The paraphrase is pre-existing in v1.0 and is not a new defect.

## 5. SAG before the first build YES

**Yes. A full-plan SAG is required before any Y-build (or later) YES.** This is the plan’s own gate (CoS ≥ 95, then SAG ≥ 95, then Eric’s typed build YES). v1.0 never reached SAG (it scored 90 REVISE). This is the first PASS of a plan that covers a clean installer, secret-bundling removal, token handling, and a save path — not a typo-only errata. SAG should read the full v1.0.1 plan, not only the diff. Do not present Y-build until SAG scores 95 or higher.

## 6. Exact Eric YES lines for a Monday local test

Present these only after SAG passes, one card at a time, in this order. Monday does **not** need Y-upload, Y-build-2, Y-hosting, or Y-uninstall-old.

**1. Y-build (local only) — first.** Builds and tests the new website on this box. Nothing is copied to the laptop yet, and nothing goes live.

> YES build microscope-P0 locally from tip f684c3cf37a50bd79ae15f95cd2e6331b3e94509, on a local branch, run the planned tests, and make a local web build of version 8.18.17+81820 for a laptop preview. No push, no deploy, no Firestore/rules/Stripe/GCS/Firebase changes, no push to main 9f04550a, and do not include c547b7a0 (hold 74611e05).

**2. Y-copy-preview (laptop file copy only) — second.** Copies that already-built website folder onto the laptop and serves it at http://localhost:8080. This is enough for Monday with the old 14 Nov agent (Eric picks the microscope by hand).

> YES copy the already-built microscope-P0 web folder (SHA and main.dart.js hash on the card) to a new empty folder on my EDS_Laptop and serve it at http://localhost:8080 for the Monday retry. Do not reuse the 8.18.16 folder. No hosting deploy, no GCS upload, no push to main.

**3. Y-rebuild (optional, only if Monday should also get the new Desktop Agent).** Builds the clean installer on the Windows laptop. Tighten the card with advisory A1 (copy the new source, do not run the old 14 Nov build script).

> YES rebuild NumistaAgentSetup.exe from the microscope-P0 branch on my Windows EDS_Laptop (not the Linux box) with the clean specs and the build-time secret gate (fail and delete the exe if any .env or key file is in the bundle). Generate the localhost certificate on first run; remove the old CN=localhost cert from the Windows user Root store before trusting the new one; do not bundle .env, serviceAccountKey*.json, or localhost.key. If Python, PyInstaller or NSIS is missing on that laptop, stop and report. No upload and no public link yet.

**4. Y-install-local (optional, only after a successful Y-rebuild).** Installs that clean exe on the laptop only. No upload.

> YES install the clean NumistaAgentSetup.exe (SHA-256 on the card), built under Y-rebuild, onto my EDS_Laptop for the Monday retry. Do not upload it and do not publish a public link.

Y-upload, Y-build-2, Y-hosting, and Y-uninstall-old stay later, each on its own card, and are not part of a Monday local test.

---

*End of CoS SCORE MICROSCOPE-P0 v1.0.1. 98 PASS. Plan only.*
<<<END ARTIFACT id=A2>>>


## A3 — Prior CoS score v1.0 — 90/100 REVISE (supplement; not under review; context for the v1.0.1 errata)

<<<BEGIN ARTIFACT id=A3 sha256=a2a4baf3a8edfdeffbd5c84fb158cd3183850df51d891d546a64cf124df3a5c7 bytes=9568 lines=71 path=/workspace/microscope-p0/COS_SCORE_MICROSCOPE-P0_v1.0_90_REVISE_20261115.md>>>
# CoS SCORE — MICROSCOPE-P0 v1.0 — 90/100 — REVISE — 15 Nov 2026

**Scored:** `/workspace/microscope-p0/PLAN_MICROSCOPE-P0_v1.0_CODE-WRITING_20261115.md`, SHA-256 `243098cf0f4b0d7f56bb71409020785f3061ae46bc86c35bbbe0dd48ca853317` (re-hashed, matches), 325 lines, read in full, plus all 60 files in `evidence/` (E0–E41).
**Gate:** PASS needs 95 or higher. Only material defects count. **Result: 90, REVISE.** Plan only. Nothing was built, pushed, deployed or uploaded.
**Security:** No .env, key or serviceAccount file was opened. Greps were names-only. The installer was not downloaded or opened. Only the public `localhost.crt` metadata was read via `git show | openssl x509 -noout`. A secret-pattern scan of `evidence/` found nothing.

## 1. Verification done (against /workspace/server-beta/wt-allowance-free10-ca4e3d33 repo objects)

**f684c3cf exists** (commit). Ancestry, checked with `git merge-base --is-ancestor X f684c3cf`:

| Commit | Ancestor of f684c3cf? |
|---|---|
| ca4e3d33 | YES (exit 0), 15 commits in ca4e3d33..f684c3cf |
| c547b7a0 | NO (exit 1) |
| a3d7dca2 | NO (exit 1) |
| c294fd3c | NO (exit 1) |
| 76ffca1a | NO (exit 1) |

**Q1 DECIDED: build base = `f684c3cf37a50bd79ae15f95cd2e6331b3e94509`.** It meets every condition. Note: the 15 commits include beta3 B1–B12, SILVER-EAGLE-MELT, d587d025 (microscope restore), 2a7317e1 (restore 4 Nov live files) and df4eb7d8 (catalog NET-747/768). Any later Y-hosting card must list that it ships all 15.

**Cited lines spot-checked, all accurate:** `hardware_service.dart` 30-33 (`?? false`) and @f684 47-52, 84-112, 115-125. `camera_capture_service_web.dart` 33-42 (`facingMode: 'environment'`, no deviceId) and 90, unchanged between the two SHAs. `microscope_scan_screen.dart`@f684 424 (hard-coded `localhost:5000`), 507-518, 533-560 and 665-669 (index-based labels). `settings_screen.dart` 69-74 and 594-599. `desktop_agent_download_screen.dart` 19-21 and @f684 85/106. `auto_capture.py` 95-101, 268-269, 708-747 and 799-838. `agent_config.py` 27 (no camera field). `tray_agent.py` 305-316 and 335-340. `NumistaAgent.spec` (.env, localhost.key, SA key bundled). `numista-agent.spec` 19-24. `build_agent.ps1` (requires .env/localhost.key, only warns on the SA key). `NumistaAgentSetup.nsi` 11 vs 86-88 (autostart commented out) and 113. `identify_coin.py` 16-18. `pcgs_service.py` 25. `main.py` 6233. T1–T16 exist in `usb_microscope_restore_test.dart`@f684. The research worktree `wt-ca4e3d33` HEAD is ca4e3d33.

## 2. Required checks

| Check | Result |
|---|---|
| Camera fix prefers the microscope, lets the user pick, remembers the choice | PASS in design (both paths: agent label ranking with no auto-pick of index 0, plus a required choice. Browser path asks permission, then enumerateDevices, then ranks, then deviceId exact. Persisted by label then index, and by deviceId) |
| Detection handles a never-set switch and re-probes | PASS in design (Settings runs the one-shot probe on null and never writes false, so later visits re-probe. Retry button plus 2 auto-retries. Uses ungated probeAgent) |
| Build gate fails on .env or key, and no secrets bundled | PASS in design (datas entries removed, fail-closed names-only gate, red test T-P0-20). See advisories A1 and A2 |
| Coming-soon buttons | PASS (nullable const, both buttons, quarantined URL never launched, T-P0-16) |
| Each mutating step has its own Eric YES line | PASS (Y-build, Y-rebuild, Y-upload, Y-hosting, Y-uninstall-old). See advisory A4 |
| Monday local preview needs no deploy or upload | PARTIAL. True for the web side, but see MF-4 |
| Tests exist | PASS: 23 red-first tests, T1–T16 and p7 guards kept, T9 not weakened |

## 3. Material findings (−10)

**MF-1 (−3): The browser can't tell a certificate failure from "agent not running".** §4.2 and T-P0-12 promise distinct messages. In Flutter web (dart:html/fetch), a TLS-untrusted error, connection refused, and a Chrome private-network block all reach Dart as the same generic `ClientException` / "Failed to fetch". The browser gives no error code for any of them. T-P0-12 would pass with a MockClient but could never split them in a real browser, so Eric would still see one message for several causes. That was part of what he hit on 14 Nov. **Fix:** state this limit, and pick a signal that can actually be observed. Options: (a) one combined message with the steps for both causes ("not running, or the browser doesn't trust the local certificate yet"), plus a "Open https://localhost:8443/get-status in a new tab" test link; or (b) a separate signal the browser can see (for example the tray reporting its own cert-trust state once reachable). Make T-P0-12 test only what the browser can really distinguish.

**MF-2 (−3): The agent's sign-in token runs out after about an hour.** C2 makes `/pair-v2` plus the in-memory Firebase ID token the production way to call `/api/identify_coin_photo`. Firebase ID tokens expire after about 60 minutes. The plan pairs once "once online" and never refreshes, so any scan or save more than an hour after pairing gets a 401. That's normal for an agent left running in the tray. **Fix:** re-pair with a fresh `getIdToken()` on every Scanner load and before each start-scan and save, or pass the token with each local `/start-scan` and `/add-to-collection` call. Treat 401 from the server as "re-pair needed" in the UI. Add a test (an expired or rotated token gets re-sent, the token is never logged, assert keys only).

**MF-3 (−2): The save design calls Gemini twice, and the saved coin may differ from the one reviewed.** C2 maps the identify response into `last_report` for review, then calls `/api/identify_coin_photo` with `save_to_collection=True` "when the user confirms save". As written, that's a second full two-pass Gemini run, which doubles the AI cost (Eric is cost-sensitive). It can also save a different grade, year or variety from what Eric just reviewed. The plan also omits the required `user_email` Form field (`main.py:6235`). **Fix:** on confirm, send the reviewed fields as the existing `override_*` Form fields so the saved doc matches the review, and say whether the second identify pass is acceptable or avoided (for example identify only once, at confirm time). Add a test asserting one identify call per scan, or overrides equal to the reviewed report, and that `user_email` is present.

**MF-4 (−2): The Monday path is under-specified.** The core P0 agent fix (device labels, saved choice, `/set-camera` active) and the autostart fix only land in a **new agent exe**, which needs Y-rebuild. The plan doesn't say:
- (a) where the Windows PyInstaller/makensis build runs (the box is Linux, and PyInstaller does not cross-compile), and how a build on Eric's laptop keeps the gate and secret rules;
- (b) how the local web build and the rebuilt exe get onto the laptop and are served at `http://localhost:8080` without the Y-upload location;
- (c) what Monday's test gets if only rollout step (1) is ready. With the old 14 Nov agent, there are no labels, so the picker shows "Camera N (name not available)" and needs a manual pick. The choice is not remembered on the agent side, and that agent is the one that still carries bundled secrets.

**Fix:** add a short "Monday runbook" covering the build host, the copy-to-laptop step, the expected behavior with the old vs new agent, and the FT-B steps that apply in each case.

## 4. Advisories (non-scoring)

- **A1.** `build_agent.ps1` only *prints* the makensis step (line 110). On gate failure, delete or quarantine `dist\NumistaAgent.exe` so it can't be packaged by hand. Prefer running the gate on the spec datas *before* PyInstaller as well as after.
- **A2.** A second NSI, `numista_hardware/installer.nsi`, has the same `OutFile "NumistaAgentSetup.exe"` and no autostart. Retire it or cover it in the gate and test, so a stale script can't produce the public-named exe.
- **A3.** The device-name helper (pygrabber or similar) needs a pinned version. State the assumption that the DirectShow enumeration order matches the `cv2.CAP_DSHOW` index, and add a test where labels and indexes don't line up.
- **A4.** Y-upload should name the signed-URL minting and its expiry. Setting `kCleanDesktopAgentInstallerUrl` after Y-upload needs a new commit and web build that no existing YES covers (Y-build is the first build). Add "Y-build-2 (const only)" or fold it into Y-hosting explicitly.
- **A5.** The old installer put the shared `CN=localhost` cert, whose private key was publicly shipped, into the Windows user Root store. The new installer should remove the old trusted cert before trusting a freshly generated one. Tie this to Q6 and SECRETS.
- **A6.** Leftover `load_dotenv()` calls in `identify_coin.py` and `pcgs_service.py` are harmless with nothing bundled. `PCGSService` should no-op quietly when the token is missing.

## 5. Open-question rulings (CoS, under t2734u; none are builds, deploys, spend or posts)

- **Q1:** `f684c3cf` (verified above).
- **Q2:** Agent-only adapter first. Any backend change needs its own YES.
- **Q3:** New non-public prefix plus a time-limited signed URL. Never the old object. Exact bucket and expiry go on the Y-upload card.
- **Q4:** `8.18.17+81820`.
- **Q5:** Read-only check at Y-hosting time.
- **Q6:** A separate later YES (as planned).
- **Q7:** Autostart on, with the tray toggle kept.

## 6. To reach PASS (v1.0.1, diff-only)

Close MF-1 through MF-4 with plan text and tests, and fold in A1, A2 and A4 if cheap. No code, branch, build or upload. Re-score is diff-only.
<<<END ARTIFACT id=A3>>>
