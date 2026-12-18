# KMA5 First 60 Seconds Preview Audit — Phase 1 Baseline & Phase 2/3 Protocol (`2026-12-18`)

**Plan Reference:** `AG_PLAN_KMA5-FIRST-60-SECONDS-CONVERSION_v1.0_4e1c5c66_20261217.md` (`1WF31atEUQGYeQ_nDXSZNagH_3cpqP8-v`, SAG `96 PASS`, GEM `95 PASS`)
**Main POC:** AG Battle Plan Coordinator (`13be9389-2129-45b5-bf7a-efa00cf168e3`)
**Code Baseline:** `origin/main` `ea3b612ec0fd39699d215287d29b5647d57e505e` (`ea3b612e`)
**Preview Target Audited:** `vetcert-test` (`e003548c`, `https://numista-vault--vetcert-test-yqhpzm9f.web.app`, 0% Cloud Run tag `vetcerttest`)
**Harness:** `numista_tests/scripts/first_60s_audit.mjs`

---

## 1. Phase 1 Measured Results (Automated Read-Only Preview Audit)

Run timestamp (UTC): `2026-12-18T15:15:14.039Z` | Exit code: **`0` (`passed: true`)**

| Metric / Check | Measured Value (`vetcert-test` `e003548c`) | Notes |
|---|---|---|
| `T_dom_lcp_ms` (DOM LargestContentfulPaint) | `1644 ms` | Initial HTML/CanvasKit host container paint; DOM LCP alone under-reports CanvasKit interactive readiness |
| `T_lcp_ms` (Flutter meaningful CTA ready, `1280x720`) | `6460 ms` | First semantic render of interactive `"Continue with Google"` CTA on desktop |
| `T_lcp_mobile_ms` (`390x844`) | `7205 ms` | First semantic render of interactive `"Continue with Google"` CTA on mobile |
| `T_demo_ready_ms` (Zero-signup Explore Demo Vault, `1280x720`) | `3829 ms` | Click `"Explore Demo Vault"` -> read-only Demo Vault loaded (`100` sample items, `$52,380.00`) |
| `200%` Zoom Terms Line (`640x360` @ `2x` DPR) | `semantic_overlap_detected: false` | Single-column reflow renders `"I agree to the Numista.AI Terms of Use and Privacy Policy."` side-by-side without sibling link collision (`kma5_zoom200_terms.png`). *Note:* Pre-existing Field Tester overlap occurred under browser CSS 200% zoom within split-column constraints |
| `grokbot@numista.ai` Start / End Count | `331` / `331` | Strictly read-only (`0` mutations) |
| Live Production Calls (`live_backend_calls`) | `0` | Enforced fail-closed via `page.route` allowlist |
| Blocked Write Attempts (`blocked_write_attempts`) | `0` | Zero non-auth backend/Firestore writes attempted |
| Console / Page / HTTP Errors | `0` / `0` / `0` | Clean browser execution |

### Visual & UX Observations (Grounded in Phase 1 Screenshots)
- **Flutter CanvasKit Cold-Start Gap (`~6.46s` desktop / `~7.21s` mobile):** Visitors see splash/shell paint around `1.64s` (`T_dom_lcp_ms`), followed by ~4.8–5.6 seconds before semantic interactive CTAs (`Continue with Google`, `Explore Demo Vault`, `Create My Account`) become ready.
- **Desktop Above-the-Fold (`1280x720`):** `kma5_landing_1280.png` shows the left SBA Veteran-Owned badge + value props and the right `Create Account` card with `"Continue with Google"` and `"Explore Demo Vault"` cleanly visible above the bottom edge.
- **Mobile First-Screen (`390x844`):** `kma5_landing_390.png` places the header, SBA card, and top three form fields (`Your Name`, `Email Address`, `Choose a Password`) on the first screen; `"Continue with Google"` and `"Explore Demo Vault"` sit below the initial scroll fold on `390x844`.
- **Signed-In Home & Collection (`1280x720`, `grokbot@numista.ai`):** `kma5_grokbot_home.png` shows the `Ask Morgan` card (`"Your collection is worth $3,954.85."`), `Collection value`, `Coin program` (`52 of 250 found`), `11 coins are waiting for your OK`, and `Plans & Billing`; `kma5_grokbot_collection.png` renders crisp collection rows (`2023S Silver Proof Set`, `2026 Morgan Dollar Enhanced Uncirculated`, etc.) with `0` console errors. *(Pre-existing FT P28 mobile/card ellipsis issues on summary cards & Ask Morgan remain tracked for Phase 2/3 verification.)*

