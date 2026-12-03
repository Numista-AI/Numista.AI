import os
import sys
import json
import logging
import tempfile
from pathlib import Path
import requests as _requests
from google import genai
from dotenv import load_dotenv
from pydantic import BaseModel, Field
from typing import Optional, List

logger = logging.getLogger(__name__)


def _generate_identify(client, contents, config):
    """Neon primary, then Hydrogen, then Lite. API-key auth stays with the caller."""
    last_error = None
    chain = []
    for name in (
        os.getenv("GEMINI_ACCURACY_MODEL", "gemini-4-neon"),
        os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen"),
        os.getenv("GEMINI_LITE_MODEL", "gemini-3.5-flash-lite"),
    ):
        if name and name not in chain:
            chain.append(name)
    for model_id in chain:
        model_config = config
        if not str(model_id).lower().startswith("gemini-4-") and hasattr(config, "model_copy"):
            model_config = config.model_copy(update={"thinking_config": None})
        try:
            return client.models.generate_content(
                model=model_id,
                contents=contents,
                config=model_config,
            )
        except Exception as exc:
            last_error = exc
            logger.warning("Identify model %s failed", model_id)
    if last_error is not None:
        raise last_error
    raise RuntimeError("Identify model chain was empty")

# --- CONFIGURATION ---
# Lazy Initialization: never crash at import time when .env is not bundled in .exe
_HERE = Path(__file__).parent
if not getattr(sys, "frozen", False):
    load_dotenv(_HERE / ".env")
load_dotenv(Path(os.environ.get("APPDATA", str(Path.home()))) / "NumistaAI" / ".env")

_genai_client = None


def _get_genai_client():
    """Return a cached Gemini client using GOOGLE_API_KEY (if configured) or Vertex AI ADC."""
    global _genai_client
    if _genai_client is not None:
        return _genai_client
    api_key = (os.getenv("GOOGLE_API_KEY") or "").strip()
    if api_key:
        _genai_client = genai.Client(api_key=api_key)
        return _genai_client
    try:
        _genai_client = genai.Client(
            vertexai=True,
            project=os.getenv("GOOGLE_CLOUD_PROJECT", "studio-9101802118-8c9a8"),
            location=os.getenv("GOOGLE_CLOUD_LOCATION", "us-central1"),
        )
        return _genai_client
    except Exception as exc:
        raise RuntimeError(
            "Gemini client unavailable: set GOOGLE_API_KEY in %APPDATA%\\NumistaAI\\.env "
            f"or configure Google Cloud ADC ({exc})."
        ) from exc

# ─── Pydantic Models for Response Schemas ─────────────────────────────────────

class Pass1CoinData(BaseModel):
    obverse_image: str = Field(description="Must be 'A' or 'B'")
    year: Optional[int] = Field(description="The 4-digit mint year of the coin, or null if unknown/unreadable")
    country: str = Field(description="The country of issue, e.g. 'United States'")
    denomination: str = Field(description="The denomination of the coin, e.g. 'Quarter Dollar'")
    program_series: str = Field(description="The program or series name, e.g. '50 State Quarters' or 'None'")
    theme_subject: str = Field(description="The theme or subject, e.g. 'New Jersey - Crossroads of the Revolution'")
    mint_mark: str = Field(description="The mint mark letter(s) found on the coin, e.g. 'P', 'D', 'S', or 'None (P)'")
    grade: str = Field(description="The estimated grade of the coin, e.g. 'AU-58', 'MS-63', 'VF-20', etc.")
    is_silver: bool = Field(description="True if the coin contains silver, False otherwise")
    metal_content: str = Field(description="The metal composition string, e.g. 'Clad (Copper-Nickel)' or '90% Silver, 10% Copper'")
    file_slug: str = Field(description="A clean filename-safe slug, e.g. '1999_New_Jersey_State_Quarter'")
    report: str = Field(description="A brief paragraph summarizing the coin's key features, history, and numismatic significance.")

