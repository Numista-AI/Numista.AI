#!/usr/bin/env python3
"""
validate_catalog_batch.py
-------------------------
Deterministic Catalog Validator & 100%-Row P10 All-Rows Display Scanner
for US Numismatics Catalog Completion Plan v4.3 (TRK-002, DEC-001).

Implements every check specified in PLAN.md §2a, §2b, §3, §4 W4, §6, §7 and
CR_INPUT_v4_3_20261123.md §C3, §D, §E:
  1. Schema & Structural:
       - JSONL object parsing
       - Recursive snake_case key enforcement
       - Required fields per class (coin / banknote / medal)
       - NAC1 grammar & exact Crockford-32 check-character verification
         (exact algorithm parity with numista_backend/catalog_nac1.py)
       - Intra-batch and cross-master (--master) duplicate detection
       - Forbidden price-field guard (§7 D8)
  2. Primary Source & Prohibited Source Checks:
       - Valid http(s):// URL in sources[] (or primary_citations[])
       - Reject banned public sources (Greysheet, Red Book, CDN, GSID)
       - Reject secrets/API keys/tokens and user PII in public fields
       - Reject Smithsonian mintage claims in mintage.source_url (§7)
       - Tier A / Tier B primary source verification
       - Quoted-line verification against --sources-csv + fetched page text
         (emitting structured Muse exception report in --check-network mode)
  3. Image Checks (§2b & §4 W4):
       - Strict licence whitelist enforcement (Public domain, CC0, PDM,
         NoC-US, US government work, USMINT matched on usmint.gov,
         OWNER_ERIC_SEAMAN, CC BY / CC BY-SA only with attribution metadata,
         ANS/museum only when whitelist licence stated; reject UNKNOWN /
         BNF_GALLICA_NONCOMMERCIAL / restricted licences as primary_image)
       - HTTP 200 + real image/* MIME verification (in --check-network mode)
       - Unique-side / both-sides rule flagging (routed to Muse exceptions)
       - AI render exact label enforcement:
           "AI-generated image of the coin in pristine condition"
       - AI never primary_image when a usable real photo exists
  4. All-Rows Display Scan (Rule P10 — 100% of rows):
       (1) Raw booleans (true/false/True/False) in display fields
       (2) Internal IDs (NAC1., UUIDs, ref_coin_type_, doc_id, snake_case
           tokens, internal enum tokens) in human-facing display labels
       (3) Missing or literal "null" / "None" / "NaN" text in display fields
       (4) 4+ digit numbers missing commas in display fields (properly
           excluding 4-digit years 1600-2099, dates, denominations, and
           non-numeric/identifier strings)
  5. Whole-Master Summary & C3 Varieties-and-Errors Recount (--mode master):
       - Formats copy-paste summary block for CR_WRITTEN_<YYYYMMDD>.md
       - Counts generic mint_error_categories rows, nonempty varieties[]
         rows & sub-entries, display-name keyword matches, and optional
         --error-leads rematch.

Pure Python 3 standard library only (zero third-party runtime dependencies).
"""

from __future__ import annotations

import argparse
import csv
import dataclasses
import datetime as dt
import hashlib
import html as html_lib
import ipaddress
import json
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence, Set, Tuple

# =============================================================================
# Constants & Canonical NAC1 Check-Character Algorithm (exact parity w/ catalog_nac1.py)
# =============================================================================

VALIDATOR_VERSION = "1.1.0-v4.3"

CROCKFORD_32 = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

# Exact match to numista_backend/catalog_nac1.py; uses \Z (not $) to reject trailing '\n' (m1)
NAC1_REGEX = re.compile(
    r"\A(?P<payload>NAC1\.(?P<kind>CN|BN|MD|TK|ST)\.(?P<cc>US|CO|PF|CS|FS)\."
    r"(?P<denom>[A-Z0-9]{2,8})\.(?P<series>[A-Z0-9_]{2,12})\."
    r"(?P<year>[0-9]{4}[A-Z]?|ND|XXXX)\.(?P<fac>P|D|S|W|CC|O|C|DD|M|MO|L|PTS|PH|BEP|NARA|XX)\."
    r"(?P<var>[A-Z0-9_]{2,12}))\.(?P<chk>[0-9A-HJ-KM-NP-TV-Z])\Z"
)

SNAKE_CASE_KEY_RE = re.compile(r"^[a-z][a-z0-9_]*$")

AI_REQUIRED_LABEL = "AI-generated image of the coin in pristine condition"

CLASS_NORMALIZATION: Dict[str, str] = {
    "coin": "coin",
    "coins": "coin",
    "cn": "coin",
    "banknote": "banknote",
    "banknotes": "banknote",
    "bank_note": "banknote",
    "bank_notes": "banknote",
    "note": "banknote",
    "notes": "banknote",
    "currency": "banknote",
    "pog": "banknote",
    "pogs": "banknote",
    "bn": "banknote",
    "medal": "medal",
    "medals": "medal",
    "md": "medal",
    "token": "token",
    "tokens": "token",
    "tk": "token",
    "stamp": "stamp",
    "stamps": "stamp",
    "st": "stamp",
}

NAC1_KIND_TO_CLASS: Dict[str, str] = {
    "CN": "coin",
    "BN": "banknote",
    "MD": "medal",
    "TK": "token",
    "ST": "stamp",
}

# Forbidden price / Greysheet keys per PLAN.md §7 D8
FORBIDDEN_PRICE_KEYS: Set[str] = {
    "price",
    "prices",
    "greysheet_price",
    "greysheet_bid",
    "greysheet_ask",
    "greysheet_url",
    "greysheet_id",
    "gsid",
    "cdn_id",
    "cdn_price",
    "cpg_price",
    "wholesale_price",
    "retail_price",
    "bid_price",
    "ask_price",
}

# Banned public sources (leads only, never public source — PLAN.md §4 W3b, §6, §7 D8)
BANNED_SOURCE_HOST_PATTERNS: Tuple[re.Pattern[str], ...] = (
    re.compile(r"(?:^|\.)greysheet\.com$", re.IGNORECASE),
    re.compile(r"(?:^|\.)cdnexchange\.com$", re.IGNORECASE),
    re.compile(r"(?:^|\.)cdnpublishing\.com$", re.IGNORECASE),
    re.compile(r"(?:^|\.)whitman\.com$", re.IGNORECASE),
)

BANNED_SOURCE_TEXT_PATTERNS: Tuple[Tuple[str, re.Pattern[str]], ...] = (
    ("Greysheet", re.compile(r"\bgrey\s*sheet\b|\bgreysheet\b", re.IGNORECASE)),
    ("Red Book", re.compile(r"\bred\s*book\b|\bredbook\b|\byeoman\b", re.IGNORECASE)),
    (
        "CDN",
        re.compile(
            r"\bcoin\s+dealer\s+newsletter\b|\bcdn\s+publishing\b|\bcdnpublishing\b|\bcdnexchange\b",
            re.IGNORECASE,
        ),
    ),
    ("GSID", re.compile(r"\bgsid\b(?:\s*[:=#_-]?\s*\d+)?", re.IGNORECASE)),
)

# Standalone CDN token in source label/name (avoids matching generic image CDN URLs)
BANNED_SOURCE_LABEL_CDN_RE = re.compile(r"\bcdn\b", re.IGNORECASE)

# Collector-reference-only hosts (not Tier A/B primary sources)
COLLECTOR_REF_HOSTS: Tuple[str, ...] = (
    "pcgs.com",
    "ngccoin.com",
    "ha.com",
    "heritageauctions.com",
    "pmgnotes.com",
    "numista.com",
    "cointrackers.com",
    "coinworld.com",
    "wikipedia.org",
    "ebay.com",
    "apmex.com",
    "jmbullion.com",
)

# Tier A primary-source hosts (§7)
TIER_A_HOSTS: Tuple[str, ...] = (
    "usmint.gov",
    "bep.gov",
    "treasury.gov",
    "fraser.stlouisfed.org",
    "loc.gov",
    "congress.gov",
    "govinfo.gov",
    "archives.gov",
    "si.edu",
    "openaccess.si.edu",
    "ids.si.edu",
    "americanhistory.si.edu",
    "nnp.wustl.edu",
)

# Tier B academic / institutional hosts (§7)
TIER_B_HOSTS: Tuple[str, ...] = (
    "numismatics.org",
    "ikmk.smb.museum",
)