---

## 2. Verified `origin/main` (`ea3b612e`) Codebase References (GEM `M5` Verified)

- **`numista_mobile/lib/screens/welcome_screen.dart`:**
  - Lines `17–20`: `static String? pendingRoute;`, `static String? pendingTabName;`, `static String? pendingInventoryContainerId;`, `static bool pendingShowChooser = false;`
  - Lines `64–78`: `Widget build(BuildContext context)` delegates to `MorganGreeter(...)` (`line 69`) and routes selected actions through `pendingRoute` / `pendingTabName` (`lines 73–74`).
- **`numista_mobile/lib/screens/add_coins_hub.dart`:**
  - Line `78`: `class AddCoinsHub extends StatefulWidget`
  - Line `249`: `class _AddCoinsHubState extends State<AddCoinsHub>`
  - Line `936`: `Widget build(BuildContext context)`
  - Line `2591`: `AddCoinManualForm(...)`
  - Line `5592`: `PcgsImportService.importByCertNumbers(...)`
  - Line `5715`: `CameraCaptureService.capturePhoto(context)`
- **`numista_mobile/lib/screens/login_screen.dart` (on `e003548c`):**
  - `_browseDemo()` triggers `GuestSeedService.activateBrowseDemo()` + `AuthGate.navigateTo(context, isDemo: true)` strictly in-memory with zero Firebase Auth sign-up required.

---

## 3. Phase 2 Cold Collector Session Protocol & Anonymized Template

- **Environment Pinned (GEM `M4`):** Run all 3 cold collector sessions against **0% preview `vetcert-test` (`e003548c`, `https://numista-vault--vetcert-test-yqhpzm9f.web.app`)** using the zero-signup **Demo Vault** (zero real-user PII). Only target production (`numista.ai`) AFTER Slot 6 SBA VetCert is verified live under its own `YES DEPLOY`.
- **Ownership (SAG Minor):** Eric Seaman & Chief of Staff own participant recruitment and moderation; AG provides the rubric and synthesizes anonymized findings.
- **Zero-Coaching Rules:** Moderator timing budget `T1/T2/T3 <= 60s`; `30s` no-rescue rule; log every hesitation `>= 5s`; never reveal real emails, names, or tokens (`COLLECTOR_A`, `COLLECTOR_B`, `COLLECTOR_C` only; P10 secret/PII scan required before filing).

### Anonymized Capture Table (`COLLECTOR_A / B / C`)
| Participant | Landing Hesitation (>=5s) | First-Click Path | T1 Land->CTA (s) | T2 Demo/SignUp (s) | T3 Value Understood (s) | Top Drop-Off Friction Observed |
|---|---|---|---|---|---|---|
| `COLLECTOR_A` | *Pending Phase 2* | — | — | — | — | — |
| `COLLECTOR_B` | *Pending Phase 2* | — | — | — | — | — |
| `COLLECTOR_C` | *Pending Phase 2* | — | — | — | — | — |

---

## 4. Phase 3 Ranked Top-5 Friction Rubric (GEM `M4` Pinned Formula)

Every friction candidate for the eventual follow-up `AG_PLAN_ONBOARDING-POLISH_v1.0` is scored strictly using:

```text
Impact Score = (Drop-off Risk: 1..5) * (Observed Frequency: 1..3) + (Pre-existing FT Penalty: +2 if logged by FT P28, else 0)
```

