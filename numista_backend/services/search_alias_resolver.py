"""
search_alias_resolver.py
------------------------
Single shared collector-alias and search_aliases resolver for Numista.AI
(Coin Nicknames System-Wide Plan v1.1, Phase 1).

Enforces all 8 mandatory rules:
  Rule 1: Single shared source (collector_search_aliases.json + item search_aliases).
  Rule 2: Denomination + series matching together.
  Rule 3: Clarifying choices for ambiguous nicknames (never a silent guess).
  Rule 4: Official title / name / series rank strictly above alias-only matches;
          deduplicate by nac_code.
  Rule 5: search_aliases are search-only and never rendered as official display text.
  Rule 6: Strictly separate from nac_aliases (zero redirects / zero NAC mutations).
  Rule 7: Morgan names official series alongside nickname (plus Morgan assistant vs dollar).
  Rule 8: Read-only runtime consumption; governance stays with Catalog Research + Morgan/SAG.
"""

from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass, field
from typing import Any, Dict, Iterable, List, Optional, Sequence, Set, Tuple

_REGISTRY_PATH = os.path.join(
    os.path.dirname(os.path.dirname(__file__)),
    "data",
    "collector_search_aliases.json",
)

_REGISTRY_CACHE: Optional[Dict[str, Any]] = None
_ALIAS_INDEX_CACHE: Optional[Dict[str, List[Dict[str, Any]]]] = None
_SHORT_TOKENS_CACHE: Set[str] = set()

# Regex helpers
_NON_ALNUM_KEEP_DOLLAR_RE = re.compile(r"[^a-z0-9$¢₵\s]+")
_WHITESPACE_RE = re.compile(r"\s+")
_WORD_BOUNDARY_TEMPLATE = r"(?<![a-z0-9]){tok}(?![a-z0-9])"


def normalize_alias_query(text: Optional[str]) -> str:
    """
    Canonical Section 5 normalization:
    lowercase, trim, collapse whitespace, strip hyphens/apostrophes/punctuation
    so 'turban-head' == 'Turban Head' and 'Susan B. Anthony' == 'susan b anthony'.
    """
    if not text:
        return ""
    s = str(text).strip().lower()
    # Treat hyphens, slashes, apostrophes, periods as word separators / stripped
    s = s.replace("'", "").replace("\u2019", "")
    s = s.replace("-", " ").replace("/", " ").replace(".", " ")
    s = _NON_ALNUM_KEEP_DOLLAR_RE.sub(" ", s)
    s = _WHITESPACE_RE.sub(" ", s).strip()
    return s


def _compact_norm(text: str) -> str:
    return normalize_alias_query(text).replace(" ", "")


def load_alias_registry(force: bool = False) -> Dict[str, Any]:
    """Load the single canonical collector_search_aliases.json registry."""
    global _REGISTRY_CACHE, _ALIAS_INDEX_CACHE, _SHORT_TOKENS_CACHE
    if _REGISTRY_CACHE is not None and not force:
        return _REGISTRY_CACHE

    with open(_REGISTRY_PATH, "r", encoding="utf-8") as f:
        data = json.load(f)

    _REGISTRY_CACHE = data
    _SHORT_TOKENS_CACHE = {
        normalize_alias_query(tok)
        for tok in data.get("short_tokens_exact_only", [])
        if normalize_alias_query(tok)
    }

    index: Dict[str, List[Dict[str, Any]]] = {}
    for entry in data.get("entries", []):
        keys = set()
        for raw in list(entry.get("aliases") or []) + list(entry.get("misspellings") or []):
            norm = normalize_alias_query(raw)
            if norm:
                keys.add(norm)
        for k in keys:
            index.setdefault(k, []).append(entry)

    _ALIAS_INDEX_CACHE = index
    return data


def get_short_tokens_exact_only() -> Set[str]:
    load_alias_registry()
    return set(_SHORT_TOKENS_CACHE)


def get_denomination_colloquials() -> Dict[str, str]:
    """Formal US Mint denomination colloquials from the shared registry."""
    reg = load_alias_registry()
    return dict(reg.get("denomination_colloquials") or {})


def get_canonical_nickname_entries() -> List[Dict[str, Any]]:
    """Return all registry entries (used by /api/nicknames intake duplicate checks & stats)."""
    reg = load_alias_registry()
    return list(reg.get("entries") or [])


def get_phase1_capped_bust_right_nacs() -> List[str]:
    reg = load_alias_registry()
    return list(reg.get("phase1_capped_bust_right_nacs") or [])


# ── Denomination Normalization & Bucket Matching (Rule 2) ─────────────────────