# Secret / credential patterns forbidden anywhere in shared catalog files (§7 D8)
SECRET_PATTERNS: Tuple[Tuple[str, re.Pattern[str]], ...] = (
    (
        "URL_QUERY_SECRET",
        re.compile(
            r"[?&](?:api_key|apikey|si_api_key|access_token|auth_token|token|secret|password|client_secret)=[^&\s]+",
            re.IGNORECASE,
        ),
    ),
    ("GOOGLE_API_KEY", re.compile(r"\bAIza[0-9A-Za-z_-]{20,}\b")),
    ("OPENAI_OR_SK_KEY", re.compile(r"\bsk-[A-Za-z0-9_-]{20,}\b")),
    ("GITHUB_TOKEN", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{20,}\b")),
    ("AWS_ACCESS_KEY", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("SLACK_TOKEN", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b")),
    ("BEARER_TOKEN", re.compile(r"\bBearer\s+[A-Za-z0-9._~+/-]{20,}=*\b")),
    ("PRIVATE_KEY_BLOCK", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")),
    ("SI_API_KEY_LITERAL", re.compile(r"\bSI_API_KEY\s*=\s*\S+")),
)

# PII patterns forbidden in public image credits (§2b & catalog_models.py §2.3.3)
CREDIT_PII_PATTERNS: Tuple[re.Pattern[str], ...] = (
    re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"),
    re.compile(r"\bverified\s+contributor\s*:", re.IGNORECASE),
    re.compile(r"\buid\s*:", re.IGNORECASE),
    re.compile(r"\buser_[a-zA-Z0-9_-]+"),
)

# Image field names from PLAN.md §1a
IMAGE_OBJECT_FIELDS = ("primary_image", "secondary_image", "type_image")
IMAGE_LIST_FIELDS = ("additional_images", "extra_images", "ai_replica_images", "image_candidates")
PUBLISHED_IMAGE_FIELDS = (
    "primary_image",
    "secondary_image",
    "additional_images",
    "extra_images",
    "ai_replica_images",
)

# Licence whitelist normalization (§4 W4)
DIRECT_WHITELIST_LICENSES: Set[str] = {
    "PUBLIC_DOMAIN",
    "PUBLIC DOMAIN",
    "PD",
    "CC0",
    "CC0_1.0",
    "CC0 1.0",
    "CC0-1.0",
    "PDM",
    "PDM_1.0",
    "PDM 1.0",
    "PDM-1.0",
    "NOC-US",
    "NOC_US",
    "NOC US",
    "US_GOVERNMENT_WORK",
    "US GOVERNMENT WORK",
    "US_GOV_PUBLIC_DOMAIN",
    "US GOV PUBLIC DOMAIN",
    "USGOV",
    "SMITHSONIAN_CC0",
    "COMMUNITY_VERIFIED_CC0",
}

USMINT_LICENSES: Set[str] = {
    "USMINT",
    "US_MINT",
    "US MINT",
    "US_MINT_PRODUCT",
    "US_MINT_OFFICIAL",
}

OWNER_LICENSES: Set[str] = {
    "OWNER_ERIC_SEAMAN",
}

CC_BY_LICENSES_RE = re.compile(
    r"^CC[\s_-]*BY(?:[\s_-]*SA)?(?:[\s_-]*\d+(?:\.\d+)?)?(?:[\s_-]*(?:UNPORTED|INTERNATIONAL|GENERIC|US))?$",
    re.IGNORECASE,
)

# Reject NC/ND Creative Commons and restricted/unknown licences explicitly
BANNED_LICENSES_RE = re.compile(
    r"(?:UNKNOWN|BNF|GALLICA|NONCOMMERCIAL|CC[\s_-]*BY[\s_-]*NC|CC[\s_-]*BY[\s_-]*ND|"
    r"ALL[\s_-]*RIGHTS[\s_-]*RESERVED|COPYRIGHT|RESTRICTED|GRADER|PCGS|NGC|HERITAGE|"
    r"PENDING_AAFES_PERMISSION|UNLICENSED|NONE|^$)",
    re.IGNORECASE,
)

MUSEUM_BARE_LICENSES: Set[str] = {
    "ANS",
    "MUSEUM",
    "SMITHSONIAN",
    "IKMK",
    "INSTITUTIONAL",
    "INSTITUTIONAL_PERMISSION",
}

APP_STOCK_COPY_MARKERS: Tuple[str, ...] = (
    "gcs_reference",
    "gcs_usmint_official",
    "ai_generated_imagen3",
    "wikimedia",
)

# Display-field configuration (Rule P10 — M1: default-scan ALL string/scalar leaves
# recursively, skipping ONLY the explicit technical/non-display deny-list below)
CORE_DISPLAY_NAME_KEYS: Tuple[str, ...] = ("display_name", "title", "name")

# Short label keys (where bare 'true'/'false' words and snake_case/ENUM tokens are strictly flagged)
SHORT_DISPLAY_LABEL_KEYS: Set[str] = {
    "display_name",
    "name",
    "title",
    "subtitle",
    "short_title",
    "long_title",
    "display",
    "display_label",
    "label",
    "public_text",
    "card_text",
    "formatted",
    "year_display",
    "mint_display",
    "denomination_display",
    "series_display",
    "mintage_display",
    "mintage_label",
    "mintage_text",
    "series",
    "era",
    "designer",
    "program",
    "badges",
    "credit",
    "image_source_credit",
    "caption",
    "ai_label",
    "edge",
    "composition",
    "designer_obverse",
    "designer_reverse",
    "denomination",
    "variety",
}

DISPLAY_NUMERIC_KEYS: Set[str] = {
    "display",
    "display_label",
    "label",
    "text",
    "public_text",
    "card_text",
    "formatted",
    "mintage_display",
    "mintage_label",
    "mintage_text",
    "history",
    "context",
    "fun_fact",
    "design_notes",
    "pcgs_coinfacts_notes",
    "badges",
}

DISPLAY_SUFFIXES: Tuple[str, ...] = (
    "_display",
    "_label",
    "_title",
    "_caption",
    "_summary",
    "_description",
    "_text",
)

# Entire subtrees that contain citation/provenance/audit metadata rather than card display copy
NON_DISPLAY_SUBTREES: Set[str] = {
    "sources",
    "primary_citations",
    "concordance",
    "alt_numbers",
    "field_provenance",
    "fact_check",
    "facts_pending",
    "sag_review",
    "w3_lead_matches",
}

# Explicit technical/non-display leaf keys excluded from P10 default leaf scan (M1)
NON_DISPLAY_KEYS: Set[str] = {
    # Identifiers, slugs, codes, hashes
    "nac_code",
    "nac_aliases",
    "id",
    "doc_id",
    "uuid",
    "seo_slug",
    "edanmdm_id",
    "buffer_id",
    "lead_id",
    "product_code",
    "design_number",
    "design_number_system",
    "accession",
    "sha1",
    "sha256",
    "md5",
    "pcgs",
    "reused_from",
    "variety_id",
    # Enums, classifications, workflow/review statuses
    "kind",
    "cc",
    "country_era",
    "state_or_entity",
    "denomination_class",
    "facility_code",
    "mint",
    "mint_mark",
    "class",
    "item_class",
    "asset_class",
    "entry_type",
    "entry_kind",
    "type",
    "record_status",
    "image_status",
    "catalog_section",
    "catalog_version",
    "proposal_status",
    "proposal_status_before_fold",
    "seed_status",
    "seed_type",
    "source_status",
    "status",
    "status_label",
    "sag_status",
    "visibility",
    "tier",
    "role",
    "platform",
    "use",
    "scope",
    "origin",
    "verdict",
    "approval",
    "authorization",
    "placeholder_rule",
    "image_tier",
    "image_license",
    "image_license_type",
    "license",
    "licence",
    "whitelist_license",
    "underlying_license",
    "default_face",
    "precious_metal_type",
    "alignment",
    "side",
    "image_type",
    "source_type",
    "match",
    "strike",
    "finish",
    "resolution",
    # URLs, file paths, dates, timestamps, internal logs
    "url",
    "full_url",
    "source_url",
    "document_url",
    "primary_source_url",
    "usmint_product_url",
    "matched_source_url",
    "obverse_image_url",
    "reverse_image_url",
    "credit_url",
    "title_url",
    "archived_url",
    "original_url",
    "product_url_mint",
    "link",
    "href",
    "file",
    "filename",
    "path",
    "local_path",
    "gcs_path",
    "original_box_path",
    "laptop_backup_path",
    "local_manifest",
    "evidence_file",
    "verdict_file",
    "source",
    "second_source",
    "confirmed_by",
    "verified_by",
    "by",
    "last_verified_at",
    "created_at",
    "updated_at",
    "verified_date",
    "confirmed_date",
    "added",
    "updated",
    "date_et",
    "posted_et",
    "release_date",
    "release_time_et",
    "coinage_ended",
    "catalog_write_note",
    # Structural boolean metadata flags (legitimate JSON bools)
    "mint_mark_on_coin",
    "has_obverse_image",
    "has_reverse_image",
    "mintage_estimated",
    "unique_side",
    "unique_side_ok",
    "image_side_ok",
    "year_and_mint_opposite_sides",
    "is_ai",
    "ai_generated",
    "isAiGenerated",
    "is_primary",
    "dev_fixture",
    "reference_only",
    "published",
    "published_on_x",
    "held_from_live",
    "local_exists",
    "publish_ready",
    "category_entry",
    "post_independence",
    "pre_federal",
    "social_eligible",
    "do_not_attribute_variety",
    # Raw numeric measurement fields (only skipped when value is numeric, NOT string!)
}

# Suffixes for technical/non-display leaf keys (URLs, paths, hashes, timestamps, IDs)
NON_DISPLAY_KEY_SUFFIXES: Tuple[str, ...] = (
    "_url",
    "_urls",
    "_path",
    "_file",
    "_dir",
    "_sha256",
    "_sha1",
    "_md5",
    "_hash",
    "_at",
    "_utc",
    "_timestamp",
)

# Raw numeric measurement keys where JSON int/float is raw data (not display copy),
# though if a string is stored there it IS still scanned!
RAW_NUMERIC_DATA_KEYS: Set[str] = {
    "year",
    "mintage_official_mint",
    "mintage_commercial",
    "mintage_proof",
    "official",
    "commercial",
    "proof",
    "weight_grams",
    "weight_g",
    "weight_grains",
    "diameter_mm",
    "height_mm",
    "fineness",
    "actual_metal_weight_oz",
    "size_bytes",
    "product_price_usd",
    "grounding_score",
    "value_written",
    "position_in_denomination",
    "value",
}

# P10 Regexes
URL_STRIP_RE = re.compile(r"https?://\S+", re.IGNORECASE)

# P10-1: Raw booleans
BOOL_EXACT_RE = re.compile(r"^(?:true|false)$", re.IGNORECASE)
BOOL_SHORT_LABEL_RE = re.compile(r"\b(?:true|false)\b", re.IGNORECASE)
BOOL_PROSE_INTERP_RE = re.compile(
    r"(?:[:=(\[|/,]\s*(?:true|false)\b|\b(?:true|false)\s*[)\]|/,]|(?<!^)\s\b(?:True|False)\b)"
)

# P10-2: Internal IDs in human-facing labels
NAC1_IN_LABEL_RE = re.compile(r"\bNAC1\.[A-Z0-9._-]+\b")
UUID_RE = re.compile(
    r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"
)
REF_PREFIX_RE = re.compile(r"\bref_[a-z0-9_]+\b")
DOC_ID_TOKEN_RE = re.compile(r"\b(?:doc_id|doc_[a-z0-9_]+|[A-Z0-9._-]+_SLOT\d+|SLOT\d+)\b")
SNAKE_TOKEN_IN_LABEL_RE = re.compile(r"\b[a-z][a-z0-9]*(?:_[a-z0-9]+)+\b")
UPPER_ENUM_IN_LABEL_RE = re.compile(r"\b[A-Z]{2,}(?:_[A-Z0-9]{2,})+\b")

# P10-3: Missing or literal null / None / NaN
NULL_EXACT_RE = re.compile(r"^(?:null|none|nan)$", re.IGNORECASE)
# Case-sensitive None check so we don't misfire on lowercase English "none" in prose
# unless it's exact "none" or after ":" / "=" / "(" / "[".
NONE_CASE_SENSITIVE_RE = re.compile(
    r"(?:[:=(\[|/,]\s*none\b|\bNone\b)",
)
NULL_OR_NAN_RE = re.compile(r"\b(?:null|nan)\b", re.IGNORECASE)

# P10-4: 4+ digit numbers missing commas (plus m8 floats >= 1000 & misplaced commas)
# Strip dates, <1000 decimals, currency denominations, catalog/statute refs before matching
ISO_DATE_RE = re.compile(r"\b\d{4}[-/]\d{1,2}[-/]\d{1,2}(?:[T ]\d{2}:\d{2}(?::\d{2})?Z?)?\b")
SLASH_DATE_RE = re.compile(r"\b\d{1,2}/\d{1,2}/\d{4}\b")
# Only strip small decimals (< 1000, e.g. 0.9999, 26.5, .900) so 400000.0 IS still caught (m8)!
SMALL_DECIMAL_NUM_RE = re.compile(r"(?<![\d,])\b\d{1,3}\.\d+\b|(?<!\d)\.\d+\b")
# Currency denomination patterns: "$1000", "$5000", "$10000", "1000-Dollar", "1000 Dollars", "5000 Cents"
DENOM_PREFIX_RE = re.compile(r"\$\s*\d{4,}\b")
DENOM_SUFFIX_RE = re.compile(
    r"\b\d{4,}(?:\s*-\s*|\s+)(?:dollars?|cents?|pesos?|reales?|mills?|mils?|francs?|"
    r"gold\s+certificates?|silver\s+certificates?|treasury\s+notes?|"
    r"federal\s+reserve\s+notes?|legal\s+tender\s+notes?|national\s+bank\s+notes?)\b",
    re.IGNORECASE,
)
# Non-numeric / catalog / statute / series identifiers
CATALOG_REF_RE = re.compile(
    r"(?:\b(?:VAM|KM|Fr|F|W|B|S|C|O|R|J|G|P\.?L\.?|Stat|Sec|Ch|Chapter|Section|Act|"
    r"No|Nos|Plate|Series|Friedberg|Krause|Yeoman|Sheldon|Newcomb|Breen|Overton|Bolender|"
    r"Cohen|Snow|Fivaz|Stanton|FS|DDO|DDR|RPM|OMM|MPD|RPD|S/N|SN|SKU|Catalog|Item|Code|Ref|"
    r"Public\s+Law|Pub\.?\s*L\.?)\s*[#.\-:]?\s*\d{4,}[A-Za-z0-9-]*\b|#\d{4,}\b|"
    r"\b[A-Za-z]{1,6}[-_#]\d{4,}[A-Za-z0-9-]*\b|\b\d{4,}[A-Za-z]+\b)",
    re.IGNORECASE,
)
# Standalone unformatted 4+ digit integer or float >= 1000 (e.g. 400000 or 400000.0)
UNFORMATTED_INT_OR_FLOAT_RE = re.compile(r"(?<![\d,])\b(\d{4,}(?:\.\d+)?)\b(?![\d,])")
# Misplaced comma grouping such as 1,2345 or 12,34 (m8)
MISPLACED_COMMA_RE = re.compile(r"(?<![\d,])\b(\d{1,3}(?:,\d{1,2}|,\d{4,})(?:,\d+)*)\b(?![\d,])")

# C3 Varieties and Errors display-name keywords (CR_INPUT §C3)
C3_NAME_KEYWORDS: Tuple[Tuple[str, re.Pattern[str]], ...] = (
    ("overdate", re.compile(r"\boverdate\b", re.IGNORECASE)),
    ("error", re.compile(r"\berror\b", re.IGNORECASE)),
    ("doubled_die", re.compile(r"\bdoubled\s+die\b", re.IGNORECASE)),
    ("variety", re.compile(r"\bvariety\b", re.IGNORECASE)),
    (
        "other",
        re.compile(
            r"\b(?:off-center|off\s+center|broadstrike|clipped|blank|mule)\b",
            re.IGNORECASE,
        ),
    ),
)

# =============================================================================
# Data Structures
# =============================================================================


@dataclasses.dataclass
class Finding:
    severity: str  # "ERROR" | "WARNING"
    category: str  # "SCHEMA" | "NAC1" | "DUPLICATE" | "SOURCE" | "IMAGE" | "P10_DISPLAY" | "NETWORK"
    code: str
    message: str
    line_no: Optional[int] = None
    nac_code: Optional[str] = None
    field: Optional[str] = None
    sample_value: Optional[str] = None

    def to_dict(self) -> Dict[str, Any]:
        return dataclasses.asdict(self)


@dataclasses.dataclass
class MuseException:
    exception_type: str  # "IMAGE_SIDE_RULE" | "QUOTED_LINE_MISMATCH" | "SOURCE_HTTP_ERROR" | "IMAGE_HTTP_ERROR"
    nac_code: Optional[str]
    line_no: Optional[int]
    url: Optional[str]
    reason: str
    quoted_line: Optional[str] = None
    http_status: Optional[int] = None
    field: Optional[str] = None

    def to_dict(self) -> Dict[str, Any]:
        return dataclasses.asdict(self)


@dataclasses.dataclass
class HttpResult:
    url: str
    status: Optional[int]
    content_type: str
    body_text: str
    error: Optional[str] = None


# =============================================================================
# NAC1 Pure Functions (exact match to numista_backend/catalog_nac1.py)
# =============================================================================


def compute_nac1_chk(payload: str) -> str:
    """Crockford-32 check character over the ASCII payload preceding the final '.CHK'."""
    h = 0
    for b in payload.encode("utf-8"):
        h = (h * 33 + b) % 37
    return CROCKFORD_32[h % 32]


def validate_nac1(nac_code: Any) -> Tuple[bool, Optional[str], Optional[Dict[str, str]]]:
    """
    Validate NAC1 syntax and Crockford-32 check character.
    Explicitly rejects leading/trailing whitespace or newlines (m1).
    Returns (is_valid, error_reason, parsed_groups).
    """
    if not isinstance(nac_code, str) or not nac_code.strip():
        return False, "nac_code is missing or not a non-empty string", None
    if nac_code != nac_code.strip() or "\n" in nac_code or "\r" in nac_code:
        return False, f"nac_code {nac_code!r} contains leading/trailing whitespace or newline", None
    match = NAC1_REGEX.fullmatch(nac_code)
    if not match:
        return False, f"nac_code '{nac_code}' fails NAC1 grammar regex", None
    payload = match.group("payload")
    chk = match.group("chk")
    expected = compute_nac1_chk(payload)
    if chk != expected:
        return (
            False,
            f"nac_code '{nac_code}' check-character mismatch: got '{chk}', expected '{expected}'",
            match.groupdict(),
        )
    return True, None, match.groupdict()


# =============================================================================
# Utility Helpers
# =============================================================================


BLOCKED_HOSTS: Set[str] = {
    "example.com",
    "www.example.com",
    "localhost",
    "metadata.google.internal",
    "metadata.goog",
    "metadata",
    "instance-data",
}

BLOCKED_HOST_SUFFIXES: Tuple[str, ...] = (
    ".local",
    ".localhost",
    ".internal",
    ".localdomain",
    ".home.arpa",
)


def _is_blocked_ip(ip_str: str) -> bool:
    try:
        ip = ipaddress.ip_address(ip_str.strip("[]"))
    except ValueError:
        return False
    return bool(
        ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_multicast
        or ip.is_reserved
        or ip.is_unspecified
    )


def is_blocked_network_host(host: str) -> bool:
    """Return True if host is localhost, cloud metadata, local/internal, or private/link-local IP (m9)."""
    h = (host or "").strip().lower().rstrip(".")
    if not h:
        return True
    if h in BLOCKED_HOSTS or any(h.endswith(suf) for suf in BLOCKED_HOST_SUFFIXES):
        return True
    if _is_blocked_ip(h):
        return True
    return False


def is_valid_http_url(url: Any) -> bool:
    if not isinstance(url, str):
        return False
    s = url.strip()
    if not s or any(ch.isspace() for ch in s):
        return False
    parsed = urllib.parse.urlparse(s)
    if parsed.scheme.lower() not in ("http", "https"):
        return False
    if not parsed.netloc or "." not in parsed.netloc:
        return False
    host = (parsed.hostname or "").lower()
    if is_blocked_network_host(host):
        return False
    return True


def url_host(url: str) -> str:
    try:
        return (urllib.parse.urlparse(url.strip()).hostname or "").lower()
    except Exception:
        return ""


def host_matches(host: str, suffixes: Sequence[str]) -> bool:
    h = host.lower().strip(".")
    for s in suffixes:
        s_clean = s.lower().strip(".")
        if h == s_clean or h.endswith("." + s_clean):
            return True
    return False


def normalize_text(text: str) -> str:
    """Normalize HTML/text for deterministic quoted-line comparison."""
    unescaped = html_lib.unescape(text)
    # Replace typographic dashes/quotes with ASCII equivalents
    replacements = {
        "\u2018": "'",
        "\u2019": "'",
        "\u201c": '"',
        "\u201d": '"',
        "\u2013": "-",
        "\u2014": "-",
        "\u00a0": " ",
    }
    for k, v in replacements.items():
        unescaped = unescaped.replace(k, v)
    return re.sub(r"\s+", " ", unescaped).strip().lower()


def html_to_plain_text(raw_html: str) -> str:
    """Strip <script>/<style> blocks and HTML tags deterministically."""
    cleaned = re.sub(r"(?is)<(?:script|style|noscript)\b[^>]*>.*?</(?:script|style|noscript)>", " ", raw_html)
    cleaned = re.sub(r"(?s)<[^>]+>", " ", cleaned)
    return normalize_text(cleaned)


def compute_file_hashes(path: Path) -> Tuple[str, str, int]:
    md5 = hashlib.md5()
    sha256 = hashlib.sha256()
    size = 0
    with path.open("rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            size += len(chunk)
            md5.update(chunk)
            sha256.update(chunk)
    return md5.hexdigest(), sha256.hexdigest(), size


def truncate_sample(val: Any, max_len: int = 120) -> str:
    s = repr(val) if not isinstance(val, str) else val
    s = s.replace("\n", "\\n").replace("\r", "\\r")
    if len(s) > max_len:
        return s[: max_len - 3] + "..."
    return s


def extract_row_class(row: Dict[str, Any], parsed_nac: Optional[Dict[str, str]]) -> Optional[str]:
    for key in ("class", "item_class", "kind", "asset_class", "entry_type"):
        val = row.get(key)
        if isinstance(val, str) and val.strip():
            norm = CLASS_NORMALIZATION.get(val.strip().lower())
            if norm:
                return norm
    if parsed_nac and parsed_nac.get("kind") in NAC1_KIND_TO_CLASS:
        return NAC1_KIND_TO_CLASS[parsed_nac["kind"]]
    return None


def extract_display_name(row: Dict[str, Any]) -> Tuple[Optional[str], Optional[str]]:
    for key in CORE_DISPLAY_NAME_KEYS:
        if key in row:
            val = row[key]
            if isinstance(val, str) and val.strip():
                return key, val
            return key, None
    return None, None


# =============================================================================
# HTTP Client with Per-Host Rate Limiting & Injectable Transport (for Unit Tests)
# =============================================================================


class SafeHttpClient:
    """Deterministic HTTP fetcher with timeout, max-bytes cap, caching, and per-host rate limit."""

    def __init__(
        self,
        timeout: float = 10.0,
        rate_limit_ms: int = 250,
        max_bytes: int = 2_000_000,
        user_agent: str = "NumistaAI-CatalogValidator/4.3 (+https://numista.ai)",
        transport: Optional[Callable[[str, str], HttpResult]] = None,
    ) -> None:
        self.timeout = timeout
        self.rate_limit_sec = max(0.0, rate_limit_ms / 1000.0)
        self.max_bytes = max_bytes
        self.user_agent = user_agent
        self._transport = transport
        self._last_host_ts: Dict[str, float] = {}
        self._page_cache: Dict[str, HttpResult] = {}
        self._image_cache: Dict[str, HttpResult] = {}

    def _throttle(self, url: str) -> None:
        if self._transport is not None or self.rate_limit_sec <= 0:
            return
        host = url_host(url)
        now = time.monotonic()
        last = self._last_host_ts.get(host)
        if last is not None:
            wait = self.rate_limit_sec - (now - last)
            if wait > 0:
                time.sleep(wait)
        self._last_host_ts[host] = time.monotonic()

    def _check_ssrf(self, url: str) -> Optional[str]:
        """Block private, loopback, link-local, and cloud-metadata addresses before live fetch (m9)."""
        host = url_host(url)
        if is_blocked_network_host(host):
            return f"Blocked private/internal/metadata host '{host}'"
        try:
            infos = socket.getaddrinfo(host, None)
            for info in infos:
                addr = info[4][0]
                if _is_blocked_ip(addr):
                    return f"Blocked resolved private/link-local IP '{addr}' for host '{host}'"
        except OSError:
            # Let the HTTP request handle DNS resolution failures cleanly
            pass
        return None

    def _do_request(self, url: str, method: str, extra_headers: Optional[Dict[str, str]] = None) -> HttpResult:
        if self._transport is not None:
            return self._transport(url, method)
        ssrf_err = self._check_ssrf(url)
        if ssrf_err:
            return HttpResult(url=url, status=None, content_type="", body_text="", error=ssrf_err)
        self._throttle(url)
        headers = {"User-Agent": self.user_agent}
        if extra_headers:
            headers.update(extra_headers)
        req = urllib.request.Request(url, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:
                final_url = resp.geturl()
                if final_url and final_url != url:
                    redir_err = self._check_ssrf(final_url)
                    if redir_err:
                        return HttpResult(
                            url=url, status=None, content_type="", body_text="", error=f"Redirect {redir_err}"
                        )
                status = getattr(resp, "status", None) or resp.getcode()
                ctype = (resp.headers.get("Content-Type") or "").split(";")[0].strip().lower()
                body = ""
                if method == "GET":
                    raw = resp.read(self.max_bytes)
                    body = raw.decode("utf-8", errors="replace")
                return HttpResult(url=url, status=status, content_type=ctype, body_text=body)
        except urllib.error.HTTPError as exc:
            ctype = (exc.headers.get("Content-Type") or "").split(";")[0].strip().lower() if exc.headers else ""
            return HttpResult(url=url, status=exc.code, content_type=ctype, body_text="", error=f"HTTP {exc.code}")
        except Exception as exc:
            return HttpResult(url=url, status=None, content_type="", body_text="", error=str(exc))

    def check_image(self, url: str) -> HttpResult:
        if url in self._image_cache:
            return self._image_cache[url]
        res = self._do_request(url, "HEAD")
        if res.status in (403, 405, 501) or (res.status == 200 and not res.content_type):
            res = self._do_request(url, "GET", extra_headers={"Range": "bytes=0-1023"})
        self._image_cache[url] = res
        return res

    def fetch_page(self, url: str) -> HttpResult:
        if url in self._page_cache:
            return self._page_cache[url]
        res = self._do_request(url, "GET")
        self._page_cache[url] = res
        return res


# =============================================================================
# Recursive Scanners (snake_case, secrets, forbidden price keys)
# =============================================================================


def check_recursive_keys_and_secrets(
    obj: Any,
    path: str,
    line_no: int,
    nac_code: Optional[str],
    check_price_keys: bool,
    findings: List[Finding],
) -> None:
    if isinstance(obj, dict):
        for k, v in obj.items():
            child_path = f"{path}.{k}" if path else str(k)
            if not isinstance(k, str) or not SNAKE_CASE_KEY_RE.match(k):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="NON_SNAKE_CASE_KEY",
                        message=f"Key '{k}' is not valid snake_case",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=child_path,
                    )
                )
            if check_price_keys and isinstance(k, str) and k.lower() in FORBIDDEN_PRICE_KEYS:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="FORBIDDEN_PRICE_FIELD",
                        message=f"Price/Greysheet key '{k}' is forbidden under PLAN.md §7 D8",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=child_path,
                    )
                )
            check_recursive_keys_and_secrets(v, child_path, line_no, nac_code, check_price_keys, findings)
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            check_recursive_keys_and_secrets(
                item, f"{path}[{idx}]", line_no, nac_code, check_price_keys, findings
            )
    elif isinstance(obj, str):
        for secret_name, pat in SECRET_PATTERNS:
            if pat.search(obj):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="SECRET_OR_TOKEN_DETECTED",
                        message=f"Prohibited secret/token pattern ({secret_name}) detected — never store credentials in catalog files",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=path,
                        sample_value="[REDACTED]",
                    )
                )
        # Never allow Greysheet URLs or GSIDs anywhere in shared catalog rows (§7 D8)
        if re.search(r"greysheet\.com", obj, re.IGNORECASE):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SOURCE",
                    code="BANNED_GREYSHEET_URL",
                    message="Greysheet URL is prohibited in any shared catalog file (§7 D8)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=path,
                )
            )
        if re.search(r"\bgsid\b(?:\s*[:=#_-]?\s*\d+)?", obj, re.IGNORECASE):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SOURCE",
                    code="BANNED_GSID_REFERENCE",
                    message="GSID reference is prohibited in any shared catalog file (§7 D8)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=path,
                )
            )


