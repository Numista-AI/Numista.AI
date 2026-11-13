# Gemini Model Update Implementation Plan — V3 (70/30 Accuracy-to-Cost Optimization)

**Date:** November 13, 2026  
**Version:** V3 (Adds `feedback_on_gemini_update_plan_v2.md` Remote Config & Dart SDK `ThinkingConfig` verification on top of Grok 100/100 V2)  
**Prepared for:** Numista.AI Engineering & SAG Review  
**Reference Schedules:**
- `Gemini Deprecation Schedules/Gemini deprecations 13 NOV 2026.pdf` (Gemini 4 release & shutdown status)
- `Gemini Deprecation Schedules/Gemini deprecations 2 SEPT 2026.pdf` (Gemini 3.x & Image model shutdown status)  
**Optimization Target:** **70% Accuracy & Quality / 30% Cost Efficiency**  
**Scope:** **PLAN ONLY** — zero source-code edits and zero production deployments until approved.

---

## 1. Executive Summary & Decision Framework

Numista.AI currently runs a mix of **Gemini 3.8 Flash**, **Gemini 3.1 Pro Preview**, **Gemini 3.5 Flash Lite**, **Gemini 3.1 Flash Image**, **Gemini Embedding 2**, and several legacy **Gemini 3.5 / 3.0 / Imagen 3** hardcodings across Python backend services (`google-genai==1.75.0` / `>=1.71.0`), Flutter (`firebase_ai: ^3.10.0`), Firebase Cloud Functions, hardware scripts, and QA/QC tooling.

With the release of the **Gemini 4** family (`gemini-4-argon` on Oct 13, 2026; `gemini-4-carbon` on Nov 10, 2026; `gemini-4-hydrogen` on Nov 12, 2026 — all with *No shutdown date announced*), we can upgrade our stack using a **workload-tiered routing strategy** tuned to a **70% Accuracy / 30% Cost Efficiency** split:

| Workload Tier | Recommended Model | Current Model(s) | Why This Model Fits Best (vs. `gemini-4-hydrogen` Medium) |
| :--- | :--- | :--- | :--- |
| **1. High-Stakes Extraction, Valuation & Complex Reasoning** *(PDF Invoices, Checklists, Estate Reports, Greysheet Resolution, Grading Advisor)* | **`gemini-4-argon`** (`thinking_level="medium"`) | `gemini-3.1-pro-preview`, `gemini-3.8-flash` | **70% Accuracy driver:** Financial/legal outputs (estate PDFs, multi-page invoices, mint-mark/grade disambiguation) carry high error cost. `gemini-4-argon` is an efficient frontier reasoning model with stronger multi-step verification and JSON schema adherence than `gemini-4-hydrogen`, while burning far fewer thinking tokens than `gemini-4-carbon` (\$2–\$4/1M in, \$10–\$20/1M out, 95% cached input discount). |
| **2. Interactive Multimodal Vision, Chat & High-Volume Classification** *(Coin/Banknote/Group Photo ID, Slab OCR, Binder Scan, Morgan AI Chat, Coin Detail Insights, Normalization, Feedback Triage)* | **`gemini-4-hydrogen`** (`thinking_level="low"` for OCR/JSON, `"medium"` for Chat/Insights) | `gemini-3.8-flash`, `gemini-3.5-flash` | **30% Cost + Speed driver:** High-frequency, latency-sensitive interactions. `gemini-4-hydrogen` is the Gemini 4 Flash tier (~\$0.75/1M in, ~\$3.75/1M out) with a 1M unified context window and adjustable `thinking_level`. Using `"low"` thinking on structured OCR/normalization avoids paying for unnecessary reasoning tokens. |
| **3. Lightweight Fallbacks & Trivial Routing** *(Chat/Vision Fallback, Simple Header Mapping)* | **`gemini-3.5-flash-lite`** *(keep until a Gemini 4 Lite is released)* | `gemini-3.5-flash-lite` | **Better fit than `gemini-4-hydrogen` (Med):** Confirmed no shutdown date announced in `Gemini deprecations 2 SEPT 2026.pdf`; avoids Hydrogen's `medium` thinking-token overhead on trivial fallback tasks. |
| **4. Vector Embeddings / RAG** *(Morgan AI Knowledge Base, FAISS Indexer, Brain-to-RAG)* | **`gemini-embedding-2`** *(keep)* | `gemini-embedding-2` | **Better fit than `gemini-4-hydrogen` (Med):** `gemini-4-hydrogen` is a generative model, not an embedding model. `gemini-embedding-2` (1536-dim MRL, \$0.20/1M text tokens, \$0.10 batch) is purpose-built for cosine-similarity vector retrieval. |
| **5. Image Generation / Reconstruction** *(Missing Coin Historical Reconstruction, Gap Image Scripts)* | **Tiered:** **`gemini-3-pro-image`** (Nano Banana Pro) for the **first 100 generations/month**, then **`gemini-3.1-flash-image`** (Nano Banana 2) for the remainder | `gemini-3.1-flash-image`, `imagen-3.0-generate-002` | **Accuracy-first with hard cost cap:** Coin typography (*"LIBERTY"*, *"E PLURIBUS UNUM"*, dates, mint marks) is paramount, so Nano Banana Pro handles the first 100/month (hard-capped at ~\$13.40/mo at 1K/2K), then auto-routes to Nano Banana 2 (~\$0.067/img). `gemini-4-hydrogen` cannot generate images. |
| **6. Known-Template OCR / Forms** *(Known Checklist Formats, Standard Invoices)* | **Google Cloud Document AI** *(keep as primary; `gemini-4-argon` fallback)* | Document AI + `gemini-3.8-flash` | **Better fit than `gemini-4-hydrogen` (Med):** Deterministic layout/table extraction for known templates avoids LLM hallucination and lowers per-page cost. |