_DENOM_BUCKET_PATTERNS: Tuple[Tuple[str, Tuple[str, ...]], ...] = (
    ("0.5C", ("half cent", "halfcent", "1 2 cent", "0 5c", "h1c")),
    ("H10C", ("half dime", "halfdime", "h10c", "5c silver")),
    ("2C", ("two cent", "two cents", "2 cent", "2 cents", "2c")),
    ("3C", ("three cent", "three cents", "3 cent", "3 cents", "3c", "trime")),
    ("20C", ("twenty cent", "twenty cents", "20 cent", "20 cents", "20c")),
    ("GD2H", ("$2 50", "$2.50", "quarter eagle", "g$2", "gd2h", "2 50 gold")),
    ("GD3", ("$3", "three dollar", "three dollars", "gd3")),
    ("GD5", ("$5 half eagle", "$5", "half eagle", "gd5", "5d", "five dollars")),
    ("GD10", ("$10 eagle", "$10", "gd10", "10d", "ten dollars")),
    ("GD20", ("$20 double eagle", "$20", "double eagle", "gd20", "twenty dollars")),
    ("1C", ("cent", "1 cent", "one cent", "1c", "penny", "pennies", "large cent")),
    ("5C", ("five cents", "five cent", "5 cents", "5 cent", "5c", "nickel", "nickels")),
    ("10C", ("dime", "10 cents", "10 cent", "ten cents", "10c")),
    ("25C", ("quarter dollar", "quarter", "25 cents", "25 cent", "25c")),
    ("50C", ("half dollar", "50 cents", "50 cent", "50c", "half")),
    ("1D", ("dollar", "$1", "1$", "1 dollar", "one dollar", "1d")),
)


def denomination_bucket(raw: Optional[str]) -> Optional[str]:
    """Map heterogeneous denomination labels (master JSONL, catalog_models, user queries) to a canonical bucket."""
    if not raw:
        return None
    raw_low = str(raw).strip().lower()
    if not raw_low:
        return None

    # Special unambiguous NAC-style or fractional patterns first
    if "g$2" in raw_low or "2.50" in raw_low or "quarter eagle" in raw_low or raw_low == "gd2h":
        return "GD2H"
    if "half eagle" in raw_low or "$5" in raw_low or raw_low in ("gd5", "5d"):
        return "GD5"
    if "$20" in raw_low or "double eagle" in raw_low or raw_low == "gd20":
        return "GD20"
    if "$10" in raw_low or "10 eagle" in raw_low or raw_low == "gd10" or raw_low == "eagle":
        return "GD10"
    if "half cent" in raw_low or "halfcent" in raw_low:
        return "0.5C"
    if "half dime" in raw_low or "halfdime" in raw_low:
        return "H10C"
    if "twenty cent" in raw_low or raw_low in ("20c", "20 cents"):
        return "20C"
    if "two cent" in raw_low or raw_low in ("2c", "2 cents"):
        return "2C"
    if "three cent" in raw_low or raw_low in ("3c", "3 cents", "trime"):
        return "3C"
    if "three dollar" in raw_low or "$3" in raw_low or raw_low == "gd3":
        return "GD3"
    if "half dollar" in raw_low or raw_low in ("50c", "50 cents", "half"):
        return "50C"
    if "quarter" in raw_low or raw_low in ("25c", "25 cents"):
        return "25C"
    if "dime" in raw_low or raw_low in ("10c", "10 cents"):
        return "10C"
    if "five cent" in raw_low or "5 cent" in raw_low or "nickel" in raw_low or raw_low == "5c":
        return "5C"
    if "cent" in raw_low or "penny" in raw_low or raw_low == "1c":
        return "1C"
    if "dollar" in raw_low or raw_low in ("$1", "1$", "1d"):
        return "1D"
    return None


def extract_query_denomination_bucket(query: str) -> Optional[str]:
    """Detect an explicit denomination qualifier inside a user query (Rule 2)."""
    ql = (query or "").strip().lower()
    if not ql:
        return None
    if re.search(r"\$20\b|\bdouble\s+eagle\b", ql):
        return "GD20"
    if re.search(r"\$10\b|\bten\s+dollar", ql):
        return "GD10"
    if re.search(r"\$5\b|\bhalf\s+eagle\b|\bfive\s+dollar", ql):
        return "GD5"
    if re.search(r"\$2\.50\b|\bquarter\s+eagle\b", ql):
        return "GD2H"
    if re.search(r"\bhalf\s+cent\b", ql):
        return "0.5C"
    if re.search(r"\bhalf\s+dime\b", ql):
        return "H10C"
    if re.search(r"\b(?:quarter|25c|25\s*cent|atb|national\s+park\s+quarter)\b", ql):
        return "25C"
    if re.search(r"\b(?:half\s+dollar|50c|50\s*cent)\b|\b(?:barber|kennedy|franklin|walker|seated|jfk)\s+half\b", ql):
        return "50C"
    if re.search(r"\b(?:dime|10c|10\s*cent)\b", ql):
        return "10C"
    if re.search(r"\b(?:nickel|nickle|5c|5\s*cent|five\s+cent)\b", ql):
        return "5C"
    if re.search(r"\b(?:penny|pennies|cent|1c)\b", ql):
        return "1C"
    if re.search(r"\$1\b|\b1\$\b|\bdollar\b|\bdol\b", ql):
        return "1D"
    return None