# =============================================================================
# Schema & Required Fields Validation
# =============================================================================


def validate_schema_and_nac1(
    row: Dict[str, Any],
    line_no: int,
    mode: str,
    findings: List[Finding],
) -> Tuple[Optional[str], Optional[str], Optional[Dict[str, str]]]:
    nac_code = row.get("nac_code")
    valid_nac, nac_err, parsed_nac = validate_nac1(nac_code)
    if not valid_nac:
        findings.append(
            Finding(
                severity="ERROR",
                category="NAC1",
                code="INVALID_NAC1",
                message=nac_err or "Invalid NAC1 code",
                line_no=line_no,
                nac_code=str(nac_code) if nac_code is not None else None,
                field="nac_code",
            )
        )

    # Validate any nac_aliases if present
    aliases = row.get("nac_aliases")
    if aliases is not None:
        if not isinstance(aliases, list):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="INVALID_NAC_ALIASES_TYPE",
                    message="nac_aliases must be a list of NAC1 strings",
                    line_no=line_no,
                    nac_code=str(nac_code) if nac_code else None,
                    field="nac_aliases",
                )
            )
        else:
            for idx, alias in enumerate(aliases):
                a_ok, a_err, _ = validate_nac1(alias)
                if not a_ok:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="NAC1",
                            code="INVALID_NAC1_ALIAS",
                            message=f"nac_aliases[{idx}]: {a_err}",
                            line_no=line_no,
                            nac_code=str(nac_code) if nac_code else None,
                            field=f"nac_aliases[{idx}]",
                        )
                    )

    row_class = extract_row_class(row, parsed_nac)
    if row_class is None:
        findings.append(
            Finding(
                severity="ERROR",
                category="SCHEMA",
                code="MISSING_OR_INVALID_CLASS",
                message="Row must declare a valid class/kind (coin/CN, banknote/BN, medal/MD)",
                line_no=line_no,
                nac_code=str(nac_code) if nac_code else None,
                field="class",
            )
        )
    elif parsed_nac is not None:
        expected_class = NAC1_KIND_TO_CLASS.get(parsed_nac["kind"])
        if expected_class and row_class != expected_class:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="NAC1",
                    code="NAC1_CLASS_MISMATCH",
                    message=f"Declared class '{row_class}' disagrees with NAC1 KIND '{parsed_nac['kind']}' (expected '{expected_class}')",
                    line_no=line_no,
                    nac_code=str(nac_code),
                    field="class",
                )
            )

    # Required fields per class (strict in batch mode; in master mode allow legacy placeholders to report cleanly)
    if mode == "batch":
        name_key, name_val = extract_display_name(row)
        if not name_val:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="MISSING_REQUIRED_FIELD",
                    message="Missing non-empty display name (display_name / title / name)",
                    line_no=line_no,
                    nac_code=str(nac_code) if nac_code else None,
                    field=name_key or "display_name",
                )
            )

        has_series = any(
            isinstance(row.get(k), str) and row[k].strip()
            for k in ("series", "medal_series", "note_type", "program")
        )
        if not has_series:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="MISSING_REQUIRED_FIELD",
                    message="Missing required 'series' field",
                    line_no=line_no,
                    nac_code=str(nac_code) if nac_code else None,
                    field="series",
                )
            )

        has_year = (
            isinstance(row.get("year"), int) and not isinstance(row.get("year"), bool)
        ) or any(
            isinstance(row.get(k), str) and row[k].strip()
            for k in ("year", "year_display", "series_year", "authorization_year")
        )
        if not has_year:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="MISSING_REQUIRED_FIELD",
                    message="Missing required 'year' (or year_display / series_year) field",
                    line_no=line_no,
                    nac_code=str(nac_code) if nac_code else None,
                    field="year",
                )
            )

        if row_class in ("coin", "banknote"):
            has_denom = any(
                isinstance(row.get(k), str) and row[k].strip()
                for k in ("denomination", "denomination_class")
            )
            if not has_denom:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="MISSING_REQUIRED_FIELD",
                        message=f"Missing required 'denomination' (or denomination_class) for {row_class}",
                        line_no=line_no,
                        nac_code=str(nac_code) if nac_code else None,
                        field="denomination",
                    )
                )

        if row_class == "coin":
            has_mint = any(
                (isinstance(row.get(k), str) and row[k].strip())
                for k in ("mint", "facility_code", "mint_mark")
            ) or (row.get("mint_mark_on_coin") is False and bool(row.get("facility_code")))
            if not has_mint:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="MISSING_REQUIRED_FIELD",
                        message="Missing required 'mint' (or facility_code) for coin",
                        line_no=line_no,
                        nac_code=str(nac_code) if nac_code else None,
                        field="mint",
                    )
                )

    return (str(nac_code) if isinstance(nac_code, str) else None), row_class, parsed_nac


# =============================================================================
# Primary Source & Prohibited Source Checks
# =============================================================================


def extract_source_entries(row: Dict[str, Any]) -> List[Tuple[str, Optional[str], str, Optional[str]]]:
    """
    Return list of (field_path, url, combined_text, declared_tier) from sources[] / primary_citations[].
    """
    entries: List[Tuple[str, Optional[str], str, Optional[str]]] = []

    raw_sources = row.get("sources")
    if isinstance(raw_sources, list):
        for idx, item in enumerate(raw_sources):
            fpath = f"sources[{idx}]"
            if isinstance(item, str):
                u = item.strip() if item.strip().startswith(("http://", "https://")) else None
                entries.append((fpath, u, item, None))
            elif isinstance(item, dict):
                u = None
                for uk in ("url", "source_url", "document_url", "primary_source_url", "link"):
                    if isinstance(item.get(uk), str) and item[uk].strip():
                        u = item[uk].strip()
                        break
                text_parts = [
                    str(item.get(k, ""))
                    for k in ("label", "name", "source_name", "title", "citation_text", "note", "quoted_line", "publisher")
                    if item.get(k)
                ]
                tier = str(item.get("tier")).strip().upper() if item.get("tier") else None
                entries.append((fpath, u, " ".join(text_parts), tier))

    raw_cites = row.get("primary_citations")
    if isinstance(raw_cites, list):
        for idx, item in enumerate(raw_cites):
            fpath = f"primary_citations[{idx}]"
            if isinstance(item, dict):
                u = item.get("document_url") or item.get("url") or item.get("source_url")
                u_str = u.strip() if isinstance(u, str) and u.strip() else None
                text_parts = [
                    str(item.get(k, ""))
                    for k in ("source_name", "citation_text", "label", "quoted_line")
                    if item.get(k)
                ]
                tier = str(item.get("tier")).strip().upper() if item.get("tier") else None
                entries.append((fpath, u_str, " ".join(text_parts), tier))

    return entries


