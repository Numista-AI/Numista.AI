#!/usr/bin/env python3
"""
tools/catalog/build_public_catalog.py
Sanitizes master entries JSONL (--mode full) or applies ordered fold manifests
(--mode fold1) into public catalog JSON.
Strict allow-list, PII scrub, BOUND_12 normalization, C1-C4 compliance,
post-fold social_posts[].note stripping, and Greysheet/GSID/blanking guards.
"""

import argparse
import copy
import hashlib
import json
import os
import re
import sys

from pathlib import Path

ALLOWED_MINTAGE_BLANKING_CODES = frozenset({
    "NAC1.CN.US.GD1.INDIANHEAD.1854.XX.TY2.1",
    "NAC1.CN.US.5CENTS.X.1925.XX.BASE.8",
})

ALLOWED_SOCIAL_POST_KEYS = (
    "platform",
    "url",
    "role",
    "date_et",
)

ALLOWED_MINTAGE_KEYS = (
    "value",
    "label",
    "source_url",
)

ALLOWED_FIGURES_METRIC_KEYS = (
    "value",
    "unit",
    "label",
    "source_url",
)

ALLOWED_SOURCE_KEYS = (
    "label",
    "url",
    "title",
)

SCALAR_TYPES = (str, int, float, bool, type(None))

STRIPPED_TOP_LEVEL_NOTE_KEYS = frozenset({
    "staff_notes",
    "social_notes",
})

BLOCKED_URL_PATTERNS = [
    re.compile(r"greysheet\.com", re.IGNORECASE),
    re.compile(r"cdn\.greysheet\.com", re.IGNORECASE),
    re.compile(r"api\.greysheet\.com", re.IGNORECASE),
    re.compile(r"https?://[^/]+/api/", re.IGNORECASE),
    re.compile(r"storage\.googleapis\.com/(?!numista-public)", re.IGNORECASE),
    re.compile(r"https?://(?:localhost|127\.0\.0\.1)(?::\d+)?(?:/|$)", re.IGNORECASE),
]

GSID_TOKEN_RE = re.compile(r"\bgsid\b", re.IGNORECASE)
SOURCE_URL_N_RE = re.compile(r"^source_url_(\d+)$")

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