def _item_denomination_bucket(item: Dict[str, Any]) -> Optional[str]:
    """Infer canonical denomination bucket for a catalog row (master JSONL or CatalogItem)."""
    for field_name in ("denomination", "denomination_class"):
        b = denomination_bucket(item.get(field_name))
        if b:
            return b
    # Fallback to NAC1 segment 3 (e.g. NAC1.CN.US.GD5.... -> GD5)
    nac = str(item.get("nac_code") or "")
    parts = nac.split(".")
    if len(parts) >= 4:
        b = denomination_bucket(parts[3])
        if b:
            return b
    return None


@dataclass
class AliasResolution:
    raw_query: str
    normalized_query: str
    matched_entries: List[Dict[str, Any]] = field(default_factory=list)
    ambiguous: bool = False
    clarification_choices: List[str] = field(default_factory=list)
    canonical_denomination: Optional[str] = None
    canonical_series: Optional[str] = None
    canonical_label: Optional[str] = None
    morgan_display_phrase: Optional[str] = None
    chat_assistant_disambiguation: bool = False
    is_short_token_exact_guard: bool = False
    matched_alias_term: Optional[str] = None
    denomination_bucket: Optional[str] = None
    exclude_nacs: Set[str] = field(default_factory=set)
    exclude_terms: Set[str] = field(default_factory=set)
    required_text_terms: Set[str] = field(default_factory=set)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "raw_query": self.raw_query,
            "normalized_query": self.normalized_query,
            "ambiguous": self.ambiguous,
            "clarification_choices": list(self.clarification_choices),
            "canonical_denomination": self.canonical_denomination,
            "canonical_series": self.canonical_series,
            "canonical_label": self.canonical_label,
            "morgan_display_phrase": self.morgan_display_phrase,
            "chat_assistant_disambiguation": self.chat_assistant_disambiguation,
            "matched_canonical_ids": [e.get("canonical_id") for e in self.matched_entries],
        }


def _match_short_token_in_query(norm_query: str, token: str) -> bool:
    """Short-Token Guard (Section 5): exact whole-word match only (no substring/fuzzy)."""
    if norm_query == token:
        return True
    pattern = _WORD_BOUNDARY_TEMPLATE.format(tok=re.escape(token))
    return re.search(pattern, norm_query) is not None


def _is_morgan_coin_intent(norm_query: str) -> bool:
    coin_signals = (
        "dollar", "$1", "silver", "coin", "series", "vam", "peace", "mint",
        "1878", "1879", "188", "189", "190", "1921", "cc", "o mint", "slab",
        "grade", "ms", "proof", "mintage", "value", "melt",
    )
    return any(sig in norm_query for sig in coin_signals)


