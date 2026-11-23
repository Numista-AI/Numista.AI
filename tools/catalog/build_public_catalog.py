#!/usr/bin/env python3
"""
tools/catalog/build_public_catalog.py
Sanitizes entries_master_20261103.jsonl into public catalog JSON.
Strict allow-list, PII scrub, BOUND_12 normalization, and C1-C4 compliance.
"""

import json
import os
import re
import sys

DEFAULT_INPUT_PATH = os.path.join(
    r"1 NUMISTA.AI", "Grok CoS to Antigravity", "INBOX", "NET-747_inputs", "entries_master_20261103.jsonl"
)
DEFAULT_OUTPUT_PATH = os.path.join(
    "numista_mobile", "assets", "catalog", "catalog_public_v1.json"
)
DEFAULT_BACKEND_ALIASES_PATH = os.path.join(
    "numista_backend", "data", "collector_search_aliases.json"
)
DEFAULT_CLIENT_ALIASES_JSON_PATH = os.path.join(
    "numista_mobile", "assets", "catalog", "collector_search_aliases.json"
)
DEFAULT_CLIENT_ALIASES_DART_PATH = os.path.join(
    "numista_mobile", "lib", "constants", "generated_collector_aliases.dart"
)

# Phase 1 Capped Bust Right display rename (Plan v1.1 §1 & §3):
# Must ship in the exact same build as search_aliases, never before it.
# 1799 $5 recode hold (NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2) and
# two 1795 $5 CAPBUST rows remain untouched.
HELD_1799_5D_NAC = "NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2"


def is_recoded_1799_5d_nac(nac_code):
    """Return True if nac_code is any 1799 $5 NAC other than the standing hold NAC."""
    if not nac_code or not isinstance(nac_code, str):
        return False
    code = nac_code.strip()
    if code == HELD_1799_5D_NAC:
        return False
    parts = code.split(".")
    if len(parts) >= 6 and parts[3] in ("GD5", "5D") and parts[5].startswith("1799"):
        return True
    return False


PHASE1_CAPPED_BUST_RIGHT_RENAMES = {
    "NAC1.CN.US.GD10.TURBANHEAD.1797.P.HERALDICEA.P": {
        "name": "1797 Capped Bust Right (heraldic eagle) $10 eagle",
        "series": "Capped Bust Right",
        "search_aliases": ["Turban Head", "Draped Bust", "Capped Bust to Right", "Heraldic Eagle"],
    },
    "NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J": {
        "name": "1797 Capped Bust Right (heraldic eagle) $5 half eagle",
        "series": "Capped Bust Right",
        "search_aliases": ["Turban Head", "Draped Bust", "Capped Bust to Right", "Heraldic Eagle"],
    },
}

BOUND_12 = {
    "NAC1.CN.US.1C.THEWORLDWA.1942.S.BASE.1": {
        "name": "1942-S Lincoln cent (World War II issue)",
        "series": "Lincoln Cent",
    },
    "NAC1.CN.US.50C.THEWORLDWA.1942.S.BASE.K": {
        "name": "1942-S Walking Liberty half dollar (World War II issue)",
        "series": "Walking Liberty Half Dollar",
    },
    "NAC1.CN.US.25C.THEWORLDWA.1942.S.BASE.H": {
        "name": "1942-S Washington quarter (World War II issue)",
        "series": "Washington Quarter",
    },
    "NAC1.CN.US.5C.THEUSNICKE.1975.XX.BASE.2": {
        "name": "1975 Jefferson nickel",
        "series": "Jefferson Nickel",
    },
    "NAC1.CN.US.5C.THEUSNICKE.1993.XX.BASE.J": {
        "name": "1993 Jefferson nickel",
        "series": "Jefferson Nickel",
    },
    "NAC1.CN.US.5C.THEUSNICKE.1998.XX.BASE.T": {
        "name": "1998 Jefferson nickel",
        "series": "Jefferson Nickel",
    },
    "NAC1.CN.US.1D.MODERNMORG.2023.XX.BASE.S": {
        "name": "2023 Morgan & Peace Silver Dollars",
        "series": "Modern Commemorative Dollars",
    },
    "NAC1.CN.US.1D.MODERNMORG.2023.XX.MORGANDOLL.Q": {
        "name": "2023 Morgan Silver Dollar",
        "series": "Modern Commemorative Dollars",
    },
    "NAC1.CN.US.1D.THEULTIMAT.2023.XX.PEACE.B": {
        "name": "2023 Peace Silver Dollar",
        "series": "Modern Commemorative Dollars",
    },
    "NAC1.CN.US.1D.THEULTIMAT.2023.XX.PEACESILVE.0": {
        "name": "2023 Peace Silver Dollar (Specimen)",
        "series": "Modern Commemorative Dollars",
    },
    "NAC1.CN.US.1D.THEULTIMAT.2023.XX.PEACEDOLLA.Y": {
        "name": "2023 Peace Silver Dollar",
        "series": "Modern Commemorative Dollars",
    },
    "NAC1.CN.US.25C.CELEBRATIN.2024.XX.DRMARYEDWA.6": {
        "name": "2024 American Women quarter (Dr. Mary Edwards Walker)",
        "series": "American Women Quarters",
    },
}