class Pass2VerificationData(BaseModel):
    identification_confirmed: bool = Field(description="True if the user's scan matches the initial identification, False if it is a different coin")
    corrected_denomination: Optional[str] = Field(default=None, description="The corrected denomination if the initial ID was wrong, otherwise null")
    corrected_year: Optional[int] = Field(default=None, description="The corrected year if the initial ID was wrong, otherwise null")
    refined_grade: str = Field(description="The refined grade estimate, e.g. 'MS-64' or 'VF-30'")
    errors_detected: List[str] = Field(default_factory=list, description="List of any die errors or varieties detected, e.g. ['DDO', 'DDR'], or empty list if none")
    condition_notes: str = Field(description="Brief assessment of the coin's condition, wear, or damage")
    confidence: str = Field(description="Confidence level: 'HIGH', 'MEDIUM', or 'LOW'")
    verification_report: str = Field(description="A detailed paragraph summarizing the verification comparison")

# ─── Robust JSON Parsing & Truncation Repair Helper ────────────────────────────

def safe_parse_json(text: str) -> dict:
    """Attempts to parse JSON from the raw text, applying custom repairs if it fails."""
    try:
        # Standard attempt
        return json.loads(text)
    except Exception as e:
        logger.warning(f"[JSON-REPAIR] Standard JSON load failed: {e}. Trying cleanup...")
        
    cleaned = text.strip()
    if cleaned.startswith("```"):
        # Strip markdown fences
        first_nl = cleaned.find("\n")
        if first_nl != -1:
            cleaned = cleaned[first_nl:].strip()
        if cleaned.endswith("```"):
            cleaned = cleaned[:-3].strip()
            
    # Attempt parsing cleaned string
    try:
        return json.loads(cleaned)
    except Exception:
        pass
        
    # Apply repeating pattern repair
    # Check for repeating suffix of size 2 to 50 characters repeating 3+ times
    for sz in range(2, 50):
        if len(cleaned) < sz * 3:
            continue
        chunk1 = cleaned[-sz:]
        chunk2 = cleaned[-2*sz:-sz]
        chunk3 = cleaned[-3*sz:-2*sz]
        if chunk1 == chunk2 == chunk3:
            logger.info(f"[JSON-REPAIR] Detected repeating suffix of size {sz}: {repr(chunk1)}")
            while cleaned.endswith(chunk1):
                cleaned = cleaned[:-sz].strip()
            break
            
    # Scan characters to close unclosed strings and braces
    in_string = False
    escape = False
    for char in cleaned:
        if char == '\\' and not escape:
            escape = True
        elif char == '"' and not escape:
            in_string = not in_string
            escape = False
        else:
            escape = False
            
    if in_string:
        cleaned += '"'
        
    open_braces = 0
    open_brackets = 0
    in_string = False
    escape = False
    for char in cleaned:
        if char == '\\' and not escape:
            escape = True
        elif char == '"' and not escape:
            in_string = not in_string
            escape = False
        elif not in_string:
            if char == '{':
                open_braces += 1
            elif char == '}':
                open_braces = max(0, open_braces - 1)
            elif char == '[':
                open_brackets += 1
            elif char == ']':
                open_brackets = max(0, open_brackets - 1)
            escape = False
        else:
            escape = False
            
    if open_brackets > 0:
        cleaned += ']' * open_brackets
    if open_braces > 0:
        cleaned += '}' * open_braces
        
    try:
        repaired = json.loads(cleaned)
        logger.info("[JSON-REPAIR] Successfully repaired malformed JSON output!")
        return repaired
    except Exception as repair_err:
        logger.error(f"[JSON-REPAIR] Repair failed: {repair_err}. Cleaned input: {cleaned}")
        raise repair_err

MANIFEST_PATH = 'numista_database_ready (1).csv'

# ── Reference Library (Firestore) ────────────────────────────────────────────
# Lazy-loaded to avoid slowing startup if Firestore isn't available.
_ref_db = None
_ref_db_init_attempted = False

def _get_ref_db():
    """Return a cached Firestore client for querying reference_library via ADC."""
    global _ref_db, _ref_db_init_attempted
    if _ref_db_init_attempted:
        return _ref_db
    _ref_db_init_attempted = True
    try:
        from google.cloud import firestore as _fs
        _ref_db = _fs.Client(project="studio-9101802118-8c9a8")
        return _ref_db
    except Exception as e:
        logger.warning(f"[REF] Could not init Firestore for reference library: {e}")
        _ref_db = None
        return None