def compute_md5(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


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


def extract_image_field(row, field_name, allowed_keys, dropped_log, nac_code):
    val = row.get(field_name)
    if val is None:
        return None, False
    if not isinstance(val, dict):
        print(f"DROPPED non-dict {field_name} for {nac_code}: {type(val).__name__}")
        dropped_log.append((nac_code, field_name))
        return None, False
    cleaned = sanitize_image_dict(val, allowed_keys)
    rewrote = val.get("source") == "collection photo, owner removed"
    return cleaned, rewrote


def _ensure_scalar(val, context):
    if not isinstance(val, SCALAR_TYPES):
        raise TypeError(f"Expected scalar value at {context}, got {type(val).__name__}")
    return val


def copy_extra_source_urls(src_dict, dst_dict):
    if not isinstance(src_dict, dict) or not isinstance(dst_dict, dict):
        raise TypeError("copy_extra_source_urls requires dict arguments")
    extra_keys = []
    for k in src_dict:
        m = SOURCE_URL_N_RE.match(k)
        if m and int(m.group(1)) >= 2 and src_dict[k]:
            if not isinstance(src_dict[k], str):
                raise TypeError(f"Expected str for {k}, got {type(src_dict[k]).__name__}")
            extra_keys.append((int(m.group(1)), k))
    for _, k in sorted(extra_keys):
        dst_dict[k] = src_dict[k]


def filter_mintage_dict(val):
    if not isinstance(val, dict):
        raise TypeError(f"Expected dict for mintage, got {type(val).__name__}")
    out = {k: _ensure_scalar(val[k], f"mintage.{k}") for k in ALLOWED_MINTAGE_KEYS if k in val}
    copy_extra_source_urls(val, out)
    return out


def filter_figures_metric_dict(val):
    if not isinstance(val, dict):
        raise TypeError(f"Expected dict for figures metric, got {type(val).__name__}")
    out = {k: _ensure_scalar(val[k], f"figures.*.{k}") for k in ALLOWED_FIGURES_METRIC_KEYS if k in val}
    copy_extra_source_urls(val, out)
    return out


def filter_sources_list(val):
    if not isinstance(val, list):
        raise TypeError(f"Expected list for sources, got {type(val).__name__}")
    out = []
    for s in val:
        if not isinstance(s, dict):
            raise TypeError(f"Expected dict element in sources, got {type(s).__name__}")
        cleaned_s = {k: _ensure_scalar(s[k], f"sources[].{k}") for k in ALLOWED_SOURCE_KEYS if k in s}
        if cleaned_s:
            out.append(cleaned_s)
    return out


def sanitize_social_posts(records):
    stripped_count = 0
    for rec in records:
        for top_key in STRIPPED_TOP_LEVEL_NOTE_KEYS:
            if top_key in rec:
                del rec[top_key]
                stripped_count += 1
        sp = rec.get("social_posts")
        if sp is not None:
            if not isinstance(sp, list):
                raise TypeError(f"Expected list for social_posts, got {type(sp).__name__}")
            cleaned_sp = []
            for entry in sp:
                if not isinstance(entry, dict):
                    raise TypeError(f"Expected dict element in social_posts, got {type(entry).__name__}")
                stripped_count += sum(1 for k in entry if k not in ALLOWED_SOCIAL_POST_KEYS)
                cleaned_entry = {}
                for k in ALLOWED_SOCIAL_POST_KEYS:
                    if k in entry:
                        v = entry[k]
                        if v is not None and not isinstance(v, str):
                            raise TypeError(f"Expected str or None for social_posts[].{k}, got {type(v).__name__}")
                        cleaned_entry[k] = v
                cleaned_sp.append(cleaned_entry)
            rec["social_posts"] = cleaned_sp
    return stripped_count


def compute_status_badge(is_pre_federal, is_placeholder, figures, mintage):
    comp_needs_src = False
    if isinstance(figures, dict) and isinstance(figures.get("composition"), dict):
        if figures["composition"].get("label") == "Needs source":
            comp_needs_src = True
    mint_needs_src = isinstance(mintage, dict) and mintage.get("label") == "Needs source"

    if is_pre_federal:
        return "Pre-Federal"
    if is_placeholder:
        return "Details coming"
    if comp_needs_src or mint_needs_src:
        return "Needs source"
    return None


def assert_no_greysheet_or_gsid(records):
    def _walk(obj, path, nac_code):
        if isinstance(obj, dict):
            for k, v in obj.items():
                if str(k).lower() == "gsid":
                    raise ValueError(f"Forbidden GSID key '{k}' at {nac_code}.{path}")
                _walk(v, f"{path}.{k}" if path else str(k), nac_code)
        elif isinstance(obj, list):
            for idx, item in enumerate(obj):
                _walk(item, f"{path}[{idx}]", nac_code)
        elif isinstance(obj, str):
            for pat in BLOCKED_URL_PATTERNS:
                if pat.search(obj):
                    raise ValueError(
                        f"Blocked Greysheet/CDN/API URL '{obj}' matching '{pat.pattern}' at {nac_code}.{path}"
                    )
            if GSID_TOKEN_RE.search(obj):
                raise ValueError(f"Forbidden GSID token in '{obj}' at {nac_code}.{path}")

    for rec in records:
        _walk(rec, "", rec.get("nac_code", "<unknown>"))


def assert_expected_counts(args, records, album_renames_count, source_rewrites_count, composition_scrub_count):
    pre_fed_count = sum(1 for r in records if r.get("is_pre_federal"))
    if args.expect_rows is not None and len(records) != args.expect_rows: raise ValueError(f"Expected {args.expect_rows} records, got {len(records)}")
    if args.expect_prefed is not None and pre_fed_count != args.expect_prefed: raise ValueError(f"C1 violation: Expected {args.expect_prefed} Pre-Federal records, got {pre_fed_count}")
    if args.expect_album_renames is not None and album_renames_count != args.expect_album_renames: raise ValueError(f"Expected {args.expect_album_renames} album renames, got {album_renames_count}")
    if args.expect_source_rewrites is not None and source_rewrites_count != args.expect_source_rewrites: raise ValueError(f"Expected {args.expect_source_rewrites} source rewrites, got {source_rewrites_count}")
    if args.expect_composition_scrubs is not None and composition_scrub_count != args.expect_composition_scrubs: raise ValueError(f"Expected {args.expect_composition_scrubs} composition scrubs, got {composition_scrub_count}")
    return pre_fed_count


def validate_report_path(report_path):
    raw_norm = report_path.replace("\\", "/")
    cleaned = "/".join(part.rstrip() for part in raw_norm.split("/"))
    norm_parts = [p.rstrip().lower() for p in Path(os.path.normpath(cleaned)).parts]
    repo_mobile = os.path.normpath(str((Path(__file__).resolve().parents[2] / "numista_mobile").resolve())).lower()
    resolved_cleaned = os.path.normpath(os.path.abspath(cleaned)).lower()
    if "numista_mobile" in norm_parts or resolved_cleaned == repo_mobile or resolved_cleaned.startswith(repo_mobile + os.sep):
        raise ValueError(f"Refusing --report path under numista_mobile/: {report_path}")


def write_output_and_report(records, output_path, report_path, report_data):
    assert_no_greysheet_or_gsid(records)
    out_dir = os.path.dirname(os.path.abspath(output_path))
    os.makedirs(out_dir, exist_ok=True)
    with open(output_path, "w", encoding="utf-8") as f:
        json.dump(records, f, indent=2, ensure_ascii=False)

    output_md5 = compute_md5(output_path)
    report_data["output_md5"] = output_md5

    rep_dir = os.path.dirname(os.path.abspath(report_path))
    os.makedirs(rep_dir, exist_ok=True)
    with open(report_path, "w", encoding="utf-8") as f:
        json.dump(report_data, f, indent=2, ensure_ascii=False)

    print(f"Successfully generated {len(records)} sanitized records to: {output_path} (md5={output_md5})")
    print(f"Wrote build report to: {report_path}")


def run_full_mode(args):
    input_path = args.input
    if not os.path.exists(input_path):
        raise FileNotFoundError(f"Input file not found: {input_path}")

    input_md5 = compute_md5(input_path)
    with open(input_path, "r", encoding="utf-8") as f:
        raw_lines = [line.strip() for line in f if line.strip()]
    print(f"MODE=full input={input_path} input_md5={input_md5} input_rows={len(raw_lines)}")

    records = []
    album_renames_count = 0
    source_rewrites_count = 0
    composition_scrub_count = 0
    dropped_log = []

    primary_keys = ["url", "full_url", "file", "side", "unique_side", "license", "credit", "source", "source_url", "resolution"]
    type_keys = ["url", "file", "side", "note", "resolution", "source"]
    secondary_keys = ["url", "file", "side", "resolution", "source", "unique_side"]
    extra_keys = ["url", "full_url", "side", "unique_side", "license", "credit", "source_url", "resolution"]

    for line in raw_lines:
        row = json.loads(line)
        nac_code = row.get("nac_code")

        name = row.get("name")
        series = row.get("series")
        if nac_code in BOUND_12:
            name = BOUND_12[nac_code]["name"]
            series = BOUND_12[nac_code]["series"]
            album_renames_count += 1

        history = row.get("history")
        if nac_code == "NAC1.CN.US.20DOLLARS.COINS.1849.P.BASE.S" and history:
            history = history.replace("This large collection includes", "This large holding includes")

        primary_image, rw_p = extract_image_field(row, "primary_image", primary_keys, dropped_log, nac_code)
        type_image, rw_t = extract_image_field(row, "type_image", type_keys, dropped_log, nac_code)
        secondary_image, rw_s = extract_image_field(row, "secondary_image", secondary_keys, dropped_log, nac_code)
        source_rewrites_count += int(rw_p) + int(rw_t) + int(rw_s)

        extra_images = []
        for e in (row.get("extra_images") or []):
            cleaned_e = sanitize_image_dict(e, extra_keys)
            if cleaned_e:
                extra_images.append(cleaned_e)

        varieties = []
        for v in (row.get("varieties") or []):
            if not isinstance(v, dict):
                continue
            cleaned_v = {k: v[k] for k in ["name", "attribution", "reference_work"] if k in v}
            if cleaned_v:
                varieties.append(cleaned_v)

        sources = []
        for s in (row.get("sources") or []):
            if not isinstance(s, dict):
                continue
            stype = s.get("type") or ""
            slabel = s.get("label") or ""
            surl = s.get("url") or ""
            if stype == "collection-derived" or "collection-derived" in slabel:
                continue
            if "harvey-b-jacobson-jr-collection" in surl:
                continue
            cleaned_s = {k: s[k] for k in ["label", "url", "title"] if k in s}
            if cleaned_s:
                sources.append(cleaned_s)

        mintage = None
        if isinstance(row.get("mintage"), dict):
            m = row["mintage"]
            mintage = {
                "value": m.get("value"),
                "label": m.get("label"),
                "source_url": m.get("source_url"),
            }
            copy_extra_source_urls(m, mintage)

        figures = None
        if isinstance(row.get("figures"), dict):
            fig_in = row["figures"]
            figures = {}
            for metric in ["mintage", "weight_g", "diameter_mm", "fineness", "composition"]:
                if isinstance(fig_in.get(metric), dict):
                    m_obj = fig_in[metric]
                    lbl = m_obj.get("label")
                    if metric == "composition":
                        if m_obj.get("status") == "COLLECTION_DERIVED" or (lbl and "collection-derived" in lbl):
                            composition_scrub_count += 1
                            lbl = "Needs source"
                    fig_entry = {
                        "value": m_obj.get("value"),
                        "unit": m_obj.get("unit"),
                        "label": lbl,
                        "source_url": m_obj.get("source_url"),
                    }
                    copy_extra_source_urls(m_obj, fig_entry)
                    figures[metric] = fig_entry

        mint_limits = None
        if isinstance(row.get("mint_limits"), dict):
            ml = row["mint_limits"]
            mint_limits = {
                k: ml[k]
                for k in ["product_limit", "label", "status", "source_url"]
                if k in ml
            }
            copy_extra_source_urls(ml, mint_limits)

        is_pre_federal = (row.get("pre_federal") is True)
        is_placeholder = (row.get("display_label") == "details coming")
        is_interleaved = (row.get("fold_source") == "seed_images")
        status_badge = compute_status_badge(is_pre_federal, is_placeholder, figures, mintage)

        social_posts = copy.deepcopy(row.get("social_posts"))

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
        if mint_limits is not None:
            rec["mint_limits"] = mint_limits
        records.append(rec)

    stripped_social_notes = sanitize_social_posts(records)
    pre_fed_count = assert_expected_counts(
        args, records, album_renames_count, source_rewrites_count, composition_scrub_count
    )

    report_path = args.report
    report_data = {
        "mode": "full",
        "input_md5": input_md5,
        "output_md5": None,
        "row_count": len(records),
        "pre_federal_count": pre_fed_count,
        "album_renames_count": album_renames_count,
        "source_rewrites_count": source_rewrites_count,
        "composition_scrub_count": composition_scrub_count,
        "dropped_non_dict_images": dropped_log,
        "stripped_social_notes": stripped_social_notes,
        "applied_folds": [],
        "blanked_mintages": [],
    }
    write_output_and_report(records, args.output, report_path, report_data)
    return 0


def _apply_fold_field(rec, field_name, new_value):
    if field_name == "mintage":
        rec["mintage"] = filter_mintage_dict(new_value)
    elif field_name == "figures.mintage":
        if rec.get("figures") is None:
            rec["figures"] = {}
        rec["figures"]["mintage"] = filter_figures_metric_dict(new_value)
    elif field_name == "history":
        rec["history"] = new_value
    elif field_name == "sources":
        rec["sources"] = filter_sources_list(new_value)
    elif field_name == "social_posts[0].note":
        sp = rec.get("social_posts")
        if isinstance(sp, list) and len(sp) > 0 and isinstance(sp[0], dict):
            if new_value is None:
                sp[0].pop("note", None)
            else:
                sp[0]["note"] = new_value
    else:
        raise ValueError(f"Unsupported fold field: {field_name}")


def run_fold1_mode(args):
    base_path = args.base
    if not os.path.exists(base_path):
        raise FileNotFoundError(f"Base catalog file not found: {base_path}")

    base_md5 = compute_md5(base_path)
    with open(base_path, "r", encoding="utf-8") as f:
        records = json.load(f)

    allowed_codes = None
    if args.codes:
        if os.path.exists(args.codes):
            with open(args.codes, "r", encoding="utf-8") as f:
                allowed_codes = {line.strip() for line in f if line.strip()}
        else:
            allowed_codes = {c.strip() for c in args.codes.split(",") if c.strip()}

    fold_summaries = []
    for fp in args.folds:
        if not os.path.exists(fp):
            raise FileNotFoundError(f"Fold manifest not found: {fp}")
        fmd5 = compute_md5(fp)
        with open(fp, "r", encoding="utf-8") as f:
            flines = [line.strip() for line in f if line.strip()]
        fold_summaries.append({"path": fp, "lines": len(flines), "md5": fmd5})

    print(
        f"MODE=fold1 base={base_path} base_md5={base_md5} base_rows={len(records)} "
        f"folds={[(os.path.basename(x['path']), x['lines'], x['md5']) for x in fold_summaries]}"
    )

    base_mintage_values = {
        r["nac_code"]: (r.get("mintage") or {}).get("value")
        for r in records
    }
    by_code = {r["nac_code"]: r for r in records}

    for fs in fold_summaries:
        with open(fs["path"], "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                entry = json.loads(line)
                nac_code = entry["nac_code"]
                if allowed_codes is not None and nac_code not in allowed_codes:
                    continue
                if nac_code not in by_code:
                    raise KeyError(f"Fold target nac_code not found in base catalog: {nac_code}")
                rec = by_code[nac_code]

                if "fields" in entry and isinstance(entry["fields"], list):
                    nv = entry["new_value"]
                    for fld in entry["fields"]:
                        _apply_fold_field(rec, fld, nv[fld])
                elif "field" in entry:
                    _apply_fold_field(rec, entry["field"], entry["new_value"])
                else:
                    raise ValueError(f"Unrecognized fold entry schema for {nac_code}: {list(entry.keys())}")

                rec["status_badge"] = compute_status_badge(
                    rec.get("is_pre_federal") is True,
                    rec.get("is_placeholder") is True,
                    rec.get("figures"),
                    rec.get("mintage"),
                )

    # Post-fold sanitization of social_posts[].note & staff/social notes (AMEND-4/5)
    stripped_social_notes = sanitize_social_posts(records)

    # Blanking Rule (AMEND-1/3): non-null -> None mintage.value permitted ONLY on Morgan-ruled codes
    blanked_mintages = []
    for rec in records:
        nc = rec["nac_code"]
        old_val = base_mintage_values.get(nc)
        new_val = (rec.get("mintage") or {}).get("value")
        if old_val is not None and new_val is None:
            if nc not in ALLOWED_MINTAGE_BLANKING_CODES:
                raise ValueError(
                    f"Unauthorized mintage blanking (non-null -> None) on {nc}: {old_val} -> None"
                )
            blanked_mintages.append(nc)

    pre_fed_count = assert_expected_counts(args, records, 0, 0, 0)

    report_path = args.report
    report_data = {
        "mode": "fold1",
        "input_md5": base_md5,
        "output_md5": None,
        "row_count": len(records),
        "pre_federal_count": pre_fed_count,
        "album_renames_count": 0,
        "source_rewrites_count": 0,
        "composition_scrub_count": 0,
        "dropped_non_dict_images": [],
        "stripped_social_notes": stripped_social_notes,
        "applied_folds": fold_summaries,
        "blanked_mintages": blanked_mintages,
    }
    write_output_and_report(records, args.output, report_path, report_data)
    return 0


def build_arg_parser():
    parser = argparse.ArgumentParser(description="Build public catalog JSON (full or fold1 mode)")
    parser.add_argument("--mode", required=True, choices=["full", "fold1"], help="Build mode")
    parser.add_argument("--output", required=True, help="Output public catalog JSON path")
    parser.add_argument("--input", help="Master entries JSONL path (required for --mode full)")
    parser.add_argument("--base", help="Base live catalog JSON path (required for --mode fold1)")
    parser.add_argument("--folds", nargs="+", help="Ordered fold manifest JSONL paths (for --mode fold1)")
    parser.add_argument("--codes", help="Optional NAC code file or comma-separated list (for --mode fold1)")
    parser.add_argument("--report", required=True, help="Required build_report.json output path (must not be under numista_mobile/)")
    parser.add_argument("--expect-rows", type=int, default=None)
    parser.add_argument("--expect-prefed", type=int, default=None)
    parser.add_argument("--expect-album-renames", type=int, default=None)
    parser.add_argument("--expect-source-rewrites", type=int, default=None)
    parser.add_argument("--expect-composition-scrubs", type=int, default=None)
    return parser


def main(argv=None):
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    validate_report_path(args.report)
    if args.mode == "full":
        if not args.input:
            parser.error("--input is required when --mode full")
        return run_full_mode(args)
    else:
        if not args.base:
            parser.error("--base is required when --mode fold1")
        if not args.folds and not args.codes:
            parser.error("--folds (or --codes) is required when --mode fold1")
        if not args.folds:
            args.folds = []
        return run_fold1_mode(args)


if __name__ == "__main__":
    sys.exit(main())
