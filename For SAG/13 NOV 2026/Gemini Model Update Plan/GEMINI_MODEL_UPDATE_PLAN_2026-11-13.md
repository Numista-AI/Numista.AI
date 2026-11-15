# Gemini Model Update Implementation Plan (70/30 Accuracy-to-Cost Optimization)

**Date:** November 13, 2026  
**Prepared for:** Numista.AI Engineering & SAG Review  
**Reference Schedule:** `Gemini Deprecation Schedules/Gemini deprecations 13 NOV 2026.pdf` (and `Gemini deprecations 2 SEPT 2026.pdf`)  
**Optimization Target:** **70% Accuracy & Quality / 30% Cost Efficiency**

---

## 1. Executive Summary & Decision Framework

Numista.AI currently runs a mix of **Gemini 3.8 Flash**, **Gemini 3.1 Pro Preview**, **Gemini 3.5 Flash Lite**, **Gemini 3.1 Flash Image**, **Gemini Embedding 2**, and several legacy **Gemini 3.5 / 3.0 / Imagen 3** hardcodings across backend services, Flutter (`firebase_ai`), Firebase Cloud Functions, hardware scripts, and QA/QC tooling.

With the release of the **Gemini 4** family (`gemini-4-argon` on Oct 13, 2026; `gemini-4-carbon` on Nov 10, 2026; `gemini-4-hydrogen` on Nov 12, 2026 — all with *No shutdown date announced*), we can upgrade our stack using a **workload-tiered routing strategy** tuned to a **70% Accuracy / 30% Cost Efficiency** split:

| Workload Tier | Recommended Model | Current Model(s) | Why This Model (vs. `gemini-4-hydrogen` Medium) |
| :--- | :--- | :--- | :--- |
| **1. High-Stakes Extraction, Valuation & Complex Reasoning** *(PDF Invoices, Checklists, Estate Reports, Greysheet Resolution, Grading Advisor)* | **`gemini-4-argon`** (`thinking_level="medium"`) | `gemini-3.1-pro-preview`, `gemini-3.8-flash` | **70% Accuracy driver:** Financial/legal outputs (estate PDFs, multi-page invoices, mint-mark/grade disambiguation) have high error cost. `gemini-4-argon` is an efficient frontier reasoning model with stronger multi-step verification and JSON schema adherence than `gemini-4-hydrogen`, while using far fewer thinking tokens than `gemini-4-carbon` ($2–$4/1M in, $10–$20/1M out, 95% cached input discount). |
| **2. Interactive Multimodal Vision, Chat & High-Volume Classification** *(Coin/Banknote/Group Photo ID, Slab OCR, Binder Scan, Morgan AI Chat, Coin Detail Insights, Normalization, Feedback Triage)* | **`gemini-4-hydrogen`** (`thinking_level="low"` for OCR/JSON, `"medium"` for Chat/Insights) | `gemini-3.8-flash`, `gemini-3.5-flash` | **30% Cost + Speed driver:** High-frequency, latency-sensitive user interactions. `gemini-4-hydrogen` is the Gemini 4 Flash tier (~$0.75/1M in, ~$3.75/1M out) with a 1M unified context window and adjustable `thinking_level`. Using `low` thinking on structured OCR/normalization avoids paying for unnecessary reasoning tokens. |
| **3. Lightweight Fallbacks & Trivial Routing** *(Chat/Vision Fallback, Simple Header Mapping)* | **`gemini-3.5-flash-lite`** *(keep until a Gemini 4 Lite is released)* | `gemini-3.5-flash-lite` | **Better fit than `gemini-4-hydrogen` (Med):** For resilience fallbacks and trivial text mapping, `gemini-3.5-flash-lite` has no announced shutdown date and avoids Hydrogen's `medium` thinking-token overhead. |
| **4. Vector Embeddings / RAG** *(Morgan AI Knowledge Base, FAISS Indexer, Brain-to-RAG)* | **`gemini-embedding-2`** *(keep)* | `gemini-embedding-2` | **Better fit than `gemini-4-hydrogen` (Med):** `gemini-4-hydrogen` is a generative model, not an embedding model. `gemini-embedding-2` (1536-dim MRL, $0.20/1M text tokens, $0.10 batch) is purpose-built for cosine-similarity vector retrieval. |
| **5. Image Generation / Reconstruction** *(Missing Coin Historical Reconstruction, Gap Image Scripts)* | **Tiered:** **`gemini-3-pro-image`** (Nano Banana Pro) for the **first 100 generations/month**, then **`gemini-3.1-flash-image`** (Nano Banana 2) for the remainder | `gemini-3.1-flash-image`, `imagen-3.0-generate-002` | **Accuracy-first with hard cost cap:** Coin typography (*"LIBERTY"*, *"E PLURIBUS UNUM"*, dates, mint marks) is paramount, so Nano Banana Pro handles the first 100/month (hard-capped at ~$13.40/mo at 1K/2K), then auto-routes to Nano Banana 2 (~$0.067/img). `gemini-4-hydrogen` cannot generate images. |
| **6. Known-Template OCR / Forms** *(Known Checklist Formats, Standard Invoices)* | **Google Cloud Document AI** *(keep as primary; `gemini-4-argon` fallback)* | Document AI + `gemini-3.8-flash` | **Better fit than `gemini-4-hydrogen` (Med):** Deterministic layout/table extraction for known templates avoids LLM hallucination and lowers per-page cost. |