FORBIDDEN_PATH_SUBSTRINGS = ["seed_images/", "/workspace", "gs://", "users/", "googleapis"]

def sanitize_image_path(val):
    if not val or not isinstance(val, str):
        return val
    # Public https museum URLs stay unchanged
    if val.startswith("http://") or val.startswith("https://"):
        return val
    for sub in FORBIDDEN_PATH_SUBSTRINGS:
        if sub in val:
            base = os.path.basename(val)
            return f"reference_images/{base}" if base else None
    return val

def sanitize_image_dict(img_dict, allowed_keys):
    if not img_dict or not isinstance(img_dict, dict):
        return None
    out = {}
    for k in allowed_keys:
        if k in img_dict:
            v = img_dict[k]
            if k == "source" and v == "collection photo, owner removed":
                v = "Numista.Ai reference photo"
            elif k in ("url", "full_url", "file"):
                v = sanitize_image_path(v)
            out[k] = v
    return out if out else None

def build_public_catalog(input_path, output_path):
    print(f"Reading master entries from: {input_path}")
    if not os.path.exists(input_path):
        raise FileNotFoundError(f"Input file not found: {input_path}")

    records = []
    album_renames_count = 0
    source_rewrites_count = 0
    composition_scrub_count = 0

    with open(input_path, "r", encoding="utf-8") as f:
        for line_num, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            nac_code = row.get("nac_code")

            # 1. BOUND_12 Normalization + Phase 1 Capped Bust Right rename (coupled with search_aliases)
            name = row.get("name")
            series = row.get("series")
            raw_aliases = row.get("search_aliases")
            search_aliases = [
                str(a).strip() for a in raw_aliases if isinstance(a, str) and str(a).strip()
            ] if isinstance(raw_aliases, list) else []
            if nac_code in BOUND_12:
                name = BOUND_12[nac_code]["name"]
                series = BOUND_12[nac_code]["series"]
                album_renames_count += 1
            if nac_code in PHASE1_CAPPED_BUST_RIGHT_RENAMES:
                p1 = PHASE1_CAPPED_BUST_RIGHT_RENAMES[nac_code]
                name = p1["name"]
                series = p1["series"]
                if not search_aliases:
                    search_aliases = list(p1["search_aliases"])

            # 2. History prose scrub (Section 3.2-6)
            history = row.get("history")
            if nac_code == "NAC1.CN.US.20DOLLARS.COINS.1849.P.BASE.S" and history:
                history = history.replace("This large collection includes", "This large holding includes")

            # 3. Images sanitization
            # primary_image keys: url, full_url, file, side, unique_side, license, credit, source, source_url, resolution
            primary_keys = ["url", "full_url", "file", "side", "unique_side", "license", "credit", "source", "source_url", "resolution"]
            primary_image = sanitize_image_dict(row.get("primary_image"), primary_keys)
            if row.get("primary_image") and row.get("primary_image", {}).get("source") == "collection photo, owner removed":
                source_rewrites_count += 1

            # type_image keys: url, file, side, note, resolution, source
            type_keys = ["url", "file", "side", "note", "resolution", "source"]
            type_image = sanitize_image_dict(row.get("type_image"), type_keys)
            if row.get("type_image") and row.get("type_image", {}).get("source") == "collection photo, owner removed":
                source_rewrites_count += 1

            # secondary_image keys: url, file, side, resolution, source, unique_side
            secondary_keys = ["url", "file", "side", "resolution", "source", "unique_side"]
            secondary_image = sanitize_image_dict(row.get("secondary_image"), secondary_keys)
            if row.get("secondary_image") and row.get("secondary_image", {}).get("source") == "collection photo, owner removed":
                source_rewrites_count += 1

            # extra_images: [{url, full_url, side, unique_side, license, credit, source_url, resolution}]
            extra_keys = ["url", "full_url", "side", "unique_side", "license", "credit", "source_url", "resolution"]
            extra_images = []
            for e in (row.get("extra_images") or []):
                cleaned_e = sanitize_image_dict(e, extra_keys)
                if cleaned_e:
                    extra_images.append(cleaned_e)

            # 4. Varieties: [{name, attribution, reference_work}]
            varieties = []
            for v in (row.get("varieties") or []):
                cleaned_v = {}
                for k in ["name", "attribution", "reference_work"]:
                    if k in v:
                        cleaned_v[k] = v[k]
                if cleaned_v:
                    varieties.append(cleaned_v)

            # 5. Sources: [{label, url, title}], drop collection-derived & dropped CoinWeek Jacobson URL
            sources = []
            for s in (row.get("sources") or []):
                stype = s.get("type", "")
                slabel = s.get("label", "")
                surl = s.get("url", "")
                if stype == "collection-derived" or "collection-derived" in slabel:
                    continue
                if "harvey-b-jacobson-jr-collection" in surl:
                    continue
                cleaned_s = {}
                for k in ["label", "url", "title"]:
                    if k in s:
                        cleaned_s[k] = s[k]
                if cleaned_s:
                    sources.append(cleaned_s)

            # 6. Mintage: {value, label, source_url}
            mintage = None
            if row.get("mintage") and isinstance(row["mintage"], dict):
                m = row["mintage"]
                mintage = {
                    "value": m.get("value"),
                    "label": m.get("label"),
                    "source_url": m.get("source_url")
                }

            # 7. Figures: {mintage, weight_g, diameter_mm, fineness, composition}
            figures = None
            if row.get("figures") and isinstance(row["figures"], dict):
                fig_in = row["figures"]
                figures = {}
                for metric in ["mintage", "weight_g", "diameter_mm", "fineness", "composition"]:
                    if metric in fig_in and isinstance(fig_in[metric], dict):
                        m_obj = fig_in[metric]
                        val = m_obj.get("value")
                        unit = m_obj.get("unit")
                        lbl = m_obj.get("label")
                        src_url = m_obj.get("source_url")
                        if metric == "composition":
                            if m_obj.get("status") == "COLLECTION_DERIVED" or (lbl and "collection-derived" in lbl):
                                composition_scrub_count += 1
                                lbl = "Needs source"
                        figures[metric] = {
                            "value": val,
                            "unit": unit,
                            "label": lbl,
                            "source_url": src_url
                        }

            # 8. Derived Public Fields (C1 strict Pre-Federal)
            is_pre_federal = (row.get("pre_federal") is True)
            is_placeholder = (row.get("display_label") == "details coming")
            is_interleaved = (row.get("fold_source") == "seed_images")

            # Status badge priority: Pre-Federal > Details coming > Needs source
            comp_needs_src = False
            if figures and figures.get("composition"):
                if figures["composition"].get("label") == "Needs source":
                    comp_needs_src = True
            mint_needs_src = (mintage and mintage.get("label") == "Needs source")

            if is_pre_federal:
                status_badge = "Pre-Federal"
            elif is_placeholder:
                status_badge = "Details coming"
            elif comp_needs_src or mint_needs_src:
                status_badge = "Needs source"
            else:
                status_badge = None

            # Social posts
            social_posts = row.get("social_posts")

            # Assembled Record
            rec = {
                "nac_code": nac_code,
                "name": name,
                "type": row.get("type"),
                "year": row.get("year"),
                "denomination": row.get("denomination"),
                "series": series,
                "mint_facility": row.get("mint_facility"),
                "mint_mark_on_coin": row.get("mint_mark_on_coin"),
                "composition": row.get("composition"),
                "era": row.get("era"),
                "designer": row.get("designer"),
                "weight_g": row.get("weight_g"),
                "diameter_mm": row.get("diameter_mm"),
                "history": history,
                "pre_federal": row.get("pre_federal", False),
                "pre_federal_state": row.get("pre_federal_state"),
                "display_label": row.get("display_label"),
                "note_size": row.get("note_size"),
                "mintage": mintage,
                "figures": figures,
                "sources": sources,
                "primary_image": primary_image,
                "type_image": type_image,
                "secondary_image": secondary_image,
                "extra_images": extra_images if extra_images else None,
                "varieties": varieties if varieties else None,
                "social_posts": social_posts if social_posts else None,
                "status_badge": status_badge,
                "is_pre_federal": is_pre_federal,
                "is_placeholder": is_placeholder,
                "is_interleaved_checklist_only": is_interleaved,
            }
            if search_aliases:
                rec["search_aliases"] = search_aliases
            records.append(rec)

    if len(records) == 3202:
        assert album_renames_count == 12, f"Expected 12 album renames, got {album_renames_count}"
        assert source_rewrites_count == 1070, f"Expected 1070 source rewrites, got {source_rewrites_count}"
        assert composition_scrub_count == 1724, f"Expected 1724 composition scrubs, got {composition_scrub_count}"

    pre_fed_count = sum(1 for r in records if r["is_pre_federal"])
    if len(records) == 3202:
        assert pre_fed_count == 9, f"C1 violation: Expected exactly 9 Pre-Federal records, got {pre_fed_count}"

    os.makedirs(os.path.dirname(output_path), exist_ok=True)
    with open(output_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(records, f, indent=2, ensure_ascii=False)
        f.write("\n")

    print(f"Successfully generated {len(records)} sanitized records to: {output_path}")
    print(f"Stats: Album renames: {album_renames_count}, Source rewrites: {source_rewrites_count}, Composition scrubs: {composition_scrub_count}, Pre-Federal: {pre_fed_count}")
    return 0


def emit_collector_aliases_bundles(
    backend_registry_path=DEFAULT_BACKEND_ALIASES_PATH,
    master_jsonl_path=None,
    client_json_path=DEFAULT_CLIENT_ALIASES_JSON_PATH,
    client_dart_path=DEFAULT_CLIENT_ALIASES_DART_PATH,
):
    """
    Generate client-side collector alias bundles from the single canonical
    numista_backend/data/collector_search_aliases.json + master search_aliases.
    Never hand-edit the generated client artifacts (Coin Nicknames Plan v1.1 §2 & §3).
    """
    with open(backend_registry_path, "r", encoding="utf-8") as f:
        reg = json.load(f)

    nac_search_aliases = {}
    skipped_recoded_1799 = []
    if master_jsonl_path and os.path.exists(master_jsonl_path):
        with open(master_jsonl_path, "r", encoding="utf-8") as mf:
            for line in mf:
                line = line.strip()
                if not line:
                    continue
                row = json.loads(line)
                nac = row.get("nac_code")
                if is_recoded_1799_5d_nac(nac):
                    # Standing 1799 $5 recode hold (Plan v1.1 §1 & CoS D1):
                    # never fold any recoded 1799 $5 NAC into the Phase 1 alias bundle.
                    skipped_recoded_1799.append(nac)
                    continue
                raw_sa = row.get("search_aliases")
                if nac and isinstance(raw_sa, list):
                    cleaned = [str(a).strip() for a in raw_sa if isinstance(a, str) and str(a).strip()]
                    if cleaned:
                        nac_search_aliases[nac] = cleaned

    phase1_nacs = [
        nac for nac in reg.get("phase1_capped_bust_right_nacs", [])
        if not is_recoded_1799_5d_nac(nac)
    ]
    assert len(phase1_nacs) == len(reg.get("phase1_capped_bust_right_nacs", [])), (
        "Backend collector_search_aliases.json must not contain any recoded 1799 $5 NAC"
    )

    bundle = {
        "version": reg.get("version", "1.1"),
        "generated_from": "numista_backend/data/collector_search_aliases.json",
        "master_pin_md5": reg.get("master_pin_md5"),
        "master_pin_sha256": reg.get("master_pin_sha256"),
        "master_row_count": reg.get("master_row_count"),
        "short_tokens_exact_only": reg.get("short_tokens_exact_only", []),
        "phase1_capped_bust_right_nacs": phase1_nacs,
        "entries": reg.get("entries", []),
        "denomination_colloquials": reg.get("denomination_colloquials", {}),
        "nac_search_aliases": nac_search_aliases,
    }

    os.makedirs(os.path.dirname(client_json_path), exist_ok=True)
    with open(client_json_path, "w", encoding="utf-8", newline="\n") as jf:
        json.dump(bundle, jf, indent=2, ensure_ascii=False)
        jf.write("\n")

    # Emit generated Dart file (zero hand-maintained duplicate maps; sync fallback for DenominationCanon & SearchAliasService)
    def _dart_str(s: str) -> str:
        escaped = (
            s.replace("\\", "\\\\")
            .replace("'", "\\'")
            .replace("$", "\\$")
            .replace("\n", "\\n")
            .replace("\r", "")
        )
        return f"'{escaped}'"

    denom_lines = []
    for k, v in bundle["denomination_colloquials"].items():
        denom_lines.append(f"  {_dart_str(k)}: {_dart_str(v)},")

    compact_json = json.dumps(bundle, ensure_ascii=False, separators=(",", ":"))
    dart_content = (
        "// GENERATED CODE — DO NOT HAND-EDIT.\n"
        "// Source: numista_backend/data/collector_search_aliases.json + master search_aliases\n"
        "// Generator: tools/catalog/build_public_catalog.py --emit-aliases\n"
        "// Coin Nicknames System-Wide Plan v1.1 (Rule 1: single shared source).\n"
        "\n"
        "const String kGeneratedCollectorAliasesVersion = "
        + _dart_str(str(bundle["version"]))
        + ";\n"
        "const String kGeneratedCollectorAliasesMasterSha256 = "
        + _dart_str(str(bundle.get("master_pin_sha256") or ""))
        + ";\n\n"
        "const Map<String, String> kGeneratedDenominationColloquials = <String, String>{\n"
        + "\n".join(denom_lines)
        + "\n};\n\n"
        "const String kGeneratedCollectorAliasesJson = r'''"
        + compact_json.replace("'''", "\\'\\'\\'")
        + "''';\n"
    )

    os.makedirs(os.path.dirname(client_dart_path), exist_ok=True)
    with open(client_dart_path, "w", encoding="utf-8", newline="\n") as df:
        df.write(dart_content)

    print(
        f"Emitted client alias bundles: {client_json_path} and {client_dart_path} "
        f"(entries={len(bundle['entries'])}, nac_search_aliases={len(nac_search_aliases)})"
    )
    return 0


def apply_phase1_rename_to_public_catalog(public_catalog_path=DEFAULT_OUTPUT_PATH):
    """Apply Phase 1 Capped Bust Right display rename + search_aliases to existing public catalog JSON."""
    with open(public_catalog_path, "rb") as bf:
        raw_bytes = bf.read()
    line_ending = "\r\n" if b"\r\n" in raw_bytes else "\n"
    trailing_nl = raw_bytes.endswith(b"\n")
    records = json.loads(raw_bytes.decode("utf-8"))

    updated = 0
    for rec in records:
        nac = rec.get("nac_code")
        if nac in PHASE1_CAPPED_BUST_RIGHT_RENAMES:
            p1 = PHASE1_CAPPED_BUST_RIGHT_RENAMES[nac]
            rec["name"] = p1["name"]
            rec["series"] = p1["series"]
            rec["search_aliases"] = list(p1["search_aliases"])
            updated += 1

    rendered = json.dumps(records, indent=2, ensure_ascii=False)
    if trailing_nl:
        rendered += "\n"
    if line_ending == "\r\n":
        rendered = rendered.replace("\n", "\r\n")
    with open(public_catalog_path, "wb") as bf:
        bf.write(rendered.encode("utf-8"))

    print(f"Applied Phase 1 Capped Bust Right rename + search_aliases to {updated} row(s) in {public_catalog_path}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--emit-aliases":
        master_arg = sys.argv[2] if len(sys.argv) > 2 else None
        sys.exit(emit_collector_aliases_bundles(master_jsonl_path=master_arg))
    if len(sys.argv) >= 2 and sys.argv[1] == "--apply-phase1-public-rename":
        pub_arg = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUTPUT_PATH
        sys.exit(apply_phase1_rename_to_public_catalog(pub_arg))
    inp = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_INPUT_PATH
    out = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUTPUT_PATH
    sys.exit(build_public_catalog(inp, out))
