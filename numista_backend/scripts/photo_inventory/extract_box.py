"""Two-pass Gemini Vision extraction and folder-level multi-photo deduplication."""

from __future__ import annotations

import io
import json
from pathlib import Path
from typing import Any, List, Optional, Sequence, Union

import json_repair
from google import genai
from google.genai import types as genai_types
from PIL import Image, ImageOps

from config import GEMINI_FLASH_MODEL, GEMINI_PRO_MODEL

from . import DEFAULT_PROJECT_ID, IMAGE_EXTENSIONS
from .normalizers import canonicalize_box_id
from .schemas import BoxExtractionResult, ExtractedBoxItem, PhotoObservation

_PASS1_PROMPT = """You are cataloging physical collectibles from ONE photograph in an inventory box.
Extract what is ACTUALLY visible in this single image and return ONLY valid JSON matching:
{
  "kind": "coin|banknote|medal|stamp|manifest_sheet|box_label|other",
  "year": "",
  "mint_mark": "",
  "mint_source": "printed_label|coin_visible|inferred_blank_p|unknown",
  "denomination": "",
  "series": "",
  "design": "",
  "grade": "",
  "grading_service": "",
  "cert_number": "",
  "retailer": "",
  "sku": "",
  "serial_or_catalog_no": "",
  "scott_number": "",
  "country": "USA",
  "metal_content": "",
  "holder_type": "",
  "quantity": 1,
  "confidence": 0.9,
  "raw_summary": "concise description of all items/labels visible in this single photo"
}
Rules:
1. NEVER invent or guess a mint mark from memory. If a coin's mint mark is not visible on the coin or explicitly printed on a label/manifest in THIS image, set mint_mark="" and mint_source="unknown".
2. If the image shows a set box, packing manifest, or multiple coins/items in one frame, put kind="manifest_sheet" or "box_label" (or the dominant asset class), list every SKU/year/mint/grade/count clearly in raw_summary, and set quantity to the number of distinct physical items shown in this image.
3. Capture exact retailer item SKUs (e.g., ST609, ST646A, ST78, ST639), cert numbers, serial numbers, or Scott catalog numbers verbatim when readable.
"""

_PASS2_PROMPT = """You are consolidating multiple photographs of the SAME physical container ({box_label}) into a single deduplicated item list.
Input: JSON array of per-image observations from overlapping angles (overview shots, close-ups, outer labels, and optional packing/manifest sheets).

Return ONLY valid JSON matching:
{{
  "manifest_declared_count": null or integer,
  "needs_count_review": false,
  "count_review_reason": "",
  "items": [
    {{
      "item_index": 1,
      "asset_class": "coin|banknote|medal|stamp",
      "year": "",
      "mint_mark": "",
      "mint_source": "printed_label|coin_visible|inferred_blank_p|unknown",
      "denomination": "",
      "series": "",
      "design": "",
      "variety": "",
      "grade": "",
      "grading_service": "",
      "cert_number": "",
      "retailer": "",
      "sku": "",
      "serial_or_catalog_no": "",
      "scott_number": "",
      "country": "USA",
      "metal_content": "",
      "holder_type": "",
      "quantity": 1,
      "confidence": 0.95,
      "evidence_photos": ["IMG_1442.JPG"],
      "notes": ""
    }}
  ]
}}

Strict Rules:
1. DEDUPLICATE overlapping photos! Do NOT count the same coin/note/medal/stamp twice when seen in multiple photos or on both a label/manifest and a coin close-up. Emit ONE entry per distinct physical item (or sealed multi-coin unit if inseparable; expand labeled 3-coin sets like ST609/ST646A/ST78/ST639 into their 3 individual coin rows when individual dates are shown or listed).
2. For Philadelphia issues explicitly printed as "P Mint" on a box/manifest, set mint_mark="P" and mint_source="printed_label". NEVER invent a mint mark if neither a coin reverse nor a label shows it.
3. Preserve exact SKUs (e.g., ST609, ST646A, ST78, ST639), retailer ("Littleton Coin Co."), grade ("UNC" or "MS60"), and every supporting filename in evidence_photos.
4. If a manifest/packing sheet declares N total items and your consolidated items list does not total N, set needs_count_review=true and explain why in count_review_reason.

Per-image observations JSON:
{observations_json}
"""


def _prepare_vision_jpeg_bytes(image_path: Path, max_edge: int = 1600, quality: int = 85) -> bytes:
    with Image.open(image_path) as im:
        im = ImageOps.exif_transpose(im).convert("RGB")
        w, h = im.size
        longest = max(w, h)
        if longest > max_edge:
            scale = max_edge / float(longest)
            im = im.resize((max(1, int(w * scale)), max(1, int(h * scale))), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format="JPEG", quality=quality, optimize=True)
        return buf.getvalue()