> **Why not `gemini-4-carbon`?** At standard frontier rates (\$4.00/\$20.00 per 1M tokens) plus heavy internal thinking-token consumption, `gemini-4-carbon` would violate the 30% cost-efficiency constraint on routine Numista.AI workloads. `gemini-4-argon` captures ~95% of frontier reasoning quality at much lower latency and thinking-token burn.

---

## 2. Current-State Code Evidence (MF-1 Verbatim Citations)

Every target below was verified directly against the workspace prior to planning:

1. **Central Python Config — `numista_backend/config/__init__.py` (lines 24–27):**
   ```python
   GEMINI_FLASH_MODEL = os.getenv("GEMINI_FLASH_MODEL", "gemini-3.8-flash")
   GEMINI_PRO_MODEL   = os.getenv("GEMINI_PRO_MODEL",   "gemini-3.1-pro-preview")
   GEMINI_LITE_MODEL  = os.getenv("GEMINI_LITE_MODEL",  "gemini-3.5-flash-lite")
   GEMINI_IMAGE_MODEL = os.getenv("GEMINI_IMAGE_MODEL", "gemini-3.1-flash-image")
   ```
2. **Route Dependencies — `numista_backend/routes/deps.py` (lines 36–37):**
   ```python
   MODEL_FLASH = "gemini-3.8-flash"
   MODEL_PRO = "gemini-3.1-pro-preview"
   ```
3. **Scan Service, Greysheet & Estate Reports:**
   - `numista_backend/scan_service/main.py` (line 191): `MODEL      = "gemini-3.8-flash"`
   - `numista_backend/services/greysheet_service.py` (line 362): `primary_model: str = "gemini-3.8-flash",`
   - `numista_backend/scan_service/estate_report_generator.py` (line 721): `model: str,       # e.g. 'gemini-3.8-flash'`
4. **Flutter (`firebase_ai: ^3.10.0` in `numista_mobile/pubspec.yaml:57`):**
   - `numista_mobile/lib/screens/coin_detail_screen.dart` (lines 312–313):
     `final model = FirebaseAI.googleAI().generativeModel(model: 'gemini-3.8-flash',`
   - `numista_mobile/lib/services/coin_normalizer_service.dart` (lines 172–173):
     `final model = FirebaseAI.googleAI().generativeModel(model: 'gemini-3.8-flash',`