def _normalize_denom(raw: str) -> str:
    """Map free-form denomination strings to canonical reference_library values."""
    s = raw.lower().strip()
    if 'cent' in s or 'penny' in s or '1c' in s:   return 'Cent'
    if 'nickel' in s or '5c' in s:                   return 'Nickel'
    if 'dime' in s or '10c' in s:                    return 'Dime'
    if 'quarter' in s or '25c' in s:                 return 'Quarter'
    if 'half' in s or '50c' in s:                    return 'Half Dollar'
    if 'dollar' in s or '$1' in s:                   return 'Dollar'
    return raw


def _fetch_reference_images(denomination: str, year: int, max_images: int = 3):
    """
    Query Firestore reference_library for images matching the denomination
    and year (±5). Returns a list of dicts: {gcs_url, year, denomination, side}.
    """
    db = _get_ref_db()
    if db is None:
        return []

    norm = _normalize_denom(denomination)
    year_low = year - 5 if year else 0
    year_high = year + 5 if year else 9999

    try:
        from google.cloud.firestore_v1.base_query import FieldFilter

        q = db.collection("reference_library") \
              .where(filter=FieldFilter("denomination", "==", norm)) \
              .limit(30)
        # Try with year range filter (requires composite index)
        try:
            if year:
                q = db.collection("reference_library") \
                      .where(filter=FieldFilter("denomination", "==", norm)) \
                      .where(filter=FieldFilter("year_int", ">=", year_low)) \
                      .where(filter=FieldFilter("year_int", "<=", year_high)) \
                      .limit(30)
            docs = list(q.stream())
        except Exception:
            # Fall back to denomination-only if composite index missing
            docs = list(
                db.collection("reference_library")
                  .where(filter=FieldFilter("denomination", "==", norm))
                  .limit(30)
                  .stream()
            )

        results = []
        for doc in docs:
            d = doc.to_dict()
            url = d.get("gcs_url", "")
            if url:
                yr_str = d.get("year") or "Unknown"
                results.append({
                    "gcs_url": url,
                    "year": str(yr_str),
                    "denomination": d.get("denomination", ""),
                    "side": d.get("side", ""),
                })

        # Sort by year proximity (safe for None/non-numeric years)
        if year:
            def _year_dist(r):
                try:
                    return abs(int(r["year"]) - year)
                except (ValueError, TypeError):
                    return 9999
            results.sort(key=_year_dist)

        chosen = results[:max_images]
        logger.info(f"[REF] Found {len(results)} reference images for {norm} "
                     f"~{year}, using {len(chosen)}")
        return chosen

    except Exception as e:
        logger.warning(f"[REF] Reference library query failed: {e}")
        return []


# Lazy-loaded GCS client
_storage_client = None

def _get_storage_client():
    """Return an authenticated GCS client."""
    global _storage_client
    if _storage_client is not None:
        return _storage_client
    try:
        from google.cloud import storage as _gs
        db = _get_ref_db() # Reuses auth logic from Firestore helper
        if db:
            _storage_client = _gs.Client(credentials=db._credentials, project=db.project)
        else:
            _storage_client = _gs.Client()
        return _storage_client
    except Exception as e:
        logger.warning(f"[REF] Could not init GCS client: {e}")
        return None

def _download_temp(url: str, suffix: str = ".jpg") -> str | None:
    """Download a reference image to a temp file using the GCS client."""
    client = _get_storage_client()
    if not client:
        return None

    try:
        # Extract bucket and blob from https://storage.googleapis.com/BUCKET/BLOB
        if "storage.googleapis.com" in url:
            parts = url.replace("https://storage.googleapis.com/", "").split("/", 1)
            if len(parts) == 2:
                bucket_name, blob_name = parts
                bucket = client.bucket(bucket_name)
                blob = bucket.blob(blob_name)
                
                tmp = tempfile.NamedTemporaryFile(delete=False, suffix=suffix)
                blob.download_to_filename(tmp.name)
                tmp.close()
                return tmp.name

        # Fallback to requests if it's not a standard GCS URL
        resp = _requests.get(url, timeout=15)
        resp.raise_for_status()
        tmp = tempfile.NamedTemporaryFile(delete=False, suffix=suffix)
        tmp.write(resp.content)
        tmp.close()
        return tmp.name
    except Exception as e:
        logger.warning(f"[REF] Download failed for {url}: {e}")
        return None