def classify_source_tier(url: Optional[str], declared_tier: Optional[str]) -> str:
    if url and is_valid_http_url(url):
        h = url_host(url)
        if any(p.search(h) for p in BANNED_SOURCE_HOST_PATTERNS):
            return "BANNED"
        if host_matches(h, COLLECTOR_REF_HOSTS):
            return "COLLECTOR_REF"
        if host_matches(h, TIER_A_HOSTS):
            return "A"
        if host_matches(h, TIER_B_HOSTS) or h.endswith(".gov") or h.endswith(".edu"):
            return "B"
    if declared_tier:
        if declared_tier in ("A", "TIER_A", "TIER_A_GOV"):
            return "A"
        if declared_tier in ("B", "TIER_B", "TIER_B_ACADEMIC"):
            return "B"
    return "UNKNOWN"


def check_banned_source_text(text: str, url: Optional[str]) -> Optional[str]:
    if url:
        h = url_host(url)
        if any(p.search(h) for p in BANNED_SOURCE_HOST_PATTERNS):
            return f"Banned host '{h}'"
        for label, pat in BANNED_SOURCE_TEXT_PATTERNS:
            if pat.search(url):
                return f"Banned source token '{label}' in URL"
    if text:
        for label, pat in BANNED_SOURCE_TEXT_PATTERNS:
            if pat.search(text):
                return f"Banned source '{label}' in citation text"
        if BANNED_SOURCE_LABEL_CDN_RE.search(text):
            return "Banned source 'CDN' in citation text"
    return None


def validate_sources(
    row: Dict[str, Any],
    line_no: int,
    nac_code: Optional[str],
    mode: str,
    http_client: Optional[SafeHttpClient],
    findings: List[Finding],
    muse_exceptions: List[MuseException],
) -> List[str]:
    """Validate primary sources, URLs, banned sources, inline quoted lines, and mintage.source_url."""
    entries = extract_source_entries(row)
    valid_urls: List[str] = []
    has_tier_ab_url = False

    # Also inspect inline quoted_line values on sources[] / primary_citations[] dicts
    inline_quotes: List[Tuple[str, str, str]] = []
    for list_key in ("sources", "primary_citations"):
        raw_list = row.get(list_key)
        if isinstance(raw_list, list):
            for idx, item in enumerate(raw_list):
                if isinstance(item, dict):
                    q = str(item.get("quoted_line") or "").strip()
                    u = None
                    for uk in ("url", "source_url", "document_url", "primary_source_url", "link"):
                        if isinstance(item.get(uk), str) and item[uk].strip():
                            u = item[uk].strip()
                            break
                    if q and u and is_valid_http_url(u):
                        inline_quotes.append((f"{list_key}[{idx}].quoted_line", u, q))

    for fpath, url, text, declared_tier in entries:
        banned_reason = check_banned_source_text(text, url)
        if banned_reason:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SOURCE",
                    code="BANNED_PUBLIC_SOURCE",
                    message=f"{banned_reason} (Greysheet, Red Book, CDN, and GSID are leads only, never public sources)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                )
            )
            continue

        if url is not None:
            if not is_valid_http_url(url):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="INVALID_SOURCE_URL",
                        message=f"Malformed or non-http(s) source URL: '{truncate_sample(url, 80)}'",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fpath,
                    )
                )
                continue
            valid_urls.append(url)
            tier = classify_source_tier(url, declared_tier)
            if tier == "COLLECTOR_REF":
                findings.append(
                    Finding(
                        severity="WARNING",
                        category="SOURCE",
                        code="COLLECTOR_REFERENCE_ONLY",
                        message=f"URL '{url_host(url)}' is a collector reference only (not Tier A/B primary source)",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fpath,
                    )
                )
            elif tier in ("A", "B"):
                has_tier_ab_url = True

    if mode == "batch":
        if not valid_urls:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SOURCE",
                    code="MISSING_PRIMARY_SOURCE_URL",
                    message="Batch row requires at least one valid http(s):// primary source URL in sources[]",
                    line_no=line_no,
                    nac_code=nac_code,
                    field="sources",
                )
            )
        elif not has_tier_ab_url:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SOURCE",
                    code="NO_TIER_A_OR_B_PRIMARY_SOURCE",
                    message="At least one source URL must be a Tier A or Tier B primary source (collector references alone fail §6/§7)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field="sources",
                )
            )

    # Verify inline quoted_line against fetched page text when --check-network is enabled
    if http_client is not None:
        for qfield, qurl, qline in inline_quotes:
            if check_banned_source_text("", qurl):
                continue
            res = http_client.fetch_page(qurl)
            if res.status != 200:
                reason = f"Failed to fetch primary source URL (status={res.status}, error={res.error or 'none'})"
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="NETWORK",
                        code="SOURCE_HTTP_ERROR",
                        message=reason,
                        line_no=line_no,
                        nac_code=nac_code,
                        field=qfield,
                    )
                )
                muse_exceptions.append(
                    MuseException(
                        exception_type="SOURCE_HTTP_ERROR",
                        nac_code=nac_code,
                        line_no=line_no,
                        url=qurl,
                        reason=reason,
                        quoted_line=qline,
                        http_status=res.status,
                        field=qfield,
                    )
                )
            else:
                if normalize_text(qline) not in html_to_plain_text(res.body_text):
                    reason = "Inline quoted_line not found on fetched primary source page"
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="NETWORK",
                            code="QUOTED_LINE_NOT_FOUND",
                            message=f"{reason} ({truncate_sample(qline, 80)})",
                            line_no=line_no,
                            nac_code=nac_code,
                            field=qfield,
                            sample_value=truncate_sample(qline, 100),
                        )
                    )
                    muse_exceptions.append(
                        MuseException(
                            exception_type="QUOTED_LINE_MISMATCH",
                            nac_code=nac_code,
                            line_no=line_no,
                            url=qurl,
                            reason=reason,
                            quoted_line=qline,
                            http_status=res.status,
                            field=qfield,
                        )
                    )

    # Validate mintage.source_url if present (§7: US Mint / Treasury first; never Smithsonian mintage claims)
    mintage = row.get("mintage")
    if isinstance(mintage, dict):
        ms_url = mintage.get("source_url")
        if isinstance(ms_url, str) and ms_url.strip():
            if not is_valid_http_url(ms_url):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="INVALID_MINTAGE_SOURCE_URL",
                        message=f"Invalid mintage.source_url: '{truncate_sample(ms_url, 80)}'",
                        line_no=line_no,
                        nac_code=nac_code,
                        field="mintage.source_url",
                    )
                )
            else:
                banned_m = check_banned_source_text("", ms_url)
                if banned_m:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SOURCE",
                            code="BANNED_MINTAGE_SOURCE",
                            message=f"mintage.source_url uses banned source: {banned_m}",
                            line_no=line_no,
                            nac_code=nac_code,
                            field="mintage.source_url",
                        )
                    )
                h = url_host(ms_url)
                if host_matches(h, ("si.edu",)):
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SOURCE",
                            code="SMITHSONIAN_MINTAGE_FORBIDDEN",
                            message="PLAN.md §7 forbids copying Smithsonian mintage claims into the catalog (US Mint / Treasury first)",
                            line_no=line_no,
                            nac_code=nac_code,
                            field="mintage.source_url",
                        )
                    )

    return valid_urls


# =============================================================================
# Image Checks (§2b & §4 W4)
# =============================================================================


def _extract_image_dict_url(img: Any) -> Optional[str]:
    if isinstance(img, str):
        return img.strip() or None
    if isinstance(img, dict):
        for k in ("url", "image_url", "media_url", "gcs_url", "href"):
            val = img.get(k)
            if isinstance(val, str) and val.strip():
                return val.strip()
    return None


def _is_ai_image(img: Any, field_name: str, row: Dict[str, Any]) -> bool:
    if field_name.startswith("ai_replica_images"):
        return True
    if isinstance(img, dict):
        if img.get("is_ai") is True:
            return True
        if str(img.get("image_type") or "").strip().upper() == "G":
            return True
        if str(img.get("source_type") or "").strip().lower() in ("ai", "ai_render", "ai_generated"):
            return True
        lic = str(img.get("license") or img.get("licence") or "").upper()
        if "AI_" in lic or lic in ("AI", "AI_GENERATED", "AI_RENDER"):
            return True
    url = _extract_image_dict_url(img) or ""
    if re.search(r"ai_generated|ai_replica|imagen\d", url, re.IGNORECASE):
        return True
    if field_name == "primary_image":
        status = str(row.get("image_status") or "").strip().upper()
        if status in ("AI_PRIMARY", "AI_FALLBACK", "AI_RENDER", "AI_GENERATED"):
            return True
    return False


def _validate_single_image_license(
    img: Any,
    url: str,
    field_path: str,
    is_primary: bool,
    is_ai: bool,
    row: Dict[str, Any],
    line_no: int,
    nac_code: Optional[str],
    findings: List[Finding],
) -> bool:
    """
    Validate licence whitelist for a published image.
    Returns True if licence is whitelist-compliant (or valid AI image).
    """
    img_dict = img if isinstance(img, dict) else {}
    lic_raw = (
        img_dict.get("license")
        or img_dict.get("licence")
        or (row.get("image_license") or row.get("image_license_type") if is_primary else None)
    )
    lic = str(lic_raw).strip() if lic_raw is not None else ""
    lic_upper = lic.upper()

    credit = str(
        img_dict.get("credit")
        or img_dict.get("attribution")
        or (row.get("image_source_credit") if is_primary else "")
        or ""
    ).strip()
    author = str(img_dict.get("author") or img_dict.get("creator") or "").strip()
    source_url = str(
        img_dict.get("source_url")
        or img_dict.get("matched_source_url")
        or img_dict.get("usmint_product_url")
        or img_dict.get("license_url")
        or ""
    ).strip()

    # Check PII in public credit (§2b & catalog_models.py §2.3.3)
    if credit:
        for pii_pat in CREDIT_PII_PATTERNS:
            if pii_pat.search(credit):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="IMAGE",
                        code="IMAGE_CREDIT_CONTAINS_PII",
                        message="Public image credit must not contain user emails, uids, or personal account handles",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=f"{field_path}.credit",
                    )
                )
                break

    # AI image validation (§4 W4)
    if is_ai:
        label_candidates = [
            str(img_dict.get(k) or "").strip()
            for k in ("ai_label", "label", "caption", "disclaimer", "credit")
        ]
        if not any(AI_REQUIRED_LABEL in c for c in label_candidates):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="AI_IMAGE_MISSING_EXACT_LABEL",
                    message=f'AI image must carry exact label: "{AI_REQUIRED_LABEL}"',
                    line_no=line_no,
                    nac_code=nac_code,
                    field=field_path,
                )
            )
            return False
        return True

    # Non-AI real image must pass strict whitelist
    if not lic or BANNED_LICENSES_RE.search(lic_upper):
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="IMAGE_LICENSE_NOT_WHITELISTED",
                message=f"Image licence '{lic or 'MISSING'}' is not on the PLAN.md §4 W4 whitelist (restricted/UNKNOWN images are AI reference input only)",
                line_no=line_no,
                nac_code=nac_code,
                field=f"{field_path}.license",
            )
        )
        return False

    if lic_upper in DIRECT_WHITELIST_LICENSES:
        return True

    if lic_upper in USMINT_LICENSES:
        matched_usmint = any(
            is_valid_http_url(u) and host_matches(url_host(u), ("usmint.gov",))
            for u in (source_url, url)
            if u
        )
        if not matched_usmint:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="USMINT_LICENSE_UNMATCHED",
                    message="USMINT licence requires a matched usmint.gov product/image URL (§4 W4)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=field_path,
                )
            )
            return False
        if credit and re.search(r"\bcourtesy\b", credit, re.IGNORECASE):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="USMINT_FORBIDDEN_COURTESY_CREDIT",
                    message='US Mint credit must never say "courtesy" or imply Mint approval (§4 W4)',
                    line_no=line_no,
                    nac_code=nac_code,
                    field=f"{field_path}.credit",
                )
            )
            return False
        return True

    if lic_upper in OWNER_LICENSES:
        combined_owner = f"{url} {source_url} {img_dict.get('origin', '')}".lower()
        if any(marker in combined_owner for marker in APP_STOCK_COPY_MARKERS):
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="OWNER_LICENSE_ON_APP_STOCK_COPY",
                    message="App-populated stock copies (gcs_reference/gcs_usmint_official/wikimedia/imagen3) cannot use OWNER_ERIC_SEAMAN (§4 W4)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=field_path,
                )
            )
            return False
        return True

    if CC_BY_LICENSES_RE.match(lic):
        has_attr = bool(credit or author) and bool(source_url)
        if not has_attr:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="CC_BY_MISSING_ATTRIBUTION",
                    message=f"Licence '{lic}' requires attribution metadata (credit/author AND source_url) (§4 W4)",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=field_path,
                )
            )
            return False
        return True

    if lic_upper in MUSEUM_BARE_LICENSES:
        # Allowed ONLY when an explicit whitelist licence is also stated on the object
        stated_sub = str(img_dict.get("whitelist_license") or img_dict.get("underlying_license") or "").strip()
        if stated_sub and (
            stated_sub.upper() in DIRECT_WHITELIST_LICENSES or CC_BY_LICENSES_RE.match(stated_sub)
        ):
            if CC_BY_LICENSES_RE.match(stated_sub) and not (bool(credit or author) and bool(source_url)):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="IMAGE",
                        code="CC_BY_MISSING_ATTRIBUTION",
                        message=f"Museum image with '{stated_sub}' requires attribution metadata (credit/author AND source_url)",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=field_path,
                    )
                )
                return False
            return True
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="MUSEUM_MISSING_WHITELIST_LICENSE",
                message=f"ANS/museum licence '{lic}' is allowed only when the object page states a whitelist licence (CC0, PDM, Public domain, NoC-US, or CC BY w/ attribution)",
                line_no=line_no,
                nac_code=nac_code,
                field=f"{field_path}.license",
            )
        )
        return False

    findings.append(
        Finding(
            severity="ERROR",
            category="IMAGE",
            code="IMAGE_LICENSE_NOT_WHITELISTED",
            message=f"Unrecognized image licence '{lic}' is not on the PLAN.md §4 W4 whitelist",
            line_no=line_no,
            nac_code=nac_code,
            field=f"{field_path}.license",
        )
    )
    return False