5. **Firebase Cloud Functions:**
   - `numista_backend/functions/feedbackIntelligence.js` (line 70): `model: "gemini-3.8-flash",`
   - `numista_backend/functions/mappingController.js` (line 25): `const modelId = process.env.GEMINI_FLASH_MODEL || 'gemini-3.8-flash';`
6. **Legacy `google.generativeai` SDK Usage in Non-Cloud-Run Scripts:**
   - `numista_hardware/coin_engine.py` (lines 3, 12): `import google.generativeai as genai` and `model = genai.GenerativeModel('gemini-3.8-flash')`
   - `numista_qc/layer_4_self_update/feedback_miner.py` (lines 50, 59): `import google.generativeai as genai` and `manifest.get('synthesizer_model_id', 'gemini-3.8-flash')`
   - `numista_qc/layer_4_self_update/test_synthesizer.py` (lines 56, 73): `import google.generativeai as genai`

---

## 3. Pre-Flight Requirements (Rule 6, SDK & Deprecation Verification — MF-4 & MF-5)

1. **SDK & `thinking_level` Verification (MF-4 & Dart SDK Check):**
   - **Core Python Backend Already Migrated:** `numista_backend/requirements.txt:52` pins `google-genai==1.75.0` and `numista_backend/scan_service/requirements.txt:2` pins `google-genai>=1.71.0`. Core Cloud Run services (`numista_backend/main.py`, `routes/`, `scan_service/`, `services/`) already use `from google import genai` / `google.genai.types` (NOT deprecated `google.generativeai`).
   - **Verified Python `ThinkingConfig` Support:** Tested against installed `google-genai` 1.71.0 (`types.ThinkingConfig` exposes `['include_thoughts', 'thinking_budget', 'thinking_level']`), confirming native `thinking_level="low"` / `"medium"` support without an SDK bump.
   - **Verified Flutter `firebase_ai: ^3.10.0` Dart SDK Support:** Checked `firebase_ai-3.10.0/lib/src/api.dart` (lines 985–1066) in the local pub cache: `enum ThinkingLevel` (`low`, `medium`, `high`, etc.) and `ThinkingConfig.withThinkingLevel(ThinkingLevel.low)` are natively supported on `GenerationConfig`, so mobile clients can explicitly constrain thinking tokens.
   - **Remaining Legacy Imports:** `numista_hardware/coin_engine.py` and `numista_qc/layer_4_self_update/*.py` still import `google.generativeai` and will be migrated to `google-genai` in Phase 3.
2. **Deprecation PDF Completeness & Policy (MF-5 / Rule 6):**
   - `Gemini Deprecation Schedules/Gemini deprecations 13 NOV 2026.pdf` establishes **no shutdown date announced** for `gemini-4-hydrogen` (Nov 12, 2026), `gemini-4-carbon` (Nov 10, 2026), and `gemini-4-argon` (Oct 13, 2026) on Page 1 (Pages 2–4 are blank from print-to-PDF).
   - `Gemini Deprecation Schedules/Gemini deprecations 2 SEPT 2026.pdf` confirms **no shutdown date announced** for retained models `gemini-3.5-flash-lite` and `gemini-3.1-flash-image`.
   - **Rule 6 Gate:** Before editing any default model ID, re-export the full Nov 13 schedule PDF if automated parsing (`_scripts/check_gemini_model_updates.py`) is run, and run `numista_backend/_scripts/verify_vertex_model.py` in staging (`global` and `us-central1`) on project `studio-9101802118-8c9a8` with **zero 404s and verified active quota** for `gemini-4-hydrogen`, `gemini-4-argon`, `gemini-3-pro-image`, and `gemini-3.1-flash-image`.

---

## 4. Phased Implementation Plan

### Phase 1: Centralize & Upgrade Python Backend (`numista_backend` & `numista_ai`)