# ─── Pass 2: Verification with Reference Images ─────────────────────────────
def _run_verification_pass(coin_data: dict, img_a, img_b):
    """
    After the initial identification, fetch reference images from the library
    and run a second Gemini pass for verification, grade refinement, and
    error/variety detection.

    Modifies coin_data in-place with any refinements. Returns coin_data.
    """
    denom = coin_data.get("denomination", "")
    year = coin_data.get("year")
    if not denom or not year:
        logger.info("[REF] Skipping verification pass — no denomination/year")
        return coin_data

    refs = _fetch_reference_images(denom, year)
    if not refs:
        logger.info("[REF] No reference images found — skipping verification pass")
        return coin_data

    # Download reference images and upload to Gemini
    genai_client = _get_genai_client()
    ref_uploads = []
    ref_temp_paths = []
    ref_captions = []
    for ref in refs:
        tmp_path = _download_temp(ref["gcs_url"])
        if tmp_path:
            try:
                uploaded = genai_client.files.upload(file=tmp_path)
                ref_uploads.append(uploaded)
                ref_temp_paths.append(tmp_path)
                ref_captions.append(
                    f"{ref['denomination']} {ref['year']} ({ref['side']})"
                )
            except Exception as e:
                logger.warning(f"[REF] Upload to Gemini failed: {e}")
                os.unlink(tmp_path)

    if not ref_uploads:
        logger.info("[REF] Could not upload any reference images — skipping")
        return coin_data

    try:
        # Build reference caption block
        ref_list = "\n".join(
            f"  - Reference Image {i+1}: {cap}"
            for i, cap in enumerate(ref_captions)
        )

        verification_prompt = f"""You are a senior numismatist performing a VERIFICATION PASS.

An AI system has already identified a coin as:
  - Year: {coin_data.get('year')}
  - Country: {coin_data.get('country')}
  - Denomination: {coin_data.get('denomination')}
  - Program/Series: {coin_data.get('program_series')}
  - Theme/Subject: {coin_data.get('theme_subject')}
  - Mint Mark: {coin_data.get('mint_mark')}
  - Grade: {coin_data.get('grade')}
  - Metal: {coin_data.get('metal_content')}

You are given:
  - The user's ACTUAL SCAN (Image A and Image B, same order as Pass 1)
  - {len(ref_uploads)} REFERENCE IMAGES from a verified catalog:
{ref_list}

Your tasks:
1. VERIFY: Compare the user's scan against the reference images. Do they match the stated identification? If the initial ID is WRONG, provide the correct identification.
2. GRADE REFINEMENT: Based on visual comparison with the reference specimens, refine the grade estimate. Note wear patterns, luster, strike quality, and surface marks visible under microscope magnification.
3. ERROR/VARIETY CHECK: Look carefully for die varieties, doubled dies (DDO/DDR), repunched mint marks (RPM), off-center strikes, die cracks, cuds, or any other errors. Compare against the reference images to distinguish genuine errors from normal die characteristics.
4. CONDITION NOTES: Any significant contact marks, cleaning evidence, environmental damage, or toning worth noting.

Return ONLY a valid JSON object:
{{
  "identification_confirmed": bool,
  "corrected_denomination": string or null (only if initial ID was wrong),
  "corrected_year": int or null (only if initial ID was wrong),
  "refined_grade": string (your improved grade estimate, e.g. "VF-30", "MS-63"),
  "errors_detected": [string] (list of any errors/varieties found, empty array if none),
  "condition_notes": string (brief condition assessment),
  "confidence": string ("HIGH", "MEDIUM", or "LOW"),
  "verification_report": string (detailed paragraph summarizing the verification)
}}"""

        from google.genai import types
        contents = [verification_prompt, img_a, img_b] + ref_uploads
        response = _generate_identify(
            genai_client,
            contents,
            config=types.GenerateContentConfig(
                response_mime_type='application/json',
                response_schema=Pass2VerificationData,
                thinking_config=types.ThinkingConfig(thinking_level="low"),
            )
        )

        if hasattr(response, 'parsed') and response.parsed:
            vdata = response.parsed.model_dump() if hasattr(response.parsed, 'model_dump') else response.parsed
        else:
            vdata = safe_parse_json(response.text)
        logger.info(f"[REF] Verification pass complete — "
                     f"confirmed={vdata.get('identification_confirmed')}, "
                     f"grade={vdata.get('refined_grade')}, "
                     f"confidence={vdata.get('confidence')}")

        # Apply refinements to coin_data
        if vdata.get("refined_grade"):
            coin_data["grade"] = vdata["refined_grade"]

        # If the initial identification was wrong, correct it
        if not vdata.get("identification_confirmed", True):
            if vdata.get("corrected_denomination"):
                coin_data["denomination"] = vdata["corrected_denomination"]
            if vdata.get("corrected_year"):
                coin_data["year"] = vdata["corrected_year"]

        # Append variety/error info
        errors = vdata.get("errors_detected", [])
        if errors:
            coin_data["variety"] = "; ".join(errors)

        # Enrich the report with verification details
        verification_report = vdata.get("verification_report", "")
        condition_notes = vdata.get("condition_notes", "")
        confidence = vdata.get("confidence", "")

        addendum = []
        if verification_report:
            addendum.append(f"[Verification: {confidence}] {verification_report}")
        if condition_notes:
            addendum.append(f"Condition: {condition_notes}")
        if errors:
            addendum.append(f"Errors/Varieties: {', '.join(errors)}")

        if addendum:
            existing = coin_data.get("report", "")
            coin_data["report"] = existing + "\n\n--- Reference Verification ---\n" + \
                                  "\n".join(addendum)

        coin_data["verification_confidence"] = confidence
        coin_data["reference_images_used"] = len(ref_uploads)

    except Exception as e:
        logger.warning(f"[REF] Verification pass failed (non-fatal): {e}")
    finally:
        # Clean up temp files
        for tmp in ref_temp_paths:
            try:
                os.unlink(tmp)
            except OSError:
                pass

    return coin_data