def validate_images(
    row: Dict[str, Any],
    line_no: int,
    nac_code: Optional[str],
    mode: str,
    http_client: Optional[SafeHttpClient],
    findings: List[Finding],
    muse_exceptions: List[MuseException],
) -> None:
    published_entries: List[Tuple[str, Any, str, bool, bool]] = []  # (field, img, url, is_primary, is_ai)

    # Collect published images
    for fname in ("primary_image", "secondary_image"):
        val = row.get(fname)
        if val is not None:
            url = _extract_image_dict_url(val)
            if url:
                is_primary = fname == "primary_image"
                is_ai = _is_ai_image(val, fname, row)
                published_entries.append((fname, val, url, is_primary, is_ai))
            elif isinstance(val, dict) and val:
                # Non-empty dict without URL (e.g., local-file-only path)
                if mode == "batch" and fname == "primary_image":
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="IMAGE",
                            code="IMAGE_MISSING_URL",
                            message="primary_image object has no http(s) URL",
                            line_no=line_no,
                            nac_code=nac_code,
                            field=fname,
                        )
                    )

    for fname in ("additional_images", "extra_images", "ai_replica_images"):
        val = row.get(fname)
        if isinstance(val, list):
            for idx, item in enumerate(val):
                url = _extract_image_dict_url(item)
                if url:
                    fp = f"{fname}[{idx}]"
                    is_ai = _is_ai_image(item, fp, row)
                    published_entries.append((fp, item, url, False, is_ai))

    # Also support CatalogItem obverse_image_url / reverse_image_url
    for fname in ("obverse_image_url", "reverse_image_url"):
        val = row.get(fname)
        if isinstance(val, str) and val.strip():
            is_primary = fname == "obverse_image_url" and row.get("primary_image") is None
            is_ai = _is_ai_image(val, fname, row)
            published_entries.append((fname, val, val.strip(), is_primary, is_ai))

    # Validate each published image URL, licence, and (optionally) HTTP 200 + image/* MIME
    primary_is_ai = False
    has_valid_real_photo = False

    for fp, img, url, is_primary, is_ai in published_entries:
        if not is_valid_http_url(url):
            if mode == "batch":
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="IMAGE",
                        code="INVALID_IMAGE_URL",
                        message=f"Published image URL must be a valid http(s):// URL (local paths forbidden): '{truncate_sample(url, 80)}'",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fp,
                    )
                )
            elif is_primary:
                findings.append(
                    Finding(
                        severity="WARNING",
                        category="IMAGE",
                        code="LEGACY_LOCAL_IMAGE_PATH",
                        message=f"Non-http(s) primary_image path in master (unusable legacy path): '{truncate_sample(url, 80)}'",
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fp,
                    )
                )
            continue

        lic_ok = _validate_single_image_license(
            img=img,
            url=url,
            field_path=fp,
            is_primary=is_primary,
            is_ai=is_ai,
            row=row,
            line_no=line_no,
            nac_code=nac_code,
            findings=findings,
        )
        if is_primary and is_ai:
            primary_is_ai = True
        if not is_ai and lic_ok:
            has_valid_real_photo = True

        # Network HTTP 200 + image/* MIME check
        if http_client is not None:
            res = http_client.check_image(url)
            if res.status not in (200, 206):
                msg = f"Image URL failed HTTP 200 check: status={res.status} error={res.error or 'none'}"
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="NETWORK",
                        code="IMAGE_HTTP_NOT_200",
                        message=msg,
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fp,
                    )
                )
                muse_exceptions.append(
                    MuseException(
                        exception_type="IMAGE_HTTP_ERROR",
                        nac_code=nac_code,
                        line_no=line_no,
                        url=url,
                        reason=msg,
                        http_status=res.status,
                        field=fp,
                    )
                )
            elif not res.content_type.startswith("image/"):
                msg = f"Image URL returned non-image MIME type '{res.content_type or 'MISSING'}' (expected image/*)"
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="NETWORK",
                        code="IMAGE_NON_IMAGE_MIME",
                        message=msg,
                        line_no=line_no,
                        nac_code=nac_code,
                        field=fp,
                    )
                )
                muse_exceptions.append(
                    MuseException(
                        exception_type="IMAGE_HTTP_ERROR",
                        nac_code=nac_code,
                        line_no=line_no,
                        url=url,
                        reason=msg,
                        http_status=res.status,
                        field=fp,
                    )
                )

    # Check non-AI real photo candidates that are whitelisted if primary_image is AI
    if primary_is_ai and not has_valid_real_photo:
        candidates = row.get("image_candidates")
        if isinstance(candidates, list):
            for cand in candidates:
                if isinstance(cand, dict) and cand.get("reference_only") is not True:
                    c_url = _extract_image_dict_url(cand)
                    c_lic = str(cand.get("license") or cand.get("licence") or "").strip().upper()
                    if (
                        c_url
                        and is_valid_http_url(c_url)
                        and not _is_ai_image(cand, "image_candidates", row)
                        and (c_lic in DIRECT_WHITELIST_LICENSES or c_lic in OWNER_LICENSES)
                    ):
                        has_valid_real_photo = True
                        break

    # Rule: AI image NEVER primary_image when a usable real photo exists (§4 W4)
    if primary_is_ai and has_valid_real_photo:
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="AI_PRIMARY_WHEN_REAL_PHOTO_EXISTS",
                message="AI image must never be primary_image when a usable whitelist-compliant real photo exists (§4 W4)",
                line_no=line_no,
                nac_code=nac_code,
                field="primary_image",
            )
        )

    # Unique-side & both-sides rules (§4 W4 & §3 step 3 -> Muse exception list)
    prim = row.get("primary_image")
    sec = row.get("secondary_image")
    prim_url = _extract_image_dict_url(prim)
    sec_url = _extract_image_dict_url(sec)

    if isinstance(prim, dict):
        unique_side = prim.get("unique_side")
        side_str = str(prim.get("side") or "").strip().lower()
        if unique_side is False:
            msg = "primary_image.unique_side is false — violates unique-side rule (§4 W4)"
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="IMAGE_SIDE_RULE_VIOLATION",
                    message=msg,
                    line_no=line_no,
                    nac_code=nac_code,
                    field="primary_image.unique_side",
                )
            )
            muse_exceptions.append(
                MuseException(
                    exception_type="IMAGE_SIDE_RULE",
                    nac_code=nac_code,
                    line_no=line_no,
                    url=prim_url,
                    reason=msg,
                    field="primary_image.unique_side",
                )
            )
        if side_str in ("shared_series", "generic", "non_unique"):
            msg = f"primary_image.side='{side_str}' — primary image must never be a shared series side (§4 W4)"
            findings.append(
                Finding(
                    severity="ERROR",
                    category="IMAGE",
                    code="IMAGE_SHARED_SERIES_PRIMARY",
                    message=msg,
                    line_no=line_no,
                    nac_code=nac_code,
                    field="primary_image.side",
                )
            )
            muse_exceptions.append(
                MuseException(
                    exception_type="IMAGE_SIDE_RULE",
                    nac_code=nac_code,
                    line_no=line_no,
                    url=prim_url,
                    reason=msg,
                    field="primary_image.side",
                )
            )

    if row.get("image_side_ok") is False or row.get("unique_side_ok") is False:
        msg = "Row-level image_side_ok/unique_side_ok is false — breaks unique-side rule"
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="IMAGE_SIDE_RULE_VIOLATION",
                message=msg,
                line_no=line_no,
                nac_code=nac_code,
                field="image_side_ok",
            )
        )
        muse_exceptions.append(
            MuseException(
                exception_type="IMAGE_SIDE_RULE",
                nac_code=nac_code,
                line_no=line_no,
                url=prim_url,
                reason=msg,
                field="image_side_ok",
            )
        )

    if prim_url and sec_url and prim_url == sec_url:
        msg = "primary_image and secondary_image share the identical URL (both-sides rule)"
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="DUPLICATE_OBVERSE_REVERSE_URL",
                message=msg,
                line_no=line_no,
                nac_code=nac_code,
                field="secondary_image",
            )
        )
        muse_exceptions.append(
            MuseException(
                exception_type="IMAGE_SIDE_RULE",
                nac_code=nac_code,
                line_no=line_no,
                url=sec_url,
                reason=msg,
                field="secondary_image",
            )
        )

    if row.get("year_and_mint_opposite_sides") is True and prim_url and not sec_url:
        msg = "year_and_mint_opposite_sides is true but secondary_image is missing (both-sides rule §4 W4)"
        findings.append(
            Finding(
                severity="ERROR",
                category="IMAGE",
                code="BOTH_SIDES_REQUIRED",
                message=msg,
                line_no=line_no,
                nac_code=nac_code,
                field="secondary_image",
            )
        )
        muse_exceptions.append(
            MuseException(
                exception_type="IMAGE_SIDE_RULE",
                nac_code=nac_code,
                line_no=line_no,
                url=prim_url,
                reason=msg,
                field="secondary_image",
            )
        )


# =============================================================================
# All-Rows Display Scan (Rule P10 — 100% of rows)
# =============================================================================


def _is_denied_display_key(key: str) -> bool:
    """True if key is explicitly on the technical/non-display deny-list (M1)."""
    if key in NON_DISPLAY_KEYS:
        return True
    if any(key.endswith(suf) for suf in NON_DISPLAY_KEY_SUFFIXES):
        return True
    return False


def _is_short_label_key(key: str) -> bool:
    """True for short human-facing label keys where bare true/false words and snake_case tokens are strictly checked."""
    if key in SHORT_DISPLAY_LABEL_KEYS:
        return True
    if any(key.endswith(suf) for suf in ("_display", "_label", "_title", "_caption")):
        return True
    return False


def _is_display_numeric_key(key: str) -> bool:
    """True when even a raw JSON int/float leaf in this key is expected to be comma-formatted display text."""
    if key in DISPLAY_NUMERIC_KEYS:
        return True
    if any(key.endswith(suf) for suf in DISPLAY_SUFFIXES):
        return True
    return False


def _collect_display_fields(
    row: Dict[str, Any],
) -> List[Tuple[str, str, Any, bool]]:
    """
    M1: Recursively collect (field_path, leaf_key, value, is_short_label) for EVERY
    leaf in the row by default, skipping ONLY the explicit non-display subtrees and
    technical deny-list keys (URLs, nac_*, enums, IDs, licences, status fields, dates,
    structural boolean flags).
    """
    collected: List[Tuple[str, str, Any, bool]] = []

    def walk(obj: Any, prefix: str, current_key: str) -> None:
        if isinstance(obj, dict):
            # Skip reference-only image candidate entries (unpublished AI reference inputs)
            if current_key == "image_candidates" and obj.get("reference_only") is True:
                return
            for k, v in obj.items():
                if not isinstance(k, str):
                    continue
                if k in NON_DISPLAY_SUBTREES:
                    continue
                if _is_denied_display_key(k):
                    continue
                fpath = f"{prefix}.{k}" if prefix else k
                if isinstance(v, (dict, list)):
                    walk(v, fpath, k)
                else:
                    # Skip raw numeric measurement values (year: 1881, weight_grams: 8.1, official: 12760000)
                    # while STILL scanning strings or booleans stored under those keys!
                    if (
                        k in RAW_NUMERIC_DATA_KEYS
                        and isinstance(v, (int, float))
                        and not isinstance(v, bool)
                    ):
                        continue
                    collected.append((fpath, k, v, _is_short_label_key(k)))
        elif isinstance(obj, list):
            for idx, item in enumerate(obj):
                fpath = f"{prefix}[{idx}]"
                if isinstance(item, (dict, list)):
                    walk(item, fpath, current_key)
                else:
                    collected.append((fpath, current_key, item, _is_short_label_key(current_key)))

    walk(row, "", "")
    return collected


def find_numbers_missing_commas(text: str) -> List[str]:
    """
    Detect 4+ digit integers/floats missing commas (and misplaced commas like 1,2345 — m8)
    in display text, properly excluding:
      - URLs
      - 4-digit years 1600-2099
      - ISO & slash dates
      - Small decimals < 1000 (e.g., 0.9999, 26.5) while still catching >= 1000 floats like 400000.0
      - Denominations ($1000, $5000, 1000 Dollars, etc.)
      - Non-numeric/catalog/statute identifiers (W-6640, VAM-1001, #1234, 2017A, etc.)
    """
    cleaned = URL_STRIP_RE.sub(" ", text)
    cleaned = ISO_DATE_RE.sub(" ", cleaned)
    cleaned = SLASH_DATE_RE.sub(" ", cleaned)
    cleaned = SMALL_DECIMAL_NUM_RE.sub(" ", cleaned)
    cleaned = DENOM_PREFIX_RE.sub(" ", cleaned)
    cleaned = DENOM_SUFFIX_RE.sub(" ", cleaned)
    cleaned = CATALOG_REF_RE.sub(" ", cleaned)

    flagged: List[str] = []
    for m in MISPLACED_COMMA_RE.finditer(cleaned):
        flagged.append(m.group(1))
    # Remove misplaced-comma matches before scanning plain unformatted runs
    cleaned_no_misplaced = MISPLACED_COMMA_RE.sub(" ", cleaned)
    for m in UNFORMATTED_INT_OR_FLOAT_RE.finditer(cleaned_no_misplaced):
        token = m.group(1)
        int_part = token.split(".", 1)[0]
        # Skip leading-zero codes like 0001
        if int_part.startswith("0"):
            continue
        val = int(int_part)
        # Exclude plain 4-digit years 1600-2099 (floats like 1900.0 are NOT years)
        if "." not in token and len(int_part) == 4 and 1600 <= val <= 2099:
            continue
        flagged.append(token)
    return flagged