def resolve_alias_query(
    query: Optional[str],
    *,
    denomination_hint: Optional[str] = None,
    chat_context: bool = False,
) -> AliasResolution:
    """
    Resolve a user search query or collector term against collector_search_aliases.json.
    Never silently guesses on ambiguous multi-denomination terms (Rule 3).
    """
    load_alias_registry()
    raw = (query or "").strip()
    norm = normalize_alias_query(raw)
    res = AliasResolution(raw_query=raw, normalized_query=norm)
    if not norm:
        return res

    query_denom_bucket = (
        denomination_bucket(denomination_hint)
        if denomination_hint
        else extract_query_denomination_bucket(raw)
    )
    res.denomination_bucket = query_denom_bucket

    index = _ALIAS_INDEX_CACHE or {}
    short_tokens = _SHORT_TOKENS_CACHE

    # 1. Exact full-query match first (highest precision)
    matched_entries: List[Dict[str, Any]] = []
    matched_term: Optional[str] = None

    if norm in index:
        matched_entries = list(index[norm])
        matched_term = norm
        if norm in short_tokens:
            res.is_short_token_exact_guard = True
    else:
        # 2. If query has a denomination hint combined with a known alias, try exact combination
        if denomination_hint:
            combined = normalize_alias_query(f"{norm} {denomination_hint}")
            combined_rev = normalize_alias_query(f"{denomination_hint} {norm}")
            for cand in (combined, combined_rev):
                if cand in index:
                    matched_entries = list(index[cand])
                    matched_term = cand
                    break

        # 3. Longest-phrase whole-word match inside longer queries (e.g. "1797 turban head $5")
        if not matched_entries:
            best_len = 0
            best_key = None
            for alias_key, entries in index.items():
                if not alias_key:
                    continue
                if alias_key in short_tokens:
                    # Short-token guard: require exact whole-word match; never substring
                    if not _match_short_token_in_query(norm, alias_key):
                        continue
                else:
                    # Whole-word boundary phrase match (prevents "barbershop" matching "barber")
                    pattern = _WORD_BOUNDARY_TEMPLATE.format(tok=re.escape(alias_key))
                    if re.search(pattern, norm) is None:
                        continue
                if len(alias_key) > best_len:
                    best_len = len(alias_key)
                    best_key = alias_key
            if best_key:
                matched_entries = list(index[best_key])
                matched_term = best_key
                if best_key in short_tokens:
                    res.is_short_token_exact_guard = True

    if not matched_entries:
        return res

    # If a denomination qualifier narrows an ambiguous entry to a specific entry, prefer that
    if query_denom_bucket and any(e.get("ambiguous") for e in matched_entries):
        # Check if a non-ambiguous entry with matching series/alias + denomination exists
        all_entries = (_REGISTRY_CACHE or {}).get("entries", [])
        narrowed: List[Dict[str, Any]] = []
        matched_ids = {e.get("canonical_id") for e in matched_entries}
        for e in all_entries:
            if e.get("ambiguous"):
                continue
            eb = denomination_bucket(e.get("denomination"))
            if eb != query_denom_bucket:
                continue
            # Does this entry share the same official_series or alias family?
            e_aliases = {
                normalize_alias_query(a)
                for a in list(e.get("aliases") or []) + list(e.get("misspellings") or [])
            }
            if matched_term and any(matched_term in a for a in e_aliases):
                narrowed.append(e)
            elif any(
                m.get("official_series")
                and e.get("official_series")
                and m["official_series"].lower() == e["official_series"].lower()
                for m in matched_entries
            ):
                narrowed.append(e)
        if len(narrowed) == 1:
            matched_entries = narrowed

    res.matched_entries = matched_entries
    res.matched_alias_term = matched_term

    # Aggregate constraints
    for e in matched_entries:
        res.exclude_nacs.update(e.get("exclude_nacs") or [])
        res.exclude_terms.update(t.lower() for t in (e.get("exclude_terms") or []))
        res.required_text_terms.update(t.lower() for t in (e.get("required_text_terms") or []))

    # Ambiguity check (Rule 3)
    if any(e.get("ambiguous") for e in matched_entries) or len(matched_entries) > 1:
        res.ambiguous = True
        choices: List[str] = []
        seen_c: Set[str] = set()
        for e in matched_entries:
            for ch in e.get("clarification_choices") or []:
                if ch not in seen_c:
                    seen_c.add(ch)
                    choices.append(ch)
        res.clarification_choices = choices
        # Preserve shared official series if all matched entries agree (e.g., Capped Bust Right)
        series_set = {e.get("official_series") for e in matched_entries if e.get("official_series")}
        if len(series_set) == 1:
            res.canonical_series = next(iter(series_set))
            res.canonical_label = res.canonical_series
            if matched_term and matched_term != normalize_alias_query(res.canonical_series):
                res.morgan_display_phrase = f'{res.canonical_series} (also called "{raw}")'
        return res

    # Unambiguous single match
    entry = matched_entries[0]
    res.canonical_denomination = entry.get("denomination")
    res.canonical_series = entry.get("official_series")
    if res.canonical_denomination and res.canonical_series:
        if res.canonical_denomination.lower() in res.canonical_series.lower():
            res.canonical_label = res.canonical_series
        else:
            res.canonical_label = f"{res.canonical_series} ({res.canonical_denomination})"
    else:
        res.canonical_label = res.canonical_series or res.canonical_denomination

    if res.canonical_series:
        if normalize_alias_query(raw) != normalize_alias_query(res.canonical_series):
            res.morgan_display_phrase = f'{res.canonical_series} (also called "{raw}")'
        else:
            res.morgan_display_phrase = res.canonical_series

    # Morgan assistant vs Morgan Dollar disambiguation in chat context
    if chat_context and entry.get("canonical_id") == "US.1D.MORGAN":
        if not _is_morgan_coin_intent(norm):
            res.chat_assistant_disambiguation = True

    return res