> **Why not `gemini-4-carbon`?** At standard frontier rates ($4.00/$20.00 per 1M tokens) plus heavy internal thinking-token consumption, `gemini-4-carbon` would violate the 30% cost-efficiency constraint on routine Numista.AI workloads. `gemini-4-argon` captures ~95% of frontier reasoning quality at much lower latency and thinking-token burn.

---

## 2. Pre-Flight Requirements (Rule 6 & Verification)

1. **Deprecation PDF Completeness:** `Gemini Deprecation Schedules/Gemini deprecations 13 NOV 2026.pdf` currently has **Page 1** (Gemini 4 table: `gemini-4-hydrogen`, `gemini-4-carbon`, `gemini-4-argon`) and **Pages 2–4 blank** (from print-to-PDF of a scrollable container). Before running `_scripts/check_gemini_model_updates.py`, re-export the full schedule PDF if needed for automated parsing, or verify `gemini-3.5-flash-lite` and `gemini-3.1-flash-image` remain shutdown-free.
2. **Vertex AI Endpoint & Region Verification:** Run `numista_backend/_scripts/verify_vertex_model.py` against `gemini-4-hydrogen` and `gemini-4-argon` in both `global` and `us-central1` to confirm project `studio-9101802118-8c9a8` has active quota and no 404s before changing production defaults.
3. **`thinking_level` Parameter Support:** Confirm `google-genai` SDK version in `numista_backend/requirements.txt` supports `ThinkingConfig(thinking_level=...)` for Gemini 4 models so we can explicitly set `low` vs `medium` per endpoint.

---

## 3. Phased Implementation Plan

### Phase 1: Centralize & Upgrade Python Backend (`numista_backend` & `numista_ai`)

1. **Central Model Config — `numista_backend/config/__init__.py`**
   - Update `GEMINI_FLASH_MODEL` default: `"gemini-3.8-flash"` → `"gemini-4-hydrogen"`
   - Update `GEMINI_PRO_MODEL` default: `"gemini-3.1-pro-preview"` → `"gemini-4-argon"`
   - Keep `GEMINI_LITE_MODEL`: `"gemini-3.5-flash-lite"`
   - Keep `GEMINI_IMAGE_MODEL`: `"gemini-3.1-flash-image"` (Nano Banana 2 — overflow/default)
   - Add `GEMINI_IMAGE_PRO_MODEL = os.getenv("GEMINI_IMAGE_PRO_MODEL", "gemini-3-pro-image")` (Nano Banana Pro — first 100/month)
   - Add `GEMINI_IMAGE_PRO_MONTHLY_CAP = int(os.getenv("GEMINI_IMAGE_PRO_MONTHLY_CAP", "100"))`
   - Add a shared image-routing helper (e.g., `services/image_model_router.py`) backed by an atomic Firestore monthly counter (`system_metrics/image_gen_quota_{YYYY-MM}`) that returns `GEMINI_IMAGE_PRO_MODEL` for counts `<= 100` and automatically falls back to `GEMINI_IMAGE_MODEL` above 100 (or on Pro error).
   - Add `GEMINI_EMBEDDING_MODEL = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2")`

2. **Ingestion Config — `numista_backend/config/ingestion_config.py`**
   - `CLASSIFIER_MODEL = "gemini-4-hydrogen"` (fast document classification)
   - `EXTRACTION_MODEL = "gemini-4-argon"` (complex checklist/invoice row extraction)
   - `FALLBACK_FLASH_MODEL = "gemini-4-hydrogen"`
   - `FALLBACK_PRO_MODEL = "gemini-3.1-pro-preview"` (proven fallback if Argon hits quota)