def scan_row_p10_display(
    row: Dict[str, Any],
    line_no: int,
    nac_code: Optional[str],
    findings: List[Finding],
    p10_counts: Counter,
) -> None:
    """Run all 4 P10 All-Rows Display Scan checks on 100% of rows and all non-denied leaves (M1)."""
    # P10-3 (missing core display name)
    name_key, name_val = extract_display_name(row)
    if not name_val:
        p10_counts["missing_or_null_display"] += 1
        findings.append(
            Finding(
                severity="ERROR",
                category="P10_DISPLAY",
                code="P10_MISSING_OR_NULL_DISPLAY",
                message="Core display name (display_name / title / name) is missing, null, or blank",
                line_no=line_no,
                nac_code=nac_code,
                field=name_key or "display_name",
                sample_value=truncate_sample(row.get(name_key) if name_key else None),
            )
        )

    for fpath, leaf_key, val, is_short_label in _collect_display_fields(row):
        # Optional fields explicitly stored as JSON null (None in Python) are skipped
        # except core display name which is already handled above.
        if val is None:
            continue

        # P10-1: Raw JSON boolean in any non-denied display field
        if isinstance(val, bool):
            p10_counts["raw_boolean_in_display"] += 1
            findings.append(
                Finding(
                    severity="ERROR",
                    category="P10_DISPLAY",
                    code="P10_RAW_BOOLEAN_IN_DISPLAY",
                    message=f"Raw boolean ({val}) found in display field '{fpath}'",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                    sample_value=str(val),
                )
            )
            continue

        # P10-4 (and m8): Raw JSON int or float >= 1000 in a display field (e.g. 400000 or 400000.0)
        if isinstance(val, (int, float)) and not isinstance(val, bool):
            if _is_display_numeric_key(leaf_key) or fpath.startswith("figures."):
                int_val = int(val)
                is_plain_year = isinstance(val, int) and 1600 <= val <= 2099 and len(str(val)) == 4
                if abs(val) >= 1000 and not is_plain_year:
                    p10_counts["number_missing_commas"] += 1
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="P10_DISPLAY",
                            code="P10_NUMBER_MISSING_COMMAS",
                            message=f"Unformatted number '{val}' in display field '{fpath}' is missing commas",
                            line_no=line_no,
                            nac_code=nac_code,
                            field=fpath,
                            sample_value=str(val),
                        )
                    )
            continue

        if not isinstance(val, str):
            continue

        stripped = val.strip()
        if not stripped:
            continue

        no_url = URL_STRIP_RE.sub(" ", stripped)

        # P10-1: Stringified raw boolean in display field
        bool_hit = False
        if BOOL_EXACT_RE.match(stripped):
            bool_hit = True
        elif is_short_label and BOOL_SHORT_LABEL_RE.search(no_url):
            bool_hit = True
        elif not is_short_label and BOOL_PROSE_INTERP_RE.search(no_url):
            bool_hit = True

        if bool_hit:
            p10_counts["raw_boolean_in_display"] += 1
            findings.append(
                Finding(
                    severity="ERROR",
                    category="P10_DISPLAY",
                    code="P10_RAW_BOOLEAN_IN_DISPLAY",
                    message=f"Raw boolean text found in display field '{fpath}'",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                    sample_value=truncate_sample(stripped),
                )
            )

        # P10-2: Internal IDs in human-facing display labels and fields
        id_hits: List[str] = []
        if NAC1_IN_LABEL_RE.search(no_url):
            id_hits.append("NAC1.*")
        if UUID_RE.search(no_url):
            id_hits.append("UUID")
        if REF_PREFIX_RE.search(no_url):
            id_hits.append("ref_*")
        if DOC_ID_TOKEN_RE.search(no_url):
            id_hits.append("doc_id/SLOT")
        if is_short_label:
            if SNAKE_TOKEN_IN_LABEL_RE.search(no_url):
                id_hits.append("snake_case")
            if UPPER_ENUM_IN_LABEL_RE.search(no_url):
                id_hits.append("ENUM_TOKEN")

        if id_hits:
            p10_counts["internal_id_in_label"] += 1
            findings.append(
                Finding(
                    severity="ERROR",
                    category="P10_DISPLAY",
                    code="P10_INTERNAL_ID_IN_LABEL",
                    message=f"Internal identifier ({', '.join(id_hits)}) leaked into display field '{fpath}'",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                    sample_value=truncate_sample(stripped),
                )
            )

        # P10-3: Literal "null" / "None" / "NaN" in display field
        null_hit = False
        if NULL_EXACT_RE.match(stripped):
            null_hit = True
        elif NULL_OR_NAN_RE.search(no_url):
            null_hit = True
        elif NONE_CASE_SENSITIVE_RE.search(no_url):
            null_hit = True

        if null_hit:
            p10_counts["missing_or_null_display"] += 1
            findings.append(
                Finding(
                    severity="ERROR",
                    category="P10_DISPLAY",
                    code="P10_MISSING_OR_NULL_DISPLAY",
                    message=f'Literal "null" / "None" / "NaN" text found in display field \'{fpath}\'',
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                    sample_value=truncate_sample(stripped),
                )
            )

        # P10-4: 4+ digit numbers missing commas (plus m8 floats >= 1000 & misplaced commas)
        bad_nums = find_numbers_missing_commas(stripped)
        if bad_nums:
            p10_counts["number_missing_commas"] += 1
            findings.append(
                Finding(
                    severity="ERROR",
                    category="P10_DISPLAY",
                    code="P10_NUMBER_MISSING_COMMAS",
                    message=f"Unformatted number(s) missing/misplaced commas ({', '.join(bad_nums)}) in display field '{fpath}'",
                    line_no=line_no,
                    nac_code=nac_code,
                    field=fpath,
                    sample_value=truncate_sample(stripped),
                )
            )


# =============================================================================
# Quoted-Line & Sources CSV Validation (§2a & §3 step 3)
# =============================================================================


REQUIRED_SOURCES_CSV_COLUMNS = (
    "candidate",
    "fact",
    "value",
    "primary_source_url",
    "quoted_line",
    "tier",
)


def validate_sources_csv(
    csv_path: Path,
    batch_rows: List[Tuple[int, Dict[str, Any]]],
    http_client: Optional[SafeHttpClient],
    findings: List[Finding],
    muse_exceptions: List[MuseException],
) -> Dict[str, Any]:
    """
    Validate finder sources CSV (columns: candidate, fact, value, primary_source_url, quoted_line, tier)
    and, when http_client is provided (--check-network), verify HTTP 200 and exact quoted_line presence
    on the fetched page, emitting MuseException records on any mismatch or fetch failure.
    """
    stats = {
        "csv_rows_checked": 0,
        "network_quotes_checked": 0,
        "network_quotes_matched": 0,
        "network_quotes_failed": 0,
    }
    if not csv_path.exists():
        findings.append(
            Finding(
                severity="ERROR",
                category="SOURCE",
                code="SOURCES_CSV_NOT_FOUND",
                message=f"Sources CSV not found: {csv_path}",
            )
        )
        return stats

    # Index batch rows by nac_code and normalized display name for cross-linking
    batch_urls_by_key: Dict[str, Set[str]] = {}
    for _, row in batch_rows:
        urls = {u for _, u, _, _ in extract_source_entries(row) if u}
        nac = row.get("nac_code")
        if isinstance(nac, str) and nac:
            batch_urls_by_key.setdefault(nac.strip().lower(), set()).update(urls)
        _, dname = extract_display_name(row)
        if dname:
            batch_urls_by_key.setdefault(normalize_text(dname), set()).update(urls)

    with csv_path.open("r", encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        fieldnames = [c.strip() for c in (reader.fieldnames or [])]
        missing_cols = [c for c in REQUIRED_SOURCES_CSV_COLUMNS if c not in fieldnames]
        if missing_cols:
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="SOURCES_CSV_MISSING_COLUMNS",
                    message=f"Sources CSV missing required columns: {', '.join(missing_cols)}",
                    field=str(csv_path.name),
                )
            )
            return stats

        for idx, rec in enumerate(reader, start=2):
            stats["csv_rows_checked"] += 1
            cand = (rec.get("candidate") or "").strip()
            nac_col = (rec.get("nac_code") or "").strip() or None
            url = (rec.get("primary_source_url") or "").strip()
            quoted = (rec.get("quoted_line") or "").strip()
            tier = (rec.get("tier") or "").strip().upper()
            row_id = nac_col or cand or f"csv_row_{idx}"

            if not is_valid_http_url(url):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="SOURCES_CSV_INVALID_URL",
                        message=f"Sources CSV row {idx} has invalid primary_source_url: '{truncate_sample(url, 80)}'",
                        line_no=idx,
                        nac_code=row_id,
                        field="primary_source_url",
                    )
                )
                continue

            banned = check_banned_source_text(f"{cand} {quoted}", url)
            if banned:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="BANNED_PUBLIC_SOURCE",
                        message=f"Sources CSV row {idx}: {banned}",
                        line_no=idx,
                        nac_code=row_id,
                        field="primary_source_url",
                    )
                )
                continue

            for secret_name, pat in SECRET_PATTERNS:
                if pat.search(url) or pat.search(quoted):
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SOURCE",
                            code="SECRET_OR_TOKEN_DETECTED",
                            message=f"Sources CSV row {idx} contains prohibited secret ({secret_name})",
                            line_no=idx,
                            nac_code=row_id,
                            field="primary_source_url",
                        )
                    )

            if not quoted:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="SOURCES_CSV_EMPTY_QUOTE",
                        message=f"Sources CSV row {idx} has empty quoted_line",
                        line_no=idx,
                        nac_code=row_id,
                        field="quoted_line",
                    )
                )
                continue

            if tier not in ("A", "B", "TIER_A", "TIER_B", "TIER_A_GOV", "TIER_B_ACADEMIC"):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SOURCE",
                        code="SOURCES_CSV_INVALID_TIER",
                        message=f"Sources CSV row {idx} tier '{tier}' must be A or B",
                        line_no=idx,
                        nac_code=row_id,
                        field="tier",
                    )
                )

            # Check if candidate maps to a batch row whose sources[] omits this URL
            lookup_keys = [k for k in ((nac_col or "").lower(), normalize_text(cand)) if k]
            matched_batch_urls: Optional[Set[str]] = None
            for lk in lookup_keys:
                if lk in batch_urls_by_key:
                    matched_batch_urls = batch_urls_by_key[lk]
                    break
            if matched_batch_urls is not None and url not in matched_batch_urls:
                findings.append(
                    Finding(
                        severity="WARNING",
                        category="SOURCE",
                        code="SOURCES_CSV_URL_NOT_IN_BATCH_ROW",
                        message=f"Sources CSV row {idx} URL not present in matching batch row's sources[]",
                        line_no=idx,
                        nac_code=row_id,
                        field="primary_source_url",
                    )
                )

            # Live quoted-line match when --check-network is enabled
            if http_client is not None:
                stats["network_quotes_checked"] += 1
                res = http_client.fetch_page(url)
                if res.status != 200:
                    stats["network_quotes_failed"] += 1
                    reason = f"Failed to fetch primary source URL (status={res.status}, error={res.error or 'none'})"
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="NETWORK",
                            code="SOURCE_HTTP_ERROR",
                            message=f"Sources CSV row {idx}: {reason}",
                            line_no=idx,
                            nac_code=row_id,
                            field="primary_source_url",
                        )
                    )
                    muse_exceptions.append(
                        MuseException(
                            exception_type="SOURCE_HTTP_ERROR",
                            nac_code=row_id,
                            line_no=idx,
                            url=url,
                            reason=reason,
                            quoted_line=quoted,
                            http_status=res.status,
                            field="primary_source_url",
                        )
                    )
                else:
                    page_plain = html_to_plain_text(res.body_text)
                    norm_quote = normalize_text(quoted)
                    if norm_quote and norm_quote in page_plain:
                        stats["network_quotes_matched"] += 1
                    else:
                        stats["network_quotes_failed"] += 1
                        reason = "Quoted line not found on fetched primary source page"
                        findings.append(
                            Finding(
                                severity="ERROR",
                                category="NETWORK",
                                code="QUOTED_LINE_NOT_FOUND",
                                message=f"Sources CSV row {idx}: {reason} ({truncate_sample(quoted, 80)})",
                                line_no=idx,
                                nac_code=row_id,
                                field="quoted_line",
                                sample_value=truncate_sample(quoted, 100),
                            )
                        )
                        muse_exceptions.append(
                            MuseException(
                                exception_type="QUOTED_LINE_MISMATCH",
                                nac_code=row_id,
                                line_no=idx,
                                url=url,
                                reason=reason,
                                quoted_line=quoted,
                                http_status=res.status,
                                field="quoted_line",
                            )
                        )

    return stats


# =============================================================================
# C3 Varieties & Errors Counts (CR_INPUT_v4_3_20261123.md §C3 & §E)
# =============================================================================