def expand_series_safe(text: Optional[str], denomination: Optional[str] = None) -> str:
    """
    Replacement for legacy `_expand_series()` (Plan v1.1 Section 2).
    - Reads ONLY from collector_search_aliases.json (zero hardcoded COIN_NICKNAMES, zero _community_cache bypass).
    - NEVER silently guesses on ambiguous nicknames (Rule 3): returns original text unchanged.
    - Respects denomination + series pairing (Rule 2).
    """
    if not text:
        return text or ""
    raw = str(text).strip()
    if not raw:
        return raw

    res = resolve_alias_query(raw, denomination_hint=denomination)
    if not res.matched_entries:
        return raw
    if res.ambiguous:
        # Rule 3: NEVER silently guess on ambiguous nicknames (e.g. 'Draped Bust', 'Barber', 'Seated')
        return raw
    entry = res.matched_entries[0]
    # Return canonical official series (or series + denomination label if appropriate)
    official_series = entry.get("official_series")
    return official_series or raw


def build_morgan_alias_context(user_query: Optional[str]) -> str:
    """
    Build concise system-prompt guidance for Ask Morgan, Morgan Co-Pilot, and AI DeepDive
    (Plan v1.1 Surface (b), Rule 3, Rule 7, and Morgan-assistant vs Morgan-dollar disambiguation).
    """
    if not user_query or not user_query.strip():
        return ""

    res = resolve_alias_query(user_query, chat_context=True)
    if not res.matched_entries:
        return ""

    lines: List[str] = ["COLLECTOR NICKNAME & TERMINOLOGY GUIDANCE (Shared Alias Registry):"]
    if res.chat_assistant_disambiguation:
        lines.append(
            "- The user mentioned 'Morgan'. Disambiguate politely from context whether they are "
            "addressing you (Morgan, the AI assistant) or asking about the Morgan Silver Dollar ($1) series."
        )
    elif res.ambiguous:
        choices_str = ", ".join(res.clarification_choices) if res.clarification_choices else "denomination/series"
        lines.append(
            f"- The term '{res.raw_query}' is AMBIGUOUS across multiple U.S. coin denominations/series."
        )
        lines.append(
            f"- RULE 3 (NO SILENT GUESSING): Ask the collector to clarify which denomination/series they mean "
            f"from: {choices_str}. Never guess a single series silently."
        )
        if res.canonical_series:
            lines.append(
                f"- RULE 7: Name the official series alongside the nickname — e.g., "
                f"{res.canonical_series} (also called \"{res.raw_query}\")."
            )
    else:
        denom_part = f" [{res.canonical_denomination}]" if res.canonical_denomination else ""
        lines.append(
            f"- Resolved collector term '{res.raw_query}' -> Official Series: "
            f"'{res.canonical_series}'{denom_part}."
        )
        if res.morgan_display_phrase:
            lines.append(
                f"- RULE 7: Name the official series alongside the nickname in your response, "
                f"e.g. {res.morgan_display_phrase}."
            )
    lines.append(
        "- RULE 5: Never present collector nicknames as official U.S. Mint titles; always lead with the official series name."
    )
    return "\n".join(lines)


def expand_rag_query_with_aliases(user_query: Optional[str]) -> str:
    """Enrich RAG search text with official series/denomination without guessing on ambiguous terms."""
    if not user_query or not user_query.strip():
        return user_query or ""
    res = resolve_alias_query(user_query, chat_context=True)
    if not res.matched_entries or res.chat_assistant_disambiguation:
        return user_query
    if res.ambiguous:
        # Include shared official_series if unanimous (e.g. Capped Bust Right), never guess a single denom
        if res.canonical_series and res.canonical_series.lower() not in user_query.lower():
            return f"{user_query} ({res.canonical_series})"
        return user_query
    additions: List[str] = []
    if res.canonical_series and res.canonical_series.lower() not in user_query.lower():
        additions.append(res.canonical_series)
    if res.canonical_denomination and res.canonical_denomination.lower() not in user_query.lower():
        additions.append(res.canonical_denomination)
    if additions:
        return f"{user_query} ({' '.join(additions)})"
    return user_query


# ── Catalog Matching & Ranking (Rules 2, 3, 4, 5) ────────────────────────────

def _official_text(item: Dict[str, Any]) -> str:
    """Rule 4: Read BOTH title AND name AND series as official display fields."""
    parts = [
        str(item.get("title") or ""),
        str(item.get("name") or ""),
        str(item.get("series") or ""),
        str(item.get("subtitle") or ""),
    ]
    return " ".join(p for p in parts if p).strip()


def _item_search_aliases(item: Dict[str, Any]) -> List[str]:
    raw = item.get("search_aliases")
    if isinstance(raw, list):
        return [str(a).strip() for a in raw if str(a).strip()]
    return []