def _parse_json_response(text: str) -> Any:
    raw = str(text or "").strip()
    if raw.startswith("```"):
        lines = raw.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip().startswith("```"):
            lines = lines[:-1]
        raw = "\n".join(lines).strip()
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        return json_repair.loads(raw)


def _create_genai_client(project_id: str = DEFAULT_PROJECT_ID) -> genai.Client:
    return genai.Client(vertexai=True, project=project_id, location="global")


def extract_box_items(
    box_dir: Union[str, Path],
    box_id: Optional[str] = None,
    photo_filenames: Optional[Sequence[str]] = None,
    project_id: str = DEFAULT_PROJECT_ID,
    genai_client: Optional[Any] = None,
) -> BoxExtractionResult:
    """
    Run 2-pass Gemini Vision extraction on a box folder or explicit photo subset.
      - Pass 1 (GEMINI_FLASH_MODEL): per-image structured observations.
      - Pass 2 (GEMINI_PRO_MODEL): folder-level deduplication + count reconciliation.
    """
    folder = Path(box_dir)
    if not folder.is_dir():
        raise FileNotFoundError(f"Box directory not found: {folder}")

    raw_box = box_id if box_id is not None else folder.name
    box_key, box_label = canonicalize_box_id(raw_box)

    if photo_filenames is not None:
        photos = [folder / name for name in photo_filenames]
        missing = [str(p) for p in photos if not p.is_file()]
        if missing:
            raise FileNotFoundError(f"Missing photos in {folder}: {missing}")
    else:
        photos = sorted(
            [p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS],
            key=lambda p: p.name.lower(),
        )

    if not photos:
        raise ValueError(f"No photos found for {box_label} in {folder}")

    client = genai_client or _create_genai_client(project_id=project_id)

    observations: List[PhotoObservation] = []
    for p in photos:
        jpeg_bytes = _prepare_vision_jpeg_bytes(p)
        resp = client.models.generate_content(
            model=GEMINI_FLASH_MODEL,
            contents=[
                genai_types.Part.from_bytes(data=jpeg_bytes, mime_type="image/jpeg"),
                _PASS1_PROMPT,
            ],
            config=genai_types.GenerateContentConfig(
                temperature=0.0,
                response_mime_type="application/json",
            ),
        )
        parsed = _parse_json_response(getattr(resp, "text", "") or "{}")
        if not isinstance(parsed, dict):
            parsed = {"raw_summary": str(parsed)}
        parsed["filename"] = p.name
        observations.append(PhotoObservation.model_validate(parsed))

    obs_json = json.dumps([o.model_dump() for o in observations], indent=2, ensure_ascii=False)
    pass2_prompt = _PASS2_PROMPT.format(box_label=box_label, observations_json=obs_json)

    # Also pass manifest/box_label images (if any) in Pass 2 so Pro can verify text directly
    pass2_contents: List[Any] = []
    for obs in observations:
        if obs.kind in ("manifest_sheet", "box_label"):
            img_path = folder / obs.filename
            pass2_contents.append(
                genai_types.Part.from_bytes(
                    data=_prepare_vision_jpeg_bytes(img_path),
                    mime_type="image/jpeg",
                )
            )
    pass2_contents.append(pass2_prompt)

    resp2 = client.models.generate_content(
        model=GEMINI_PRO_MODEL,
        contents=pass2_contents,
        config=genai_types.GenerateContentConfig(
            temperature=0.0,
            response_mime_type="application/json",
        ),
    )
    parsed2 = _parse_json_response(getattr(resp2, "text", "") or "{}")
    if not isinstance(parsed2, dict):
        raise ValueError(f"Unexpected Pass 2 output type: {type(parsed2).__name__}")

    raw_items = parsed2.get("items") or []
    items: List[ExtractedBoxItem] = []
    for idx, entry in enumerate(raw_items, start=1):
        row = dict(entry)
        row["item_index"] = int(row.get("item_index") or idx)
        items.append(ExtractedBoxItem.model_validate(row))

    declared = parsed2.get("manifest_declared_count")
    if declared is not None:
        declared = int(declared)
    total_qty = sum(max(1, it.quantity) for it in items)
    needs_count_review = bool(parsed2.get("needs_count_review", False))
    count_reason = str(parsed2.get("count_review_reason") or "").strip()
    if declared is not None and total_qty != declared:
        needs_count_review = True
        if not count_reason:
            count_reason = f"Manifest declared {declared} item(s) but consolidated extraction yielded {total_qty}."

    return BoxExtractionResult(
        box_key=box_key,
        box_label=box_label,
        source_photos=[p.name for p in photos],
        manifest_declared_count=declared,
        needs_count_review=needs_count_review,
        count_review_reason=count_reason,
        items=items,
    )