def compute_c3_counts(
    rows: List[Tuple[int, Dict[str, Any]]],
    error_leads_path: Optional[Path] = None,
) -> Dict[str, Any]:
    generic_category_rows = 0
    generic_err_nac_rows = 0
    rows_with_nonempty_varieties = 0
    variety_subentries_total = 0
    variety_subentries_objects = 0
    variety_subentries_strings = 0
    variety_held_from_live = 0
    variety_status_counts: Counter = Counter()
    named_keyword_rows = 0
    keyword_breakdown: Counter = Counter()

    master_nacs: Set[str] = set()
    master_names_norm: Set[str] = set()

    for _, row in rows:
        nac = row.get("nac_code")
        if isinstance(nac, str) and nac.strip():
            master_nacs.add(nac.strip())
        _, dname = extract_display_name(row)
        if dname:
            master_names_norm.add(normalize_text(dname))

        if row.get("catalog_section") == "mint_error_categories":
            generic_category_rows += 1
            if isinstance(nac, str) and ".ERR." in nac:
                generic_err_nac_rows += 1

        varieties = row.get("varieties")
        if isinstance(varieties, list) and len(varieties) > 0:
            rows_with_nonempty_varieties += 1
            variety_subentries_total += len(varieties)
            for sub in varieties:
                if isinstance(sub, dict):
                    variety_subentries_objects += 1
                    st = sub.get("status")
                    variety_status_counts[str(st) if st else "(none)"] += 1
                    if sub.get("visibility") == "internal" and sub.get("held_from_live") is True:
                        variety_held_from_live += 1
                elif isinstance(sub, str):
                    variety_subentries_strings += 1

        if dname:
            matched_kw = None
            for kw_name, kw_pat in C3_NAME_KEYWORDS:
                if kw_pat.search(dname):
                    matched_kw = kw_name
                    break
            if matched_kw:
                named_keyword_rows += 1
                keyword_breakdown[matched_kw] += 1

    result: Dict[str, Any] = {
        "generic_category_rows": generic_category_rows,
        "generic_err_nac_rows": generic_err_nac_rows,
        "rows_with_nonempty_varieties": rows_with_nonempty_varieties,
        "variety_subentries_total": variety_subentries_total,
        "variety_subentries_objects": variety_subentries_objects,
        "variety_subentries_strings": variety_subentries_strings,
        "variety_held_from_live": variety_held_from_live,
        "variety_status_counts": dict(sorted(variety_status_counts.items())),
        "named_error_or_variety_rows": named_keyword_rows,
        "named_keyword_breakdown": dict(sorted(keyword_breakdown.items())),
    }

    if error_leads_path is not None and error_leads_path.exists():
        total_leads = 0
        matched_leads = 0
        with error_leads_path.open("r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if not s:
                    continue
                try:
                    lead = json.loads(s)
                except json.JSONDecodeError:
                    continue
                total_leads += 1
                lead_nac = str(lead.get("nac_code") or "").strip()
                lead_name = str(
                    lead.get("display_name") or lead.get("name") or lead.get("title") or ""
                ).strip()
                if (lead_nac and lead_nac in master_nacs) or (
                    lead_name and normalize_text(lead_name) in master_names_norm
                ):
                    matched_leads += 1
        result["error_leads_rematch"] = {
            "leads_file": error_leads_path.name,
            "total_leads": total_leads,
            "represented_in_master": matched_leads,
            "remaining_leads": total_leads - matched_leads,
        }

    return result


# =============================================================================
# Core Validation Pipeline
# =============================================================================


def load_jsonl_rows(
    path: Path, findings: List[Finding]
) -> List[Tuple[int, Dict[str, Any]]]:
    rows: List[Tuple[int, Dict[str, Any]]] = []
    with path.open("r", encoding="utf-8") as f:
        for line_no, raw_line in enumerate(f, start=1):
            stripped = raw_line.strip()
            if not stripped:
                continue
            try:
                parsed = json.loads(stripped)
            except json.JSONDecodeError as exc:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="INVALID_JSONL_LINE",
                        message=f"Malformed JSON on line {line_no}: {exc}",
                        line_no=line_no,
                    )
                )
                continue
            if not isinstance(parsed, dict):
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="JSONL_LINE_NOT_OBJECT",
                        message=f"Line {line_no} must be a JSON object, got {type(parsed).__name__}",
                        line_no=line_no,
                    )
                )
                continue
            rows.append((line_no, parsed))
    return rows


def load_master_index(
    master_path: Path, findings: Optional[List[Finding]] = None
) -> Tuple[Set[str], Set[str], int]:
    """
    Return (master_nac_codes, master_identity_keys, valid_row_count) from an existing master JSONL.
    Flags corrupt / non-object lines as CORRUPT_MASTER_LINE errors (m2).
    """
    nacs: Set[str] = set()
    identities: Set[str] = set()
    valid_rows = 0
    with master_path.open("r", encoding="utf-8") as f:
        for line_no, line in enumerate(f, start=1):
            s = line.strip()
            if not s:
                continue
            try:
                row = json.loads(s)
            except json.JSONDecodeError as exc:
                if findings is not None:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SCHEMA",
                            code="CORRUPT_MASTER_LINE",
                            message=f"Corrupt JSON on master line {line_no}: {exc}",
                            line_no=line_no,
                            field=master_path.name,
                        )
                    )
                continue
            if not isinstance(row, dict):
                if findings is not None:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SCHEMA",
                            code="CORRUPT_MASTER_LINE",
                            message=f"Master line {line_no} must be a JSON object, got {type(row).__name__}",
                            line_no=line_no,
                            field=master_path.name,
                        )
                    )
                continue
            valid_rows += 1
            nac = row.get("nac_code")
            if isinstance(nac, str) and nac.strip():
                nacs.add(nac.strip())
            aliases = row.get("nac_aliases")
            if isinstance(aliases, list):
                for a in aliases:
                    if isinstance(a, str) and a.strip():
                        nacs.add(a.strip())
            id_key = _semantic_identity_key(row)
            if id_key:
                identities.add(id_key)
    return nacs, identities, valid_rows


def _semantic_identity_key(row: Dict[str, Any]) -> Optional[str]:
    _, dname = extract_display_name(row)
    if not dname:
        return None
    cls = extract_row_class(row, None) or ""
    year = str(row.get("year") or row.get("year_display") or "").strip().lower()
    mint = str(row.get("mint") or row.get("facility_code") or "").strip().lower()
    var = str(row.get("variety") or "").strip().lower()
    return f"{cls}|{normalize_text(dname)}|{year}|{mint}|{var}"


def validate_catalog(
    input_path: Path,
    mode: str = "batch",
    batch_type: str = "new",
    master_path: Optional[Path] = None,
    sources_csv_path: Optional[Path] = None,
    error_leads_path: Optional[Path] = None,
    check_network: bool = False,
    include_c3_counts: bool = False,
    max_batch_rows: int = 250,
    batch_id: Optional[str] = None,
    date_stamp: Optional[str] = None,
    fixed_timestamp: Optional[str] = None,
    http_client: Optional[SafeHttpClient] = None,
    http_timeout: float = 10.0,
    rate_limit_ms: int = 250,
) -> Dict[str, Any]:
    """Run full deterministic catalog validation and return structured report dict."""
    findings: List[Finding] = []
    muse_exceptions: List[MuseException] = []
    p10_counts: Counter = Counter(
        {
            "raw_boolean_in_display": 0,
            "internal_id_in_label": 0,
            "missing_or_null_display": 0,
            "number_missing_commas": 0,
        }
    )
    class_counts: Counter = Counter()

    md5_hex, sha256_hex, file_bytes = compute_file_hashes(input_path)
    rows = load_jsonl_rows(input_path, findings)

    # M3: Fail closed on empty or whitespace-only input (0 parsed rows)
    if len(rows) == 0:
        findings.append(
            Finding(
                severity="ERROR",
                category="SCHEMA",
                code="EMPTY_INPUT",
                message="Input JSONL contains 0 valid rows (empty or blank-lines-only input fails closed)",
                field=input_path.name,
            )
        )

    # Batch size guard (PLAN.md §3 step 1: "Batches are at most 250 rows")
    if mode == "batch" and max_batch_rows > 0 and len(rows) > max_batch_rows:
        findings.append(
            Finding(
                severity="ERROR",
                category="SCHEMA",
                code="BATCH_EXCEEDS_MAX_ROWS",
                message=f"Batch contains {len(rows)} rows, exceeding PLAN.md §3 maximum of {max_batch_rows} rows",
            )
        )

    master_nacs: Set[str] = set()
    master_identities: Set[str] = set()
    master_valid_rows = 0
    if master_path is not None:
        if not master_path.exists():
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="MASTER_FILE_NOT_FOUND",
                    message=f"Master JSONL not found: {master_path}",
                )
            )
        else:
            master_nacs, master_identities, master_valid_rows = load_master_index(master_path, findings)
            if master_valid_rows == 0:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="SCHEMA",
                        code="EMPTY_MASTER_FILE",
                        message=f"Master JSONL contains 0 valid rows: {master_path}",
                        field=master_path.name,
                    )
                )
    elif mode == "batch":
        if batch_type == "patch":
            findings.append(
                Finding(
                    severity="ERROR",
                    category="SCHEMA",
                    code="PATCH_REQUIRES_MASTER",
                    message="Batch mode --batch-type patch requires --master <path> to verify patch targets",
                )
            )
        else:
            findings.append(
                Finding(
                    severity="WARNING",
                    category="DUPLICATE",
                    code="MASTER_NOT_PROVIDED",
                    message="No --master file provided; cross-master duplicate check was skipped (m3)",
                )
            )

    active_http: Optional[SafeHttpClient] = None
    if check_network:
        active_http = http_client or SafeHttpClient(
            timeout=http_timeout,
            rate_limit_ms=rate_limit_ms,
        )

    seen_nacs: Dict[str, int] = {}
    seen_aliases: Dict[str, int] = {}
    seen_identities: Dict[str, int] = {}

    for line_no, row in rows:
        nac_code, row_class, _ = validate_schema_and_nac1(row, line_no, mode, findings)
        class_counts[row_class or "unknown"] += 1

        # Recursive snake_case + secrets + forbidden price keys (price keys strict in batch mode)
        check_recursive_keys_and_secrets(
            row,
            path="",
            line_no=line_no,
            nac_code=nac_code,
            check_price_keys=(mode == "batch"),
            findings=findings,
        )

        # Duplicate detection (intra-batch and cross-master)
        if nac_code:
            if nac_code in seen_nacs:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="DUPLICATE",
                        code="DUPLICATE_NAC_CODE_IN_FILE",
                        message=f"Duplicate nac_code '{nac_code}' (first seen on line {seen_nacs[nac_code]})",
                        line_no=line_no,
                        nac_code=nac_code,
                        field="nac_code",
                    )
                )
            else:
                seen_nacs[nac_code] = line_no

            if nac_code in seen_aliases:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="DUPLICATE",
                        code="DUPLICATE_NAC_ALIAS_COLLISION",
                        message=f"nac_code '{nac_code}' collides with nac_aliases from line {seen_aliases[nac_code]}",
                        line_no=line_no,
                        nac_code=nac_code,
                        field="nac_code",
                    )
                )

            if master_path is not None and master_nacs:
                if batch_type == "new" and nac_code in master_nacs:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="DUPLICATE",
                            code="DUPLICATE_NAC_CODE_IN_MASTER",
                            message=f"nac_code '{nac_code}' already exists in master JSONL",
                            line_no=line_no,
                            nac_code=nac_code,
                            field="nac_code",
                        )
                    )
                elif batch_type == "patch" and nac_code not in master_nacs:
                    findings.append(
                        Finding(
                            severity="ERROR",
                            category="SCHEMA",
                            code="PATCH_TARGET_NOT_IN_MASTER",
                            message=f"Patch row nac_code '{nac_code}' does not exist in master JSONL",
                            line_no=line_no,
                            nac_code=nac_code,
                            field="nac_code",
                        )
                    )

        aliases = row.get("nac_aliases")
        if isinstance(aliases, list):
            for a in aliases:
                if isinstance(a, str) and a.strip():
                    if a in seen_nacs or a in seen_aliases:
                        findings.append(
                            Finding(
                                severity="ERROR",
                                category="DUPLICATE",
                                code="DUPLICATE_NAC_ALIAS_COLLISION",
                                message=f"Alias '{a}' already used in batch",
                                line_no=line_no,
                                nac_code=nac_code,
                                field="nac_aliases",
                            )
                        )
                    else:
                        seen_aliases[a] = line_no

        id_key = _semantic_identity_key(row)
        if id_key and mode == "batch":
            if id_key in seen_identities:
                findings.append(
                    Finding(
                        severity="ERROR",
                        category="DUPLICATE",
                        code="DUPLICATE_IDENTITY_IN_BATCH",
                        message=f"Duplicate catalog identity '{id_key}' (first seen on line {seen_identities[id_key]})",
                        line_no=line_no,
                        nac_code=nac_code,
                    )
                )
            else:
                seen_identities[id_key] = line_no
            if batch_type == "new" and master_identities and id_key in master_identities:
                findings.append(
                    Finding(
                        severity="WARNING",
                        category="DUPLICATE",
                        code="POSSIBLE_IDENTITY_DUPLICATE_IN_MASTER",
                        message=f"Row matches an existing semantic identity in master: '{id_key}'",
                        line_no=line_no,
                        nac_code=nac_code,
                    )
                )

        # Primary source & prohibited source checks
        validate_sources(row, line_no, nac_code, mode, active_http, findings, muse_exceptions)

        # Image checks (licence whitelist, AI label, AI-vs-real rule, unique-side, optional HTTP 200 + MIME)
        validate_images(row, line_no, nac_code, mode, active_http, findings, muse_exceptions)

        # P10 All-Rows Display Scan (ALWAYS runs on 100% of rows in every mode)
        scan_row_p10_display(row, line_no, nac_code, findings, p10_counts)

    # Sources CSV + quoted-line check
    csv_stats: Optional[Dict[str, Any]] = None
    if sources_csv_path is not None:
        csv_stats = validate_sources_csv(
            sources_csv_path, rows, active_http, findings, muse_exceptions
        )

    # C3 Varieties & Errors counts (always in master mode, optional in batch mode)
    c3_counts: Optional[Dict[str, Any]] = None
    if mode == "master" or include_c3_counts or error_leads_path is not None:
        c3_counts = compute_c3_counts(rows, error_leads_path=error_leads_path)

    error_count = sum(1 for f in findings if f.severity == "ERROR")
    warning_count = sum(1 for f in findings if f.severity == "WARNING")
    p10_total = sum(p10_counts.values())

    # M3: 0 rows cannot PASS P10 or overall validation.
    # M2: Offline runs NEVER emit verdict="PASS" or ready_list_eligible=True.
    p10_verdict = "PASS" if (len(rows) > 0 and p10_total == 0) else "FAIL"
    if len(rows) == 0 or error_count > 0 or p10_total > 0:
        overall_verdict = "FAIL"
        ready_list_eligible = False
    elif not check_network:
        overall_verdict = "PASS_OFFLINE_ONLY"
        ready_list_eligible = False
    else:
        overall_verdict = "PASS"
        ready_list_eligible = (mode == "batch")

    category_error_counts = Counter(f.category for f in findings if f.severity == "ERROR")
    code_counts = Counter(f.code for f in findings)

    now_utc = fixed_timestamp or dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    stamp = date_stamp or dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d")

    script_sha256 = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()

    return {
        "validator_version": VALIDATOR_VERSION,
        "validator_sha256": script_sha256,
        "validator_sha8": script_sha256[:8],
        "timestamp_utc": now_utc,
        "date_stamp": stamp,
        "mode": mode,
        "batch_type": batch_type,
        "batch_id": batch_id or input_path.stem,
        "network_checks": "enabled" if check_network else "disabled (offline)",
        "input_file": {
            "name": input_path.name,
            "path": str(input_path),
            "bytes": file_bytes,
            "md5": md5_hex,
            "md5_short": md5_hex[:8],
            "sha256": sha256_hex,
            "sha8": sha256_hex[:8],
            "rows_scanned": len(rows),
            "class_counts": dict(sorted(class_counts.items())),
        },
        "verdict": overall_verdict,
        "ready_list_eligible": ready_list_eligible,
        "summary": {
            "rows_scanned": len(rows),
            "error_count": error_count,
            "warning_count": warning_count,
            "errors_by_category": dict(sorted(category_error_counts.items())),
            "findings_by_code": dict(sorted(code_counts.items())),
        },
        "p10_display_scan": {
            "coverage": "100%",
            "rows_scanned": len(rows),
            "verdict": p10_verdict,
            "total_findings": p10_total,
            "counts": {
                "raw_boolean_in_display": p10_counts["raw_boolean_in_display"],
                "internal_id_in_label": p10_counts["internal_id_in_label"],
                "missing_or_null_display": p10_counts["missing_or_null_display"],
                "number_missing_commas": p10_counts["number_missing_commas"],
            },
        },
        "sources_csv_stats": csv_stats,
        "c3_varieties_and_errors": c3_counts,
        "muse_exception_count": len(muse_exceptions),
        "muse_exceptions": [e.to_dict() for e in muse_exceptions],
        "findings": [f.to_dict() for f in findings],
    }