def _text_contains_term(norm_haystack: str, compact_haystack: str, term: str, short_tokens: Set[str]) -> bool:
    nt = normalize_alias_query(term)
    if not nt:
        return False
    if nt in short_tokens:
        return _match_short_token_in_query(norm_haystack, nt)
    if nt in norm_haystack:
        return True
    ct = nt.replace(" ", "")
    # Allow compact series codes like 'DRAPEDBUST' to match 'draped bust'
    if len(ct) >= 6 and ct in compact_haystack:
        return True
    return False


def _score_item_match(
    item: Dict[str, Any],
    norm_q: str,
    res: AliasResolution,
    short_tokens: Set[str],
) -> int:
    """
    Score an item for query `norm_q` under Rules 2, 3, 4:
      100 = Official title/name/series direct match
       60 = Official metadata multi-token or canonical series+denomination match
       30 = Alias-only match (via item.search_aliases or collector_search_aliases.json)
        0 = No match (or excluded by negative isolation guard)
    """
    nac = str(item.get("nac_code") or "")
    if nac and nac in res.exclude_nacs:
        return 0

    official_raw = _official_text(item)
    official_norm = normalize_alias_query(official_raw)
    official_compact = official_norm.replace(" ", "")
    denom_str = str(item.get("denomination") or item.get("denomination_class") or "")
    denom_norm = normalize_alias_query(denom_str)
    year_str = str(item.get("year") or item.get("year_display") or "").strip().lower()
    nac_norm = normalize_alias_query(nac)
    full_official_norm = f"{official_norm} {denom_norm} {year_str} {nac_norm}".strip()
    item_bucket = _item_denomination_bucket(item)

    # Rule 2: Exclude terms (e.g. TR $1 excludes 'quarter'/'national park')
    if res.exclude_terms:
        combined_low = f"{official_raw} {denom_str} {nac}".lower()
        for ex in res.exclude_terms:
            if ex in combined_low:
                return 0

    # Rule 2: Required text terms (e.g. 'theodore roosevelt')
    if res.required_text_terms:
        combined_low = f"{official_raw} {denom_str}".lower()
        if not all(req in combined_low for req in res.required_text_terms):
            return 0

    # Rule 2: Explicit 4-digit year token(s) in query (e.g. "Morgan dollar 1881", "1842 Liberty Seated dollar")
    query_years = re.findall(r"\b(1[7-9]\d{2}|20\d{2})\b", norm_q)
    if query_years:
        year_hay = f"{year_str} {official_norm} {nac_norm}"
        if not all(yr in year_hay for yr in query_years):
            return 0

    # Rule 2: Explicit denomination constraint from query or unambiguous entry
    required_bucket: Optional[str] = res.denomination_bucket
    if not required_bucket and not res.ambiguous and res.canonical_denomination:
        required_bucket = denomination_bucket(res.canonical_denomination)

    if required_bucket and item_bucket and item_bucket != required_bucket:
        return 0

    # Rule 2 / Phase 1 Negative Guard:
    # 'Turban Head' / 'Capped Bust to Right' / 'Capped Bust Right' must NOT match
    # plain 'Capped Bust' (1807 Capped Bust Left $5) unless the row is actually Capped Bust Right
    # or explicitly carries one of those search_aliases.
    matched_ids = {e.get("canonical_id") for e in res.matched_entries}
    if matched_ids & {"AMBIGUOUS.TURBAN_HEAD", "US.GD5.CAPPED_BUST_RIGHT", "US.GD10.CAPPED_BUST_RIGHT"}:
        aliases_norm = [normalize_alias_query(a) for a in _item_search_aliases(item)]
        is_cbr_official = "capped bust right" in official_norm
        is_cbr_alias = any(
            a in ("turban head", "capped bust to right", "capped bust right")
            for a in aliases_norm
        )
        if not (is_cbr_official or is_cbr_alias):
            return 0
        if required_bucket and item_bucket != required_bucket:
            return 0
        return 100 if is_cbr_official else 30

    # 1. Check direct official match (Rule 4: Tier 1 = 100)
    if _text_contains_term(official_norm, official_compact, norm_q, short_tokens):
        return 100

    # Also check canonical series match in official fields when resolved
    if res.matched_entries:
        # Check if any canonical official_series / match_series_terms matches official text
        for entry in res.matched_entries:
            series_terms = list(entry.get("match_series_terms") or [])
            if entry.get("official_series"):
                series_terms.append(entry["official_series"])
            # For unambiguous entries, check denomination + series together (Rule 2)
            entry_bucket = denomination_bucket(entry.get("denomination"))
            if entry_bucket and item_bucket and item_bucket != entry_bucket:
                continue
            for st in series_terms:
                st_norm = normalize_alias_query(st)
                if st_norm and _text_contains_term(official_norm, official_compact, st_norm, short_tokens):
                    # Special guard: "war nickel" requires 1942-1945 or "war" in text
                    if entry.get("canonical_id") == "US.5C.JEFFERSON_WAR_NICKEL":
                        yr_val = item.get("year")
                        is_war_yr = isinstance(yr_val, int) and 1942 <= yr_val <= 1945
                        if not (is_war_yr or "war" in official_norm or "35%" in str(item.get("composition") or "").lower()):
                            continue
                    # Special guard: "steelie" requires 1943 or "steel" in text/composition
                    if entry.get("canonical_id") == "US.1C.LINCOLN_STEEL":
                        yr_val = item.get("year")
                        comp_low = str(item.get("composition") or "").lower()
                        if not (yr_val == 1943 or "steel" in official_norm or "steel" in comp_low):
                            continue
                    # Distinguishing exact official match vs alias-derived canonical match:
                    # If the user's raw query itself appears in official text we already returned 100 above.
                    # Otherwise this matched via collector alias registry -> alias tier (30)!
                    return 30

        # For ambiguous entries (e.g. 'Draped Bust', 'Small Eagle', 'Heraldic Eagle', 'Barber', 'Seated'),
        # also match canonical alias terms against official fields (e.g. 'drapped bust' -> 'draped bust' / 'DRAPEDBUST',
        # 'barbour' -> 'barber', 'sm eagle' -> 'small eagle', 'heraldic' -> 'heraldic eagle', 'seated' -> 'seated liberty')
        for entry in res.matched_entries:
            if not entry.get("ambiguous"):
                continue
            for canon_alias in entry.get("aliases") or []:
                ca_norm = normalize_alias_query(canon_alias)
                if ca_norm and _text_contains_term(official_norm, official_compact, ca_norm, short_tokens):
                    # If user typed canonical phrase (e.g. 'Draped Bust'), it already hit official_norm above (100);
                    # if user typed misspelling ('drapped bust') or variant ('seated' matching 'Liberty Seated'),
                    # score 100 if user query token is in official_norm else 60.
                    return 100 if norm_q in official_norm else 60

    # 2. Check official multi-token match across title/name/series/denom/year/nac_code (Tier 2 = 60)
    tokens = [t for t in norm_q.split() if t]
    if len(tokens) > 1:
        if all(_text_contains_term(full_official_norm, full_official_norm.replace(" ", ""), t, short_tokens) for t in tokens):
            return 60
    elif len(tokens) == 1 and tokens[0] not in short_tokens:
        if tokens[0] in nac_norm or tokens[0] == year_str:
            return 60

    # 3. Check item-level `search_aliases` (Tier 3 = 30 — strictly below official matches!)
    item_aliases = _item_search_aliases(item)
    if item_aliases:
        alias_norms = [normalize_alias_query(a) for a in item_aliases]
        # Direct match against item search_aliases
        for an in alias_norms:
            if not an:
                continue
            if norm_q in short_tokens:
                if _match_short_token_in_query(an, norm_q):
                    return 30
            elif norm_q == an or norm_q in an:
                return 30
        # Also match resolved canonical aliases (e.g., misspelling 'turbin head' -> 'turban head' in item.search_aliases,
        # 'drapped bust' -> 'draped bust', 'sm eagle' -> 'small eagle', 'heraldic' -> 'heraldic eagle')
        for entry in res.matched_entries:
            for ca in entry.get("aliases") or []:
                ca_norm = normalize_alias_query(ca)
                if ca_norm and any(ca_norm == an or ca_norm in an for an in alias_norms):
                    return 30

    return 0