| Rank | Friction Candidate (Phase 1 Seed — Re-Rank After Phase 2) | Drop-off Risk (1..5) | Freq (1..3) | FT P28 Penalty (`0` or `+2`) | Baseline Score | Notes |
|---|---|---|---|---|---|---|
| 1 | `~6.5s–7.2s` CanvasKit cold-start gap (`T_lcp_ms`) before landing CTAs become interactive | 5 | 3 *(est.)* | `0` | `15` | Perceived slowness risk before Meta ad visitors see interactive controls |
| 2 | Mobile (`390x844`) `"Explore Demo Vault"` & `"Continue with Google"` sit below initial scroll fold | 4 | 2 *(est.)* | `0` | `8` | Mobile visitor sees SBA card + blank signup fields before low-friction Demo CTA |
| 3 | Pre-existing FT P28 summary card title `"…"` & `"View all coin…"` edge truncation | 3 | 2 *(est.)* | `+2` | `8` | Logged in `FT_P28_WAVE4-FIX3-COUNTS_4f5b8768_FAIL_20261214.md` |
| 4 | Pre-existing FT P28 `200%` CSS browser zoom Terms agreement text overlap on split desktop layout | 2 | 1 *(est.)* | `+2` | `4` | Logged in `FT_P28_SBA-VETCERT-v1.3-LABELS_e003548c_PASS_20261214.md` (single-column `640x360` clean) |
| 5 | `Ask Morgan` input placeholder ellipsis truncation (`"Type or say your questi…"`) on narrow widths | 2 | 1 *(est.)* | `+2` | `4` | Logged in `FT_P28_WAVE4-FIX3-COUNTS_4f5b8768_FAIL_20261214.md` |

> **Gate:** Phase 3 (`AG_PLAN_ONBOARDING-POLISH_v1.0`) is strictly scoped to Top-5 items only and requires its own `SAG 95+` + `GEM 95+` + Eric `YES BUILD` + `FT P28` + `Deployment Agent Handover (bfb52576)` (`--min-instances 1 --max-instances 10` if backend touched) + Eric `YES DEPLOY`.

---

## 5. Governance & Hard Locks (`KMA5` + GEM `M1-M5`)

1. **$0 Extra Spend & Zero New Packages:** Uses only existing Playwright + preview URLs.
2. **Fail-Closed Preview & Account Isolation:** `first_60s_audit.mjs` exits `2` on live hosts or non-`grokbot@numista.ai` emails, aborts mutating calls via `page.route`, never touches AJ or customer accounts, and requires `auth.currentUser.delete()` cleanup if an anonymous guest mode is ever added in future phases.
3. **Sole-Writer Lock (`GEMINI.md` Rule 1) & Meta Boundary (`GEMINI.md` Rule 8):** Zero writes to CoS's 4 root files (`00_MISSION_CONTROL`, `00_STATUS_BOARD.md`, `01_DECISION_LOG.md`, `02_REVIEW_QUEUE.md`); all Meta Ad work stays exclusively in `Google Drive -> Numista.Ai -> Muse Meta`.
4. **SSL & Secret Hygiene:** SSL stays intact (`git -c http.sslBackend=openssl`); zero secrets/tokens/PII printed or committed; `.doorbell/ag_doorbell_key.txt` never read or printed.
5. **Deploy Authority & Cloud Run Scaling:** `Deployment Agent Handover (bfb52576-48f8-450f-8f74-8666ff545812)` is sole merger/deployer. Cloud Run `--min-instances`/`--max-instances`: **N/A for KMA5 Wave 3 (audit harness & baseline doc only — zero Cloud Run or Hosting changes)**. Any future Phase 3 live deploy card MUST specify `--min-instances 1 --max-instances 10`.
6. **Standing Holds Preserved:** `41b8bd5f`, `1799 $5`, `19–20 Nov`, and `DEC-025 (e4deffb0)` remain in full force.