# ─── Main Identification Entry Point ─────────────────────────────────────────
def run_numista_report(img_path_a, img_path_b):
    """
    Two-pass AI identification pipeline:

    Pass 1: Sends both coin images to Gemini for initial identification
            (denomination, year, grade, metal, mint mark, etc.)

    Pass 2: Fetches 2-3 matching reference images from the Firestore
            reference_library and sends them alongside the user's scan
            for verification, grade refinement, and error/variety detection.
            Falls back gracefully if Firestore or references are unavailable.
    """
    logger.info("[GEMINI] Analyzing Image A (%s) and Image B (%s)", img_path_a, img_path_b)
    
    try:
        genai_client = _get_genai_client()
        # Upload images WITHOUT telling Gemini which is which
        img_a = genai_client.files.upload(file=img_path_a)
        img_b = genai_client.files.upload(file=img_path_b)
        
        # ── PASS 1: Initial Identification ───────────────────────────────────
        prompt = """
        You are a professional numismatist. You are given two coin images: Image A and Image B.
        The user may have scanned them in any order — do NOT assume A is the obverse.

        Your tasks:
        1. Determine which image is the OBVERSE (heads / portrait / date side) and which is the REVERSE (tails / design side).
        2. Identify the coin: Year, Country, Denomination, Program/Series, Theme/Subject, and estimated Grade.
        3. MINT MARK (critical): Look extremely carefully at the obverse image for a small letter mint mark.
           Common locations: below the date, near the bottom of the portrait, just above or below "IN GOD WE TRUST", or along the lower rim.
           US Mint facility codes: P (Philadelphia), D (Denver), S (San Francisco), W (West Point), CC (Carson City), O (New Orleans).
           If you can see any letter in these locations — even faint or partially obscured — report it. If genuinely absent, return "None (P)".
        4. METAL COMPOSITION (critical for value):
           - State whether the coin contains silver. US coins dated before 1965 (dimes, quarters, halves) are 90% silver.
           - Half dollars 1965-1970 are 40% silver.
           - Morgan Dollars, Peace Dollars, Franklin Halves, Walking Liberty Halves, and Mercury Dimes are silver.
           - Modern clad coins (post-1964 quarters, post-1970 halves, all modern dollars) contain NO silver.
           - American Silver Eagles are 99.9% silver.
           - Set "is_silver" to true or false based on this analysis.
           - Set "metal_content" to the precise composition string (e.g. "90% Silver, 10% Copper" or "Clad (Copper-Nickel)").
        5. 2026 AMERICA250 / SEMIQUINCENTENNIAL PROGRAM (apply when year == 2026):
            - CIRCULATING REDESIGNS — set program_series = "United States Semiquincentennial" for:
              * "Emerging Liberty" dime (denomination "10c")
              * "Enduring Liberty" half dollar (denomination "50c")
              * 1776 ~ 2026 Jefferson Nickel (denomination "5c") — it is still a Jefferson nickel with a dual date; do NOT say it is not a Jefferson nickel.
              * Any of the five America250 quarters: Mayflower Compact, Revolutionary War, Declaration of Independence, U.S. Constitution, Gettysburg Address (denomination "25c")
            - DO NOT assign Semiquincentennial to cents/pennies — no circulating 2026 cent redesign exists.
            - NATIVE AMERICAN $1 (Polly Cooper / Oneida Allies at Valley Forge reverse): set program_series = "Native American $1". Do NOT assign Semiquincentennial.
            - PRIVY BULLION (250th privy mark on existing series) — keep the parent series name:
              * ASE with 250 privy → "American Silver Eagle" | AGE/Buffalo with 250 privy → "American Gold Eagle" / "American Buffalo"
              * Morgan/Peace with 250 privy → "Morgan Dollar" / "Peace Dollar"
              * Innovation $1 with 250 privy → "American Innovation Dollar"
            - A "250" or "America250" privy mark on the reverse is NOT the same as being a circulating Semiquincentennial redesign.
        6. Provide a 'file_slug' (e.g., 2026_American_Liberty_Half_Dollar_D).
        7. Provide a brief 'report' summarizing the coin's key features and numismatic significance.

        Return ONLY a valid JSON object with these exact keys:
        {
          "obverse_image": "A" or "B",
          "year": int,
          "country": string,
          "denomination": string,
          "program_series": string,
          "theme_subject": string,
          "mint_mark": string,
          "grade": string,
          "is_silver": bool,
          "metal_content": string,
          "file_slug": string,
          "report": string
        }
        """

        from google.genai import types
        response = _generate_identify(
            genai_client,
            [prompt, img_a, img_b],
            config=types.GenerateContentConfig(
                response_mime_type='application/json',
                response_schema=Pass1CoinData,
                thinking_config=types.ThinkingConfig(thinking_level="low"),
            )
        )
        
        if hasattr(response, 'parsed') and response.parsed:
            # Use the SDK's built-in parsing
            res_data = response.parsed.model_dump() if hasattr(response.parsed, 'model_dump') else response.parsed
        else:
            try:
                res_data = safe_parse_json(response.text)
            except Exception as json_err:
                logger.error("[GEMINI] JSON parse/repair failed (%s). Raw response: %s",
                             json_err, response.text[:300] if response.text else "(empty)")
                res_data = {"file_slug": "detected_coin", "report": response.text, "obverse_image": "A"}


        # Route image paths based on Gemini's side determination
        obverse_is_a = res_data.get("obverse_image", "A").upper() == "A"
        identified_obv_path = img_path_a if obverse_is_a else img_path_b
        identified_rev_path = img_path_b if obverse_is_a else img_path_a
        
        logger.info("[GEMINI] Identified Image %s as OBVERSE", res_data.get('obverse_image', 'A'))

        coin_data = {
            "year": res_data.get("year"),
            "country": res_data.get("country", "Unknown"),
            "denomination": res_data.get("denomination", ""),
            "program_series": res_data.get("program_series", ""),
            "theme_subject": res_data.get("theme_subject", ""),
            "mint_mark": res_data.get("mint_mark", ""),
            "grade": res_data.get("grade", "N/A"),
            "is_silver": res_data.get("is_silver", False),
            "metal_content": res_data.get("metal_content", ""),
            "file_slug": res_data.get("file_slug", "detected_coin"),
            "report": res_data.get("report", "No detailed analysis provided."),
            "source": "Gemini 3 Flash Preview",
            "obverse_image_path": identified_obv_path,
            "reverse_image_path": identified_rev_path,
        }

        # ── PASS 2: Reference Verification ───────────────────────────────────
        logger.info("[GEMINI] Starting reference verification pass...")
        coin_data = _run_verification_pass(coin_data, img_a, img_b)

        ref_count = coin_data.get("reference_images_used", 0)
        confidence = coin_data.get("verification_confidence", "N/A")
        logger.info("[GEMINI] Verification complete — %d reference images, confidence: %s", ref_count, confidence)

        return coin_data

    except Exception as e:
        logger.error("[GEMINI] Analysis failed with exception: %s", e, exc_info=True)
        return None