1. **Central Model Config — `numista_backend/config/__init__.py`**
   - `GEMINI_FLASH_MODEL`: `"gemini-3.8-flash"` → `"gemini-4-hydrogen"`
   - `GEMINI_PRO_MODEL`: `"gemini-3.1-pro-preview"` → `"gemini-4-argon"`
   - `GEMINI_LITE_MODEL`: keep `"gemini-3.5-flash-lite"`
   - `GEMINI_IMAGE_MODEL`: keep `"gemini-3.1-flash-image"` (Nano Banana 2 — overflow/default)
   - Add `GEMINI_IMAGE_PRO_MODEL = os.getenv("GEMINI_IMAGE_PRO_MODEL", "gemini-3-pro-image")` (Nano Banana Pro — first 100/month)
   - Add `GEMINI_IMAGE_PRO_MONTHLY_CAP = int(os.getenv("GEMINI_IMAGE_PRO_MONTHLY_CAP", "100"))`
   - Add `GEMINI_EMBEDDING_MODEL = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2")`

2. **Atomic Image Generation Router — `numista_backend/services/image_model_router.py` (MF-3 & SAG Feedback #1)**
   - **Firestore Counter Document:** `system_metrics/image_gen_quota_{YYYY-MM}` (fields: `pro_count: int`, `updated_at: timestamp`).
   - **Pre-Generation Atomic Transaction (Prevents Concurrency Race):**
     1. Inside `@firestore.transactional`, read `system_metrics/image_gen_quota_{YYYY-MM}`. Initialize `pro_count = 0` if missing.
     2. If `pro_count < GEMINI_IMAGE_PRO_MONTHLY_CAP` (100), atomically increment `pro_count` by `1` *prior* to calling the image API and return `("gemini-3-pro-image", new_count, True)` (`reserved_pro=True`).
     3. If `pro_count >= 100`, do **not** increment; immediately return `("gemini-3.1-flash-image", pro_count, False)`.
   - **Pro API Failure Fallback & Compensating Decrement:**
     - If `reserved_pro=True` and the `gemini-3-pro-image` API call raises an error (429/5xx/timeout/safety/etc.), immediately run a compensating `@firestore.transactional` decrement (`pro_count = max(0, pro_count - 1)`) so failed calls do not burn the 100/month Pro allowance, and retry the generation once using `gemini-3.1-flash-image` (Nano Banana 2).
   - **Zero-PII Logging:** Log only non-PII operational telemetry (`month_key`, `selected_model`, `monthly_pro_count`, `cap`, `fallback_triggered`) — never log user IDs, emails, prompts, or coin ownership metadata.

3. **Ingestion Config — `numista_backend/config/ingestion_config.py`**
   - `CLASSIFIER_MODEL = "gemini-4-hydrogen"`
   - `EXTRACTION_MODEL = "gemini-4-argon"`
   - `FALLBACK_FLASH_MODEL = "gemini-4-hydrogen"`
   - `FALLBACK_PRO_MODEL = "gemini-3.1-pro-preview"` (proven fallback if Argon hits quota)

4. **Eliminate Duplicate Hardcodings in Routes & Services**
   - `numista_backend/routes/deps.py`: Replace `MODEL_FLASH` and `MODEL_PRO` hardcodings with imports from `config` (`GEMINI_FLASH_MODEL`, `GEMINI_PRO_MODEL`).
   - `numista_backend/scan_service/main.py`: Replace `MODEL = "gemini-3.8-flash"` with `os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen")` for page scans; pass `os.getenv("GEMINI_PRO_MODEL", "gemini-4-argon")` into `estate_report_generator.py`.
   - `numista_backend/services/greysheet_service.py`: Update `primary_model: str = "gemini-4-argon"`.
   - `numista_backend/numista_scraper/grading_advisor.py`: Update `PRIMARY_MODEL` → `"gemini-4-argon"` and fallback → `"gemini-4-hydrogen"`.
   - `numista_backend/generate_definitive_catalog.py`, `ingest_banknotes.py`, `load_definitive_catalog.py`: Update `PRIMARY_MODEL` → `"gemini-4-hydrogen"`.
   - `numista_ai/info_bot.py`: Update `GEMINI_MODEL` → `"gemini-4-hydrogen"` (keep `EMBEDDING_MODEL = "gemini-embedding-2"`).
   - `numista_backend/main.py`: Explicitly pass `types.ThinkingConfig(thinking_level="low")` for fast JSON extraction (`identify_*`, `analyze_checklist`) and `thinking_level="medium"` for `deep_dive` / `estimate_value_*`.

---

### Phase 2: Flutter App (`numista_mobile`) & Cloud Functions (`numista_backend/functions`)

1. **Flutter (`firebase_ai: ^3.10.0` + `firebase_remote_config`) — `numista_mobile/` (SAG Feedback V2 #1 & #2)**
   - Add `firebase_remote_config` to `numista_mobile/pubspec.yaml` so model IDs can be hot-swapped or rolled back instantly without an App Store / Play Store binary release.
   - Create `numista_mobile/lib/config/ai_config.dart` defining the **full centralized model suite** backed by `FirebaseRemoteConfig.instance.getString(...)`, using the static constants **only as fallback defaults** when Remote Config is unset or offline:
     ```dart
     class AiConfig {
       static const String defaultFlashModel     = 'gemini-4-hydrogen';
       static const String defaultProModel       = 'gemini-4-argon';
       static const String defaultLiteModel      = 'gemini-3.5-flash-lite';
       static const String defaultImageModel     = 'gemini-3.1-flash-image';
       static const String defaultImageProModel  = 'gemini-3-pro-image';
       static const String defaultEmbeddingModel = 'gemini-embedding-2';

       static String get flashModel     => _get('gemini_flash_model', defaultFlashModel);
       static String get proModel       => _get('gemini_pro_model', defaultProModel);
       static String get liteModel      => _get('gemini_lite_model', defaultLiteModel);
       static String get imageModel     => _get('gemini_image_model', defaultImageModel);
       static String get imageProModel  => _get('gemini_image_pro_model', defaultImageProModel);
       static String get embeddingModel => _get('gemini_embedding_model', defaultEmbeddingModel);
     }
     ```
     (Where `_get(key, fallback)` safely reads `FirebaseRemoteConfig.instance.getString(key)` inside a `try/catch` and returns `fallback` if empty or uninitialized, plus an `init()` helper that sets `setDefaults(...)` and calls `fetchAndActivate()` non-blockingly.)
   - Update `numista_mobile/lib/screens/coin_detail_screen.dart` (line 313) from `'gemini-3.8-flash'` → `AiConfig.flashModel`, with `GenerationConfig(thinkingConfig: ThinkingConfig.withThinkingLevel(ThinkingLevel.medium))` for interactive coin insights.
   - Update `numista_mobile/lib/services/coin_normalizer_service.dart` (line 173) from `'gemini-3.8-flash'` → `AiConfig.flashModel`, with `GenerationConfig(thinkingConfig: ThinkingConfig.withThinkingLevel(ThinkingLevel.low))` for fast structured normalization.

2. **Firebase Cloud Functions & Node.js Services**
   - `numista_backend/functions/feedbackIntelligence.js` (line 70): `"gemini-3.8-flash"` → `process.env.GEMINI_FLASH_MODEL || "gemini-4-hydrogen"`.
   - `numista_backend/functions/mappingController.js` (line 25): `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.
   - `numista_backend/mappingController.js` (line 27) & `numista_backend/integration_service.js` (line 19): `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.

---

### Phase 3: Hardware, QA/QC, & Utility Scripts Cleanup

1. **Migrate Deprecated `google.generativeai` SDK to `google-genai` (SAG Feedback #2)**
   - `numista_hardware/coin_engine.py`: Replace `import google.generativeai as genai` and `'gemini-3.8-flash'` with `from google import genai` and `'gemini-4-hydrogen'`.
   - `numista_qc/layer_4_self_update/feedback_miner.py` & `test_synthesizer.py`: Migrate `google.generativeai` → `google-genai` and default to `'gemini-4-hydrogen'`.
   - `numista_hardware/identify_coin.py`: Update `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.

2. **Update Utility, Image, & Test Scripts**
   - `numista_qa_runner/preflight_beta_audit.py` (line 35): Update `assert "gemini-3" in GEMINI_FLASH_MODEL` → `assert any(v in GEMINI_FLASH_MODEL for v in ("gemini-3", "gemini-4"))`.
   - `numista_qa_runner/qa_estate_report_tester.py` (line 89): Update `"gemini-3.8-flash"` → `"gemini-4-argon"`.
   - `numista_backend/_scripts/*.py`: Update remaining `"gemini-3.5-flash"` scripts (`auto_annotate_checklist_dataset.py`, `auto_label_receipts.py`, `build_image_index.py`, `extract_mint_programs.py`, `heal_eric_collection.py`, `inspect_beta_scans.py`, `intake_banknote_images.py`, `kaggle_vision_ingest.py`, `scan_multipage.py`, `write_annotator.py`, `debug_gemini*.py`) to import `GEMINI_FLASH_MODEL` from `config` (or `"gemini-4-hydrogen"`).
   - `numista_backend/_scripts/coin_image_pipeline.py`, `generate_gap_images.py`, and `numista_scraper/agent.py`: Replace `'imagen-3.0-generate-002'` with the shared atomic `image_model_router.py` (`gemini-3-pro-image` for first 100/month, then `gemini-3.1-flash-image`).
   - `numista_hardware/Original_logic/services/geminiService.ts` & `ngcService.ts`: Update `'gemini-3-flash-preview'` → `'gemini-4-hydrogen'` and `'gemini-3-pro-preview'` → `'gemini-4-argon'` (or archive if unused).
   - `numista_tests/generate_report.js` & `numista_qc/run_qc.ps1`: Update expected model ID assertions to match `gemini-4-hydrogen` and `gemini-4-argon`.

---

## 5. Golden-Set Benchmark Specification (MF-2)

Before flipping any production default, execute a controlled **Before vs. After** benchmark in staging comparing baseline (`gemini-3.8-flash` / `gemini-3.1-pro-preview`) against candidate (`gemini-4-hydrogen` / `gemini-4-argon`):

| Workload | Exact Repo Fixtures / Inputs | Accuracy Metrics Measured | Cost & Latency Metrics | Pass / Fail Gate |
| :--- | :--- | :--- | :--- | :--- |
| **Coins (10 samples)** | 10 representative coin scan images from QA benchmark set (covering US/World, mint marks, slabbed vs. raw) | Exact match on **Year**, **Mint Mark**, **Denomination**, **Country**, and **Catalog/Grade JSON validity** | Input/output/thinking tokens, estimated USD/10 calls, p50 & p95 latency | Candidate accuracy **>= Baseline** (and >= 95% JSON schema validity); total cost within 70/30 budget |
| **Invoices (3 samples)** | `numista_tests/fixtures/invoices/sample_receipt_1.pdf`, `sample_receipt_2.pdf`, `sample_receipt_3.pdf` | Line-item count match, **Total/Subtotal/Tax exact numeric match**, vendor/date extraction | Input/output/thinking tokens, USD/3 invoices, p95 latency | **100% numeric total accuracy** across all 3 PDFs; line-item F1 >= Baseline |
| **Estate Report (1 sample)** | `numista_qa_runner/qa_estate_report_tester.py` end-to-end run | Valuation consistency, zero hallucinated catalog/grade figures, complete section schema | Input/output/thinking tokens, USD/report, generation time | **Zero factual/math regressions** vs. `gemini-3.1-pro-preview` baseline |

---

## 6. Verification Checklist & Production Deploy Gate (Rule 8 & MF-6)

1. **Model Availability Smoke Test (MF-5):** `python numista_backend/_scripts/verify_vertex_model.py --model gemini-4-hydrogen` and `--model gemini-4-argon` (plus `gemini-3-pro-image` and `gemini-3.1-flash-image`) return exit code 0 with zero 404s.
2. **Backend Unit & Regression Tests:** `pytest numista_backend/tests/ numista_tests/` passes (exit code 0), including new unit tests for `image_model_router.py` (counts 1–100 → Pro, count > 100 → Flash Image, Pro error → compensating decrement + Flash Image fallback).
3. **Preflight Audit:** `python numista_qa_runner/preflight_beta_audit.py` passes (exit code 0).
4. **Frontend Static Analysis:** `cd numista_mobile && flutter analyze` passes with 0 errors.
5. **Golden-Set Benchmark:** Section 5 benchmark completes with all Pass/Fail gates green.
6. **Production Deploy Gate (MF-6):** Code changes are committed and pushed **only to `dev`**. Production model defaults (`dev` → `main` / live site) may be flipped **only after** the Golden-Set comparison passes **and Founder Eric explicitly types `YES`**.