def search_catalog_items(
    items: Sequence[Dict[str, Any]],
    query: Optional[str],
    *,
    denomination_hint: Optional[str] = None,
) -> Tuple[List[Dict[str, Any]], AliasResolution]:
    """
    Search catalog items using the unified collector alias registry + item search_aliases.
    - Rule 2: Matches denomination + series together.
    - Rule 3: Returns AliasResolution with ambiguous=True and clarification_choices for ambiguous terms.
    - Rule 4: Ranks official title/name/series matches strictly above alias-only matches; deduplicates by nac_code.
    - Rule 5: Never mutates display fields or injects search_aliases into display text.
    """
    load_alias_registry()
    raw_q = (query or "").strip()
    res = resolve_alias_query(raw_q, denomination_hint=denomination_hint)
    if not raw_q:
        return list(items), res

    norm_q = res.normalized_query
    short_tokens = _SHORT_TOKENS_CACHE

    scored: List[Tuple[int, int, Dict[str, Any]]] = []
    best_by_nac: Dict[str, Tuple[int, int, Dict[str, Any]]] = {}
    no_nac_items: List[Tuple[int, int, Dict[str, Any]]] = []

    for idx, item in enumerate(items):
        score = _score_item_match(item, norm_q, res, short_tokens)
        if score <= 0:
            continue
        nac = str(item.get("nac_code") or "").strip()
        if nac:
            prev = best_by_nac.get(nac)
            if prev is None or score > prev[0]:
                best_by_nac[nac] = (score, idx, item)
        else:
            no_nac_items.append((score, idx, item))

    scored = list(best_by_nac.values()) + no_nac_items
    # Strict rank: highest score first (100 official > 60 metadata > 30 alias-only), preserve original order within tier
    scored.sort(key=lambda tup: (-tup[0], tup[1]))
    return [tup[2] for tup in scored], res