3. **Eliminate Duplicate Hardcodings in Routes & Services**
   - `numista_backend/routes/deps.py`: Replace hardcoded `MODEL_FLASH = "gemini-3.8-flash"` and `MODEL_PRO = "gemini-3.1-pro-preview"` with imports from `config` (`GEMINI_FLASH_MODEL`, `GEMINI_PRO_MODEL`).
   - `numista_backend/scan_service/main.py`: Update `MODEL` from `"gemini-3.8-flash"` → `os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen")` for page scans; pass `os.getenv("GEMINI_PRO_MODEL", "gemini-4-argon")` into `estate_report_generator.py` for Estate Reports.
   - `numista_backend/services/greysheet_service.py`: Update default `primary_model` parameter from `"gemini-3.8-flash"` → `"gemini-4-argon"` (pricing resolution benefits from Argon's reasoning accuracy; low call volume).
   - `numista_backend/numista_scraper/grading_advisor.py`: Update `PRIMARY_MODEL` → `"gemini-4-argon"` and fallback → `"gemini-4-hydrogen"`.
   - `numista_backend/generate_definitive_catalog.py`, `ingest_banknotes.py`, `load_definitive_catalog.py`: Update `PRIMARY_MODEL` → `"gemini-4-hydrogen"`.
   - `numista_ai/info_bot.py`: Update `GEMINI_MODEL` → `"gemini-4-hydrogen"` (keep `EMBEDDING_MODEL = "gemini-embedding-2"`).
   - `numista_backend/main.py`: Update `deep_dive` / `estimate_value_*` / `analyze_checklist` / `identify_*` to pass explicit `thinking_level="low"` for fast JSON extraction and `"medium"` for deep dives/valuations.

---

### Phase 2: Flutter App (`numista_mobile`) & Cloud Functions (`numista_backend/functions`)

1. **Flutter (`firebase_ai`) — `numista_mobile/`**
   - Create a single config constant (e.g., `lib/config/ai_config.dart`: `static const String flashModel = 'gemini-4-hydrogen';`) so model IDs are never duplicated across screens/services.
   - Update `lib/screens/coin_detail_screen.dart` (`_loadAiInsight`, line 313) from `'gemini-3.8-flash'` → `AiConfig.flashModel` (`'gemini-4-hydrogen'`).
   - Update `lib/services/coin_normalizer_service.dart` (line 173) from `'gemini-3.8-flash'` → `AiConfig.flashModel` (`'gemini-4-hydrogen'`).

2. **Firebase Cloud Functions & Node.js Services**
   - `numista_backend/functions/feedbackIntelligence.js` (line 70): `"gemini-3.8-flash"` → `process.env.GEMINI_FLASH_MODEL || "gemini-4-hydrogen"`.
   - `numista_backend/functions/mappingController.js` (line 25): `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.
   - `numista_backend/mappingController.js` (line 27) & `numista_backend/integration_service.js` (line 19): `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.

---

### Phase 3: Hardware, QA/QC, & Utility Scripts Cleanup

1. **Migrate Deprecated `google.generativeai` SDK to `google-genai`**
   - `numista_hardware/coin_engine.py`: Replace `import google.generativeai as genai` + `'gemini-3.8-flash'` with `google-genai` + `'gemini-4-hydrogen'`.
   - `numista_qc/layer_4_self_update/feedback_miner.py` & `test_synthesizer.py`: Migrate from `google.generativeai` to `google-genai` and default to `'gemini-4-hydrogen'`.
   - `numista_hardware/identify_coin.py`: Update `'gemini-3.8-flash'` → `'gemini-4-hydrogen'`.

2. **Update Utility & Test Scripts**
   - `numista_qa_runner/preflight_beta_audit.py` (line 35): Update `assert "gemini-3" in GEMINI_FLASH_MODEL` → `assert any(v in GEMINI_FLASH_MODEL for v in ("gemini-3", "gemini-4"))`.
   - `numista_qa_runner/qa_estate_report_tester.py` (line 89): Update `"gemini-3.8-flash"` → `"gemini-4-argon"`.
   - `numista_backend/_scripts/*.py`: Update remaining `"gemini-3.5-flash"` scripts (`auto_annotate_checklist_dataset.py`, `auto_label_receipts.py`, `build_image_index.py`, `extract_mint_programs.py`, `heal_eric_collection.py`, `inspect_beta_scans.py`, `intake_banknote_images.py`, `kaggle_vision_ingest.py`, `scan_multipage.py`, `write_annotator.py`, `debug_gemini*.py`) to import `GEMINI_FLASH_MODEL` from `config` (or `"gemini-4-hydrogen"`).
   - `numista_backend/_scripts/coin_image_pipeline.py` & `generate_gap_images.py` (and `numista_scraper/agent.py`): Replace `'imagen-3.0-generate-002'` with the shared monthly-capped image router (`gemini-3-pro-image` for the first 100/month, then `gemini-3.1-flash-image`).
   - `numista_hardware/Original_logic/services/geminiService.ts` & `ngcService.ts`: Update `'gemini-3-flash-preview'` → `'gemini-4-hydrogen'` and `'gemini-3-pro-preview'` → `'gemini-4-argon'` (or archive if unused).
   - `numista_tests/generate_report.js` & `numista_qc/run_qc.ps1`: Update expected model ID assertions to match `gemini-4-hydrogen` and `gemini-4-argon`.

---

## 4. Verification & Rollout Checklist (Rule 8 Compliant)

Before merging to `dev` (and never touching `main` without explicit owner approval):
1. **Model Availability Smoke Test:** `python numista_backend/_scripts/verify_vertex_model.py --model gemini-4-hydrogen` and `--model gemini-4-argon`.
2. **Backend Unit & Regression Tests:** `pytest numista_backend/tests/ numista_tests/` (all mocked & integration tests pass with exit code 0).
3. **Preflight Audit:** `python numista_qa_runner/preflight_beta_audit.py` passes.
4. **Frontend Static Analysis:** `cd numista_mobile && flutter analyze` passes with 0 errors.
5. **Staging Golden Set Comparison:** Run a 10-coin + 3-invoice + 1-estate-report golden benchmark comparing `gemini-3.8-flash` / `3.1-pro-preview` vs `gemini-4-hydrogen` / `gemini-4-argon` to verify accuracy uplift and token cost before deploying to production.