# =============================================================================
# Markdown Report & CR_WRITTEN_<YYYYMMDD>.md Formatting
# =============================================================================


def format_cr_written_block(report: Dict[str, Any]) -> str:
    """Format the whole-master summary block ready to paste into CR_WRITTEN_<YYYYMMDD>.md (CR_INPUT §E)."""
    inp = report["input_file"]
    p10 = report["p10_display_scan"]
    c = p10["counts"]
    lines = [
        f"## Whole-Master P10 Display Scan & Audit Summary (`CR_WRITTEN_{report['date_stamp']}`)",
        "",
        f"- **Master File:** `{inp['name']}` ({inp['bytes']:,} B)",
        f"- **MD5:** `{inp['md5']}` (`{inp['md5_short']}`)",
        f"- **SHA-256:** `{inp['sha256']}` (`{inp['sha8']}`)",
        f"- **Validator Script SHA8:** `{report['validator_sha8']}` (v`{report['validator_version']}`, network: `{report['network_checks']}`)",
        f"- **Rows Scanned (100%):** **{inp['rows_scanned']:,}** "
        f"(Coins: {inp['class_counts'].get('coin', 0):,}, "
        f"Notes: {inp['class_counts'].get('banknote', 0):,}, "
        f"Medals: {inp['class_counts'].get('medal', 0):,})",
        f"- **P10 Display Scan Verdict:** **{p10['verdict']}** (Total P10 findings: **{p10['total_findings']:,}**)",
        f"- **Overall Write Verdict:** **{report['verdict']}** (Errors: {report['summary']['error_count']:,}, Warnings: {report['summary']['warning_count']:,})",
        "",
        "| P10 Display Check (100% of Rows) | Findings |",
        "|---|---:|",
        f"| Raw booleans in display fields (`true`/`false`/`True`/`False`) | {c['raw_boolean_in_display']:,} |",
        f"| Internal IDs in human-facing labels (`NAC1.`, UUID, `ref_*`, `doc_id`, `snake_case`) | {c['internal_id_in_label']:,} |",
        f"| Missing or literal `\"null\"` / `\"None\"` / `\"NaN\"` in display fields | {c['missing_or_null_display']:,} |",
        f"| 4+ digit numbers missing commas in display fields | {c['number_missing_commas']:,} |",
        f"| **Total P10 Display Findings** | **{p10['total_findings']:,}** |",
    ]

    c3 = report.get("c3_varieties_and_errors")
    if c3:
        lines.extend(
            [
                "",
                "### C3 Varieties & Errors Recount (`CR_INPUT` §C3 / §E)",
                "",
                "| C3 Metric | Count |",
                "|---|---:|",
                f"| Generic category rows (`catalog_section = mint_error_categories`) | {c3['generic_category_rows']:,} |",
                f"| Generic category rows with `.ERR.` NAC code | {c3['generic_err_nac_rows']:,} |",
                f"| Rows with nonempty `varieties[]` list | {c3['rows_with_nonempty_varieties']:,} |",
                f"| Total `varieties[]` sub-entries (objects / strings) | {c3['variety_subentries_total']:,} ({c3['variety_subentries_objects']:,} / {c3['variety_subentries_strings']:,}) |",
                f"| `varieties[]` sub-entries held from live (`visibility=internal` + `held_from_live=true`) | {c3['variety_held_from_live']:,} |",
                f"| Named rows with error/variety keyword in display name | {c3['named_error_or_variety_rows']:,} |",
            ]
        )
        rematch = c3.get("error_leads_rematch")
        if rematch:
            lines.append(
                f"| 155-lead named-row rematch (`{rematch['leads_file']}`): represented / remaining | "
                f"{rematch['represented_in_master']:,} / {rematch['remaining_leads']:,} (of {rematch['total_leads']:,}) |"
            )

    return "\n".join(lines) + "\n"


def format_markdown_report(report: Dict[str, Any], max_listed_findings: int = 100) -> str:
    inp = report["input_file"]
    p10 = report["p10_display_scan"]
    summ = report["summary"]

    ready_str = (
        "YES"
        if report["ready_list_eligible"]
        else ("NO — OFFLINE: network checks skipped" if report["verdict"] == "PASS_OFFLINE_ONLY" else "NO")
    )
    lines = [
        f"# Catalog Validation Report — `{report['batch_id']}`",
        "",
        f"- **Verdict:** **{report['verdict']}** (Ready-List Eligible: **{ready_str}**)",
        f"- **Mode:** `{report['mode']}` (`batch_type={report['batch_type']}`) | **Network Checks:** `{report['network_checks']}`",
        f"- **Timestamp (UTC):** `{report['timestamp_utc']}`",
        f"- **Input File:** `{inp['name']}` | **Rows Scanned:** **{inp['rows_scanned']:,}** | **MD5:** `{inp['md5']}` | **SHA8:** `{inp['sha8']}`",
        f"- **Validator:** v`{report['validator_version']}` (SHA8 `{report['validator_sha8']}`)",
        "",
        "## Summary",
        "",
        "| Metric | Count |",
        "|---|---:|",
        f"| Rows scanned (100%) | {summ['rows_scanned']:,} |",
        f"| Blocking errors | {summ['error_count']:,} |",
        f"| Warnings | {summ['warning_count']:,} |",
        f"| P10 display findings (verdict: **{p10['verdict']}**) | {p10['total_findings']:,} |",
        f"| Muse exceptions | {report['muse_exception_count']:,} |",
        "",
    ]

    lines.append(format_cr_written_block(report).rstrip("\n"))
    lines.append("")

    if report["muse_exceptions"]:
        lines.extend(
            [
                "## Muse Exception Report (§3 Step 3)",
                "",
                "| # | Type | NAC / Candidate | Line | Field | HTTP | Reason | URL |",
                "|---:|---|---|---:|---|---:|---|---|",
            ]
        )
        for idx, ex in enumerate(report["muse_exceptions"][:max_listed_findings], start=1):
            lines.append(
                f"| {idx} | `{ex['exception_type']}` | `{ex['nac_code'] or '-'}` | "
                f"{ex['line_no'] or '-'} | `{ex['field'] or '-'}` | "
                f"{ex['http_status'] if ex['http_status'] is not None else '-'} | "
                f"{ex['reason'].replace('|', '/')} | {ex['url'] or '-'} |"
            )
        lines.append("")

    if report["findings"]:
        lines.extend(
            [
                f"## Findings (showing up to {max_listed_findings} of {len(report['findings'])})",
                "",
                "| # | Severity | Category | Code | Line | NAC Code | Field | Message |",
                "|---:|---|---|---|---:|---|---|---|",
            ]
        )
        for idx, f in enumerate(report["findings"][:max_listed_findings], start=1):
            lines.append(
                f"| {idx} | **{f['severity']}** | `{f['category']}` | `{f['code']}` | "
                f"{f['line_no'] or '-'} | `{f['nac_code'] or '-'}` | `{f['field'] or '-'}` | "
                f"{f['message'].replace('|', '/')} |"
            )
        lines.append("")
    else:
        lines.extend(["## Findings", "", "Zero findings. All checks passed on 100% of rows.", ""])

    return "\n".join(lines)


# =============================================================================
# CLI Entrypoint
# =============================================================================


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Deterministic TRK-002 Catalog Validator & 100%-Row P10 All-Rows Display Scanner "
            "(PLAN.md v4.3 §2a / §2b / §3 / §4 W4 / §6 / §7)."
        )
    )
    parser.add_argument(
        "input",
        help="Path to input catalog JSONL file (batch JSONL or master JSONL).",
    )
    parser.add_argument(
        "--mode",
        choices=("batch", "master"),
        default="batch",
        help="Validation mode: 'batch' (pre-ready-list gate) or 'master' (CR post-write whole-master scan).",
    )
    parser.add_argument(
        "--batch-type",
        choices=("new", "patch"),
        default="new",
        help="In batch mode: 'new' rejects NAC1 codes already in --master; 'patch' requires them to exist in --master.",
    )
    parser.add_argument(
        "--master",
        type=Path,
        default=None,
        help="Optional existing master JSONL for cross-master duplicate / patch-target validation.",
    )
    parser.add_argument(
        "--sources-csv",
        type=Path,
        default=None,
        help="Optional finder sources CSV (candidate,fact,value,primary_source_url,quoted_line,tier).",
    )
    parser.add_argument(
        "--error-leads",
        type=Path,
        default=None,
        help="Optional ERROR_LEADS_PUBLIC_20261117.jsonl path for C3 155-lead named-row rematch.",
    )
    parser.add_argument(
        "--c3-counts",
        action="store_true",
        help="Include C3 varieties-and-errors counts (always enabled in --mode master).",
    )

    net_group = parser.add_mutually_exclusive_group()
    net_group.add_argument(
        "--offline",
        action="store_true",
        help="Run offline schema, NAC1, licence, banned-source, and P10 display checks only (default).",
    )
    net_group.add_argument(
        "--check-network",
        action="store_true",
        help="Enable live HTTP 200 + image/* MIME checks and quoted-line page fetch verification.",
    )

    parser.add_argument(
        "--http-timeout",
        type=float,
        default=10.0,
        help="Per-request HTTP timeout in seconds (default: 10.0).",
    )
    parser.add_argument(
        "--rate-limit-ms",
        type=int,
        default=250,
        help="Minimum delay in milliseconds between requests to the same host (default: 250).",
    )
    parser.add_argument(
        "--max-batch-rows",
        type=int,
        default=250,
        help="Maximum rows allowed in batch mode per PLAN.md §3 step 1 (default: 250; 0 disables).",
    )
    parser.add_argument(
        "--batch-id",
        type=str,
        default=None,
        help="Optional batch identifier label for report headers.",
    )
    parser.add_argument(
        "--date",
        type=str,
        default=None,
        help="Optional YYYYMMDD stamp for CR_WRITTEN_<YYYYMMDD> block.",
    )
    parser.add_argument(
        "--fixed-timestamp",
        type=str,
        default=None,
        help="Optional fixed ISO-8601 UTC timestamp for byte-identical deterministic reports (m5).",
    )
    parser.add_argument(
        "--json-out",
        type=Path,
        default=None,
        help="Write full structured JSON report (UTF-8 LF).",
    )
    parser.add_argument(
        "--md-out",
        type=Path,
        default=None,
        help="Write Markdown validation report + CR_WRITTEN summary block (UTF-8 LF).",
    )
    parser.add_argument(
        "--muse-exceptions-out",
        type=Path,
        default=None,
        help="Optional path to write standalone structured JSON Muse exception report.",
    )
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    input_path = Path(args.input)
    if not input_path.exists() or not input_path.is_file():
        print(f"ERROR: Input file not found: {input_path}", file=sys.stderr)
        return 2

    # m4: Refuse overwriting any input/master/csv/leads file with an output path
    protected_inputs: Set[Path] = {input_path.resolve()}
    for maybe_in in (args.master, args.sources_csv, args.error_leads):
        if maybe_in is not None:
            protected_inputs.add(maybe_in.resolve())
    for out_flag, maybe_out in (
        ("--json-out", args.json_out),
        ("--md-out", args.md_out),
        ("--muse-exceptions-out", args.muse_exceptions_out),
    ):
        if maybe_out is not None and maybe_out.resolve() in protected_inputs:
            print(
                f"ERROR: Refusing to overwrite input/reference file via {out_flag}: {maybe_out}",
                file=sys.stderr,
            )
            return 2

    report = validate_catalog(
        input_path=input_path,
        mode=args.mode,
        batch_type=args.batch_type,
        master_path=args.master,
        sources_csv_path=args.sources_csv,
        error_leads_path=args.error_leads,
        check_network=bool(args.check_network),
        include_c3_counts=bool(args.c3_counts),
        max_batch_rows=args.max_batch_rows,
        batch_id=args.batch_id,
        date_stamp=args.date,
        fixed_timestamp=args.fixed_timestamp,
        http_timeout=args.http_timeout,
        rate_limit_ms=args.rate_limit_ms,
    )

    if args.json_out is not None:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(
            json.dumps(report, indent=2, sort_keys=False) + "\n",
            encoding="utf-8",
            newline="\n",
        )

    md_text = format_markdown_report(report)
    if args.md_out is not None:
        args.md_out.parent.mkdir(parents=True, exist_ok=True)
        args.md_out.write_text(md_text, encoding="utf-8", newline="\n")

    if args.muse_exceptions_out is not None:
        args.muse_exceptions_out.parent.mkdir(parents=True, exist_ok=True)
        muse_payload = {
            "batch_id": report["batch_id"],
            "input_file": report["input_file"]["name"],
            "input_md5": report["input_file"]["md5"],
            "timestamp_utc": report["timestamp_utc"],
            "exception_count": report["muse_exception_count"],
            "exceptions": report["muse_exceptions"],
        }
        args.muse_exceptions_out.write_text(
            json.dumps(muse_payload, indent=2) + "\n",
            encoding="utf-8",
            newline="\n",
        )

    # Concise deterministic stdout summary (M2: never print [PASS] offline)
    p10 = report["p10_display_scan"]
    offline_note = " OFFLINE: not ready-list eligible |" if report["verdict"] == "PASS_OFFLINE_ONLY" else ""
    print(
        f"[{report['verdict']}]{offline_note} mode={report['mode']} network={report['network_checks']} "
        f"ready_list_eligible={str(report['ready_list_eligible']).lower()} "
        f"rows={report['summary']['rows_scanned']} "
        f"errors={report['summary']['error_count']} warnings={report['summary']['warning_count']} "
        f"p10={p10['verdict']}({p10['total_findings']}) muse_exceptions={report['muse_exception_count']}"
    )
    return 0 if report["verdict"] in ("PASS", "PASS_OFFLINE_ONLY") else 1


if __name__ == "__main__":
    sys.exit(main())