def strip_search_aliases_for_display(item: Dict[str, Any]) -> Dict[str, Any]:
    """
    Rule 5 guard: Return a shallow copy with search_aliases removed before rendering
    cards, detail views, breadcrumbs, HTML <meta> tags, sitemap.xml, or JSON-LD.
    """
    out = dict(item)
    out.pop("search_aliases", None)
    return out


# ── Standing 1799 $5 Recode Hold Guard (Plan v1.1 §1 & CoS D1) ───────────────

HELD_1799_5D_NAC = "NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2"
_RECODED_1799_5D_RE = re.compile(r"NAC1\.CN\.US\.(?:GD5|5D)\.[A-Z0-9_]+\.1799\.[A-Z0-9_]+\.[A-Z0-9_]+\.[0-9A-Z]")


def find_recoded_1799_5d_nacs_in_text(text: str) -> List[str]:
    """Return every 1799 $5 NAC found in text other than the held NAC."""
    return sorted({m for m in _RECODED_1799_5D_RE.findall(text or "") if m != HELD_1799_5D_NAC})


def check_1799_5d_hold(
    *,
    snapshot_rows: Optional[Sequence[Dict[str, Any]]] = None,
    registry_payloads: Sequence[Tuple[str, Dict[str, Any]]] = (),
) -> List[str]:
    """
    Validate the standing 1799 $5 recode hold (`NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2`).
    Returns a list of human-readable violation strings (empty == PASS):
      (a) Fails if `snapshot_rows` is missing `NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2`,
          or if any other 1799 $5 NAC (e.g. `NAC1.CN.US.GD5.TURBANHEAD.1799.P.HERALDICEA.C`)
          replaces it in `snapshot_rows`.
      (b) Fails if any 1799 $5 NAC other than `NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2`
          appears anywhere in any alias registry payload.
    """
    violations: List[str] = []

    if snapshot_rows is not None:
        held_rows = [r for r in snapshot_rows if r.get("nac_code") == HELD_1799_5D_NAC]
        recoded_in_snapshot = sorted({
            str(r.get("nac_code") or "")
            for r in snapshot_rows
            if _RECODED_1799_5D_RE.fullmatch(str(r.get("nac_code") or ""))
            and r.get("nac_code") != HELD_1799_5D_NAC
        })
        if not held_rows:
            violations.append(
                f"SNAPSHOT_HOLD_VIOLATION: held NAC {HELD_1799_5D_NAC} is missing from snapshot"
                + (f" (replaced by {recoded_in_snapshot})" if recoded_in_snapshot else "")
            )
        elif recoded_in_snapshot:
            violations.append(
                f"SNAPSHOT_HOLD_VIOLATION: recoded 1799 $5 NAC(s) present alongside held NAC: {recoded_in_snapshot}"
            )
        else:
            # Verify the held row itself has not been recoded/mutated in series/recode_note
            held = held_rows[0]
            if held.get("recode_note"):
                violations.append(
                    f"SNAPSHOT_HOLD_VIOLATION: held NAC {HELD_1799_5D_NAC} carries a recode_note"
                )

    for label, payload in registry_payloads:
        serialized = json.dumps(payload, ensure_ascii=False)
        bad_nacs = find_recoded_1799_5d_nacs_in_text(serialized)
        if bad_nacs:
            violations.append(
                f"REGISTRY_HOLD_VIOLATION ({label}): recoded 1799 $5 NAC(s) forbidden in alias registry: {bad_nacs}"
            )

    return violations


def assert_1799_5d_hold_intact(
    *,
    snapshot_rows: Optional[Sequence[Dict[str, Any]]] = None,
    registry_payloads: Sequence[Tuple[str, Dict[str, Any]]] = (),
) -> None:
    violations = check_1799_5d_hold(
        snapshot_rows=snapshot_rows,
        registry_payloads=registry_payloads,
    )
    if violations:
        raise AssertionError("; ".join(violations))
