import os
import re
from config import gemini4_thinking_config
import requests
import json
import logging
from datetime import datetime, timezone
from typing import Dict, List, Optional, Any, Tuple
from google.cloud import firestore
import google.auth
from google.genai import types

from services.greysheet_quota_service import GreysheetQuotaService

try:
    from services.mint_helpers import read_mint_mark
except ImportError:
    from .mint_helpers import read_mint_mark

# Setup logging
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("greysheet_service")

# Production API Endpoint (overridable via GREYSHEET_BASE_URL for sandbox testing)
DEFAULT_BASE_URL = "https://cpgpublicapiv2.greysheet.com/api"
BASE_URL = os.environ.get("GREYSHEET_BASE_URL") or DEFAULT_BASE_URL

# Module-level process caches shared across GreysheetService(db=...) instances so
# per-request service instantiation in Morgan valuation routes reuses warm catalog data.
_GLOBAL_LEAF_NODES_CACHE: Optional[List[Dict[str, Any]]] = None
_GLOBAL_COLLECTIBLES_CACHE: Dict[int, List[Dict[str, Any]]] = {}
_GLOBAL_PRICING_CACHE: Dict[int, List[Dict[str, Any]]] = {}
_GLOBAL_PRICING_AS_OF: Dict[int, str] = {}


def clear_greysheet_memory_caches() -> None:
    """Reset module-level Greysheet in-memory caches (for deterministic unit tests)."""
    global _GLOBAL_LEAF_NODES_CACHE
    _GLOBAL_LEAF_NODES_CACHE = None
    _GLOBAL_COLLECTIBLES_CACHE.clear()
    _GLOBAL_PRICING_CACHE.clear()
    _GLOBAL_PRICING_AS_OF.clear()


class GreysheetService:
    def __init__(self, db: Optional[firestore.Client] = None):
        self._db = db
        self._base_url = None
        self._api_key = None
        self._api_token = None
        self._headers = None
        # Share warm process caches when backed by Firestore; keep db=None unit tests isolated.
        self._use_shared_cache = db is not None
        self._leaf_nodes_cache = _GLOBAL_LEAF_NODES_CACHE if self._use_shared_cache else None
        self._collectibles_cache = _GLOBAL_COLLECTIBLES_CACHE if self._use_shared_cache else {}
        self._pricing_cache = _GLOBAL_PRICING_CACHE if self._use_shared_cache else {}
        self._pricing_as_of = _GLOBAL_PRICING_AS_OF if self._use_shared_cache else {}
        self._quota_service = GreysheetQuotaService(db=db)
        
    def _lazy_init(self) -> bool:
        """Lazy load credentials strictly from environment variables (fail closed)."""
        self._base_url = (os.environ.get("GREYSHEET_BASE_URL") or DEFAULT_BASE_URL).rstrip("/")
        if self._headers:
            return True

        self._api_key = (os.environ.get("GREYSHEET_API_KEY") or "").strip() or None
        self._api_token = (os.environ.get("GREYSHEET_API_TOKEN") or "").strip() or None

        if not self._api_key or not self._api_token:
            self._headers = None
            logger.error("[Greysheet] Missing GREYSHEET_API_KEY or GREYSHEET_API_TOKEN environment variables; failing closed.")
            return False

        self._headers = {
            "x-api-key": self._api_key,
            "x-api-token": self._api_token,
            "Content-Type": "application/json"
        }
        logger.info("[Greysheet] GreysheetService initialized.")
        return True

    def _get(self, endpoint: str, params: Optional[Dict[str, Any]] = None) -> Optional[Dict[str, Any]]:
        if not self._lazy_init() or not self._headers:
            return None
        
        # Hard cap check before making external call
        if self._quota_service.is_hard_cap_engaged():
            logger.warning(f"[Greysheet] Hard cap (50,000 calls) engaged. Skipping external call to {endpoint}.")
            return None

        url = f"{self._base_url}/{endpoint}"
        query_params = dict(params) if params else {}
        if "apiLevel" not in query_params:
            query_params["apiLevel"] = "advanced"
        try:
            response = requests.get(url, headers=self._headers, params=query_params, verify=True, timeout=15)
            if response.status_code == 200:
                payload = response.json()
                if isinstance(payload, dict) and payload.get("PermitAccess") is False:
                    data_items = payload.get("Data")
                    has_non_empty_data = isinstance(data_items, list) and len(data_items) > 0
                    if not has_non_empty_data:
                        logger.warning(
                            f"[Greysheet] API access denied for {endpoint}: {payload.get('AccessDeniedMessage', '')}"
                        )
                        return None
                # Increment atomic call count on successful response
                self._quota_service.increment_call_count()
                return payload
            else:
                logger.error(f"[Greysheet] API Error: {url} returned status {response.status_code}: {response.text[:200]}")
                return None
        except Exception as e:
            logger.error(f"[Greysheet] HTTP Error calling {url}: {e}")
            return None

    def get_node_children(self, node_id: int) -> List[Dict[str, Any]]:
        """Fetch children of a parent node."""
        res = self._get("GetNodeChildrenRequest", {"NodeId": node_id})
        return res.get("Data", []) if res else []

    def get_collectible_by_node(self, node_id: int) -> List[Dict[str, Any]]:
        """Fetch all collectibles under a leaf node with 24h cache TTL."""
        if node_id in self._collectibles_cache:
            return self._collectibles_cache[node_id]

        # 1. Try Firestore Cache
        cache_key = f"node_collectible_{node_id}"
        if self._db:
            try:
                doc_ref = self._db.collection("greysheet_cache").document(cache_key)
                doc = doc_ref.get()
                if doc.exists:
                    cache_data = doc.to_dict()
                    updated_at = cache_data.get("updated_at")
                    if self._quota_service.is_cache_valid(updated_at, ttl_hours=24) or self._quota_service.is_hard_cap_engaged():
                        logger.info(f"[Greysheet Cache] Hit (24h TTL) for {cache_key}")
                        data = cache_data.get("data", [])
                        self._collectibles_cache[node_id] = data
                        return data
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error reading cache for {cache_key}: {e}")

        # 2. Call direct API
        res = self._get("GetCollectibleByNodeRequest", {"NodeId": node_id})
        data = res.get("Data", []) if res else []
        self._collectibles_cache[node_id] = data

        # 3. Write Firestore Cache
        if self._db and data:
            try:
                self._db.collection("greysheet_cache").document(cache_key).set({
                    "data": data,
                    "updated_at": datetime.now(timezone.utc)
                })
                logger.info(f"[Greysheet Cache] Wrote cache for {cache_key}")
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error writing cache for {cache_key}: {e}")

        return data

    def get_pricing(self, gsid: int) -> List[Dict[str, Any]]:
        """Fetch pricing table for a specific GSID with 24h cache TTL."""
        if gsid in self._pricing_cache:
            return self._pricing_cache[gsid]

        # 1. Try Firestore Cache (24h TTL)
        cache_key = f"pricing_{gsid}"
        if self._db:
            try:
                doc_ref = self._db.collection("greysheet_cache").document(cache_key)
                doc = doc_ref.get()
                if doc.exists:
                    cache_data = doc.to_dict()
                    updated_at = cache_data.get("updated_at")
                    if self._quota_service.is_cache_valid(updated_at, ttl_hours=24) or self._quota_service.is_hard_cap_engaged():
                        logger.info(f"[Greysheet Cache] Hit (24h TTL) for {cache_key}")
                        data = cache_data.get("data", [])
                        self._pricing_cache[gsid] = data
                        if updated_at is not None:
                            self._pricing_as_of[gsid] = (
                                updated_at.isoformat()
                                if hasattr(updated_at, "isoformat")
                                else str(updated_at)
                            )
                        return data
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error reading cache for {cache_key}: {e}")

        # 2. Call direct API
        res = self._get("GetPricingRequest", {"Gsid": gsid})
        data = res.get("Data", []) if res else []
        self._pricing_cache[gsid] = data
        self._pricing_as_of[gsid] = datetime.now(timezone.utc).isoformat()

        # 3. Write Firestore Cache
        if self._db and data:
            try:
                self._db.collection("greysheet_cache").document(cache_key).set({
                    "data": data,
                    "updated_at": datetime.now(timezone.utc)
                })
                logger.info(f"[Greysheet Cache] Wrote cache for {cache_key}")
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error writing cache for {cache_key}: {e}")

        return data

    def get_collectible(self, gsid: int) -> Optional[Dict[str, Any]]:
        """Fetch a single collectible's metadata by GSID with 24h cache TTL."""
        # 1. Try Firestore Cache
        cache_key = f"collectible_{gsid}"
        if self._db:
            try:
                doc_ref = self._db.collection("greysheet_cache").document(cache_key)
                doc = doc_ref.get()
                if doc.exists:
                    cache_data = doc.to_dict()
                    updated_at = cache_data.get("updated_at")
                    if self._quota_service.is_cache_valid(updated_at, ttl_hours=24) or self._quota_service.is_hard_cap_engaged():
                        logger.info(f"[Greysheet Cache] Hit (24h TTL) for {cache_key}")
                        return cache_data.get("data")
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error reading cache for {cache_key}: {e}")

        # 2. Call direct API
        res = self._get("GetCollectibleRequest", {"Gsid": gsid})
        data_val = None
        if res and res.get("Data"):
            data = res.get("Data")
            data_val = data[0] if isinstance(data, list) and len(data) > 0 else None

        # 3. Write Firestore Cache
        if self._db and data_val:
            try:
                self._db.collection("greysheet_cache").document(cache_key).set({
                    "data": data_val,
                    "updated_at": datetime.now(timezone.utc)
                })
                logger.info(f"[Greysheet Cache] Wrote cache for {cache_key}")
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error writing cache for {cache_key}: {e}")

        return data_val

    def crawl_all_us_leaf_nodes(self, force_refresh: bool = False) -> List[Dict[str, Any]]:
        """
        Recursively crawl U.S. Coins (NodeId=1) to retrieve all leaf nodes.
        Leaf nodes are nodes with CollectibleChildrenCountLive > 0 or NodeChildrenCountLive == 0.
        Uses process-memory + 7-day Firestore cache (greysheet_cache/us_leaf_nodes_v1) so cold
        Cloud Run instances resolve leaf nodes in one Firestore read rather than 31 HTTP calls.
        """
        global _GLOBAL_LEAF_NODES_CACHE
        if not force_refresh:
            if self._leaf_nodes_cache:
                return self._leaf_nodes_cache
            if self._use_shared_cache and _GLOBAL_LEAF_NODES_CACHE:
                self._leaf_nodes_cache = _GLOBAL_LEAF_NODES_CACHE
                return self._leaf_nodes_cache
            if self._db:
                try:
                    doc_ref = self._db.collection("greysheet_cache").document("us_leaf_nodes_v1")
                    doc = doc_ref.get()
                    if doc.exists:
                        cache_data = doc.to_dict() or {}
                        updated_at = cache_data.get("updated_at")
                        cached_nodes = cache_data.get("data") or []
                        if cached_nodes and len(cached_nodes) > 5 and (
                            self._quota_service.is_cache_valid(updated_at, ttl_hours=168)
                            or self._quota_service.is_hard_cap_engaged()
                        ):
                            logger.info(
                                f"[Greysheet Cache] Hit (168h TTL) for us_leaf_nodes_v1 ({len(cached_nodes)} nodes)"
                            )
                            self._leaf_nodes_cache = cached_nodes
                            if self._use_shared_cache:
                                _GLOBAL_LEAF_NODES_CACHE = cached_nodes
                            return cached_nodes
                except Exception as e:
                    logger.warning(f"[Greysheet Cache] Error reading us_leaf_nodes_v1: {e}")

        logger.info("[Greysheet] Crawling U.S. Coins catalog nodes...")
        leaf_nodes = []
        queue = [{"Id": 1, "Name": "U.S. Coins"}]  # Start with U.S. Coins
        visited = set()

        while queue:
            current = queue.pop(0)
            node_id = current["Id"]
            if node_id in visited:
                continue
            visited.add(node_id)

            children = self.get_node_children(node_id)
            if not children:
                # Leaf node
                leaf_nodes.append(current)
            else:
                for child in children:
                    child_id = child.get("Id")
                    child_name = child.get("Name", "")
                    live_collectibles = child.get("CollectibleChildrenCountLive", 0)
                    live_children = child.get("NodeChildrenCountLive", 0)
                    
                    child_info = {
                        "Id": child_id,
                        "Name": child_name,
                        "ParentNode_Id": node_id
                    }

                    if live_collectibles > 0:
                        leaf_nodes.append(child_info)
                    
                    if live_children > 0:
                        queue.append(child_info)
                    elif live_collectibles == 0:
                        leaf_nodes.append(child_info)

        self._leaf_nodes_cache = leaf_nodes
        if self._use_shared_cache and len(leaf_nodes) > 5:
            _GLOBAL_LEAF_NODES_CACHE = leaf_nodes
        if self._db and len(leaf_nodes) > 5:
            try:
                self._db.collection("greysheet_cache").document("us_leaf_nodes_v1").set({
                    "data": leaf_nodes,
                    "updated_at": datetime.now(timezone.utc),
                })
                logger.info(f"[Greysheet Cache] Wrote us_leaf_nodes_v1 ({len(leaf_nodes)} nodes)")
            except Exception as e:
                logger.warning(f"[Greysheet Cache] Error writing us_leaf_nodes_v1: {e}")
        logger.info(f"[Greysheet] Found {len(leaf_nodes)} U.S. Coins leaf nodes.")
        return leaf_nodes

    # ── Denomination normaliser ───────────────────────────────────────────────
    # Maps how the app stores denominations → Greysheet catalog naming.
    # Greysheet uses "$5 Liberty Gold", "$10 Indian Gold", etc.
    # Our DB stores "Five Dollars (Half Eagle)", "Ten Dollars (Eagle)", etc.
    # Without this map the fuzzy matcher picks up the wrong keyword (e.g. "half")
    # from "Half Eagle" and matches Half Cents/Dimes/Dollars instead of gold coins.
    _DENOM_NORM_MAP: List[tuple] = [
        # Word-form gold denominations (must be checked BEFORE generic keyword fallback)
        ("double eagle",    "$20 gold"),
        ("twenty dollar",   "$20 gold"),
        ("twenty dollars",  "$20 gold"),
        ("ten dollar",      "$10 gold"),
        ("ten dollars",     "$10 gold"),
        ("eagle",           "$10 gold"),   # plain "eagle" = $10 gold eagle
        ("five dollar",     "$5 gold"),
        ("five dollars",    "$5 gold"),
        ("half eagle",      "$5 gold"),    # half eagle = $5 face value gold
        ("quarter eagle",   "$2.50 gold"),
        ("two and half",    "$2.50 gold"),
        ("three dollar",    "$3 gold"),
        ("three dollars",   "$3 gold"),
        ("four dollar",     "$4 gold"),
        ("stella",          "$4 gold"),
        ("one dollar gold", "$1 gold"),
    ]

    @staticmethod
    def _normalise_denomination(denomination: str) -> List[str]:
        """
        Returns a list of Greysheet-compatible search terms for a given stored
        denomination string.  Always returns the original denomination as well so
        exact or partial matches still work for standard coins.
        """
        terms = [denomination.lower()]
        denom_lower = denomination.lower()
        for pattern, replacement in GreysheetService._DENOM_NORM_MAP:
            if pattern in denom_lower:
                terms.insert(0, replacement)   # prefer the normalised term
                break
        return terms

    # ── Plain-language validation ──────────────────────────────────────────────

    # Series-family keywords: maps plain-language series identifiers to the
    # denomination keywords we expect to see in a Greysheet collectible name.
    # Used by validate_match() to catch cross-series mismatches without AI.
    _SERIES_FAMILIES: List[tuple] = [
        # (series keyword in coin data,  must-appear in greysheet name,  must-NOT-appear)
        ("presidential",      "presidential",        ["morgan", "peace", "barber", "bust", "trade", "seated", "eisenhower"]),
        ("sacagawea",         "sacagawea",           ["morgan", "peace", "barber", "bust", "trade", "seated"]),
        ("native american",   "native american",     ["morgan", "peace", "barber"]),
        ("american innovation", "american innovation", ["morgan", "barber", "quarter", "dime"]),
        ("morgan",            "morgan",              ["peace", "barber", "presidential", "sacagawea"]),
        ("peace",             "peace",               ["morgan", "barber", "presidential"]),
        ("barber quarter",    "barber",              ["morgan", "peace", "presidential", "half dollar", "dime"]),
        ("barber dime",       "barber",              ["morgan", "peace", "presidential", "quarter", "half"]),
        ("barber half",       "barber",              ["morgan", "peace", "presidential", "quarter", "dime"]),
        ("kennedy",           "kennedy",             ["morgan", "peace", "barber", "walking liberty", "franklin"]),
        ("franklin",          "franklin",            ["morgan", "peace", "barber", "kennedy"]),
        ("walking liberty",   "walking liberty",     ["morgan", "peace", "barber", "kennedy", "franklin"]),
        ("standing liberty",  "standing liberty",    ["barber", "washington", "statehood"]),
        ("washington",        "washington",          ["standing liberty", "barber quarter"]),
        ("lincoln",           "lincoln",             ["indian cent", "flying eagle", "large cent"]),
        ("indian cent",       "indian",              ["lincoln", "flying eagle", "large cent"]),
        ("flying eagle",      "flying eagle",        ["lincoln", "indian"]),
        ("buffalo",           "buffalo",             ["jefferson", "liberty"]),
        ("jefferson",         "jefferson",           ["buffalo", "liberty"]),
        ("mercury",           "mercury",             ["barber", "roosevelt", "seated"]),
        ("roosevelt",         "roosevelt",           ["mercury", "barber", "seated"]),
        ("seated liberty",    "seated",              ["barber", "morgan", "peace"]),
        ("bust",              "bust",                ["barber", "morgan", "seated"]),
        ("trade dollar",      "trade",               ["morgan", "peace", "seated"]),
        ("commemorative",     "commemorative",       []),
        ("proof",             "proof",               []),
    ]

    @staticmethod
    def _year_in_name(name_lower: str, coin_year: str) -> bool:
        """Return True if coin_year is consistent with any year or range in name_lower."""
        import re as _re
        if not coin_year or not coin_year.isdigit():
            return True  # no year to check — allow
        yr = int(coin_year)
        # Explicit range e.g. "1892-1916"
        for m in _re.finditer(r'(\d{4})\s*[-\u2013]\s*(\d{4})', name_lower):
            if int(m.group(1)) <= yr <= int(m.group(2)):
                return True
        # Single year in name
        years_in_name = [int(y) for y in _re.findall(r'\b(\d{4})\b', name_lower)]
        if years_in_name:
            return yr in years_in_name
        return True  # no year present in name — allow

    @staticmethod
    def _year_matches_node_name(node_name_lower: str, coin_year: str) -> bool:
        """
        Return True if coin_year is compatible with parenthetical year ranges in a Greysheet
        leaf-node name, including open-ended ranges like '(1986–)' or '(2021– )' and multi-part
        ranges like '(2007–2016, 2020)'.
        """
        import re as _re
        if not coin_year or not coin_year.isdigit():
            return True
        yr = int(coin_year)
        paren = _re.search(r"\(([^)]*\d{4}[^)]*)\)", node_name_lower)
        if not paren:
            return True
        span_txt = paren.group(1)
        has_constraint = False
        # Closed ranges: 1878-1921 or 1878–1921
        for m in _re.finditer(r"(\d{4})\s*[-\u2013]\s*(\d{4})", span_txt):
            has_constraint = True
            if int(m.group(1)) <= yr <= int(m.group(2)):
                return True
        # Open-ended ranges: 1986– or 2021-
        for m in _re.finditer(r"(\d{4})\s*[-\u2013]\s*(?!\d)", span_txt):
            has_constraint = True
            if yr >= int(m.group(1)):
                return True
        # Standalone 4-digit years inside parens
        closed_spans = _re.sub(r"\d{4}\s*[-\u2013]\s*\d{0,4}", " ", span_txt)
        single_yrs = [int(x) for x in _re.findall(r"\b(\d{4})\b", closed_spans)]
        if single_yrs:
            has_constraint = True
            if yr in single_yrs:
                return True
        return not has_constraint

    @staticmethod
    def _extract_cand_mint(cand: Dict[str, Any]) -> str:
        """Extract normalized branch mint mark ('', 'P', 'D', 'S', 'O', 'CC', 'W') from collectible."""
        import re as _re
        raw_mm = str(cand.get("MintMark") or cand.get("Mint") or "").strip().upper()
        if raw_mm and raw_mm not in ("NONE", "NULL"):
            return raw_mm
        nm = str(cand.get("Name") or "")
        m = _re.search(r"\b(?:1[789]\d{2}|20\d{2})\s*-\s*(CC|[PDSOW])(?:/[A-Z]+)?\b", nm, _re.IGNORECASE)
        if m:
            return m.group(1).upper()
        return ""

    def validate_match(
        self,
        greysheet_name: str,
        coin_data: Dict[str, Any],
        genai_client: Optional[Any] = None,
        primary_model: Optional[str] = None,
        *,
        node_name: str = "",
    ) -> tuple:  # (is_valid: bool, reason: str)
        """
        Plain-language cross-check: does the Greysheet collectible name make sense
        for this coin?

        Returns (True, "ok") when the match is plausible.
        Returns (False, <reason>) when the match is clearly wrong.

        Checks (in order, no AI required for the first three):
          1. Year consistency
          2. Mint-mark consistency (including Philadelphia vs branch-mint guard)
          3. Series/denomination family cross-check via _SERIES_FAMILIES (using collectible + node context)
          4. Gemini semantic check (optional, only when coin_data has a genai_client)
        """
        import re as _re

        if not primary_model:
            from config import GEMINI_PRO_MODEL
            primary_model = GEMINI_PRO_MODEL

        if not greysheet_name:
            return False, "greysheet_name is empty"

        gs_lower = greysheet_name.lower()
        node_lower = str(node_name or "").lower()
        combined_gs_lower = f"{gs_lower} {node_lower}".strip()
        year = str(coin_data.get("Year") or coin_data.get("year") or "").strip()
        mint = read_mint_mark(coin_data).upper()
        series = str(coin_data.get("Program/Series") or coin_data.get("series") or
                     coin_data.get("ProgramSeries") or "").lower()
        denom = str(coin_data.get("Denomination") or coin_data.get("denomination") or "").lower()
        coin_desc = f"{series} {denom}".strip()

        # ── Check 1: Year ─────────────────────────────────────────────────────
        if not self._year_in_name(gs_lower, year):
            return False, (
                f"Year mismatch: coin is {year} but greysheet name "
                f"'{greysheet_name}' implies a different year."
            )

        # ── Check 2: Mint mark ────────────────────────────────────────────────
        mint_kw_map = {"P": ["philadelphia", "-p "], "D": ["-d "], "S": ["-s "],
                       "O": ["-o "], "CC": ["carson city", "-cc"], "W": ["-w "]}
        explicit_branch_m = _re.search(
            r"\b(?:1[789]\d{2}|20\d{2})\s*-\s*(cc|[pdsow])(?:/[a-z]+)?\b", gs_lower
        )
        cand_explicit_mint = explicit_branch_m.group(1).upper() if explicit_branch_m else ""
        is_range_title = bool(_re.search(r"\d{4}\s*[-\u2013]\s*\d{4}", gs_lower))

        if mint in ("", "P"):
            if cand_explicit_mint and cand_explicit_mint != "P":
                return False, (
                    f"Mint mismatch: coin is Philadelphia/no-mint-mark but greysheet name "
                    f"'{greysheet_name}' is {cand_explicit_mint}."
                )
        elif mint in mint_kw_map:
            for other_mint, other_kws in mint_kw_map.items():
                if other_mint == mint:
                    continue
                if cand_explicit_mint == other_mint or any(kw in gs_lower for kw in other_kws):
                    return False, (
                        f"Mint mismatch: coin is {mint} but greysheet name "
                        f"'{greysheet_name}' appears to be {other_mint}."
                    )
            if not is_range_title and year and year in gs_lower:
                expected_kws = mint_kw_map[mint]
                if cand_explicit_mint != mint and not any(kw in gs_lower for kw in expected_kws):
                    return False, (
                        f"Mint mismatch: coin requires mint '{mint}' but single-issue greysheet name "
                        f"'{greysheet_name}' has no '{mint}' mint mark."
                    )

        # ── Check 2b (AI-8 Founder Decision): Proof-only strike enforcement ──
        if self._is_proof_coin(coin_data) and not self._is_proof_greysheet_name(gs_lower):
            return False, (
                f"Strike mismatch (AI-8): Proof coin requires a Proof (PR/PF) row; "
                f"rejected non-Proof candidate '{greysheet_name}'."
            )

        # ── Check 3: Series family ─────────────────────────────────────────────
        # Greysheet individual collectibles often omit the series word from Name (e.g. '1885 $1 MS'
        # inside leaf node 'Morgan Dollars (1878–1921)'), so check combined_gs_lower for gs_must_have.
        for series_kw, gs_must_have, gs_must_not_have in self._SERIES_FAMILIES:
            if series_kw in coin_desc:
                if gs_must_have and gs_must_have not in combined_gs_lower:
                    return False, (
                        f"Series mismatch: coin is '{series_kw}' but "
                        f"greysheet name '{greysheet_name}' (node '{node_name}') does not contain '{gs_must_have}'."
                    )
                for bad_kw in gs_must_not_have:
                    if bad_kw in gs_lower:
                        return False, (
                            f"Series mismatch: coin is '{series_kw}' but "
                            f"greysheet name '{greysheet_name}' contains '{bad_kw}' — wrong series."
                        )
                    if bad_kw in node_lower and (not gs_must_have or gs_must_have not in node_lower):
                        return False, (
                            f"Series mismatch: coin is '{series_kw}' but "
                            f"greysheet node '{node_name}' contains '{bad_kw}' — wrong series."
                        )
                break  # matched a family, no need to check further

        # ── Check 4: Gemini semantic check (optional) ─────────────────────────
        if genai_client:
            theme = str(coin_data.get("Theme/Subject") or "").strip()
            prompt = (
                f"You are a numismatic expert. Answer ONLY with JSON.\n\n"
                f"Does the Greysheet series name \"{greysheet_name}\" correctly "
                f"describe a coin with these attributes?\n"
                f"  Year: {year}\n"
                f"  Mint Mark: {mint}\n"
                f"  Denomination: {denom}\n"
                f"  Series/Program: {series}\n"
                f"  Theme/Subject: {theme}\n\n"
                f"Return: {{\"match\": true|false, \"reason\": \"<one sentence>\"}}"
            )
            try:
                from config import generate_with_fallback
                from services.gemini_spend_guard import GeminiSpendCapExceeded
                resp = generate_with_fallback(
                    genai_client,
                    [primary_model],
                    contents=prompt,
                    config=types.GenerateContentConfig(
                        response_mime_type="application/json",
                        thinking_config=gemini4_thinking_config(primary_model, "low"),
                    ),
                    feature="pro",
                )
                res = json.loads(resp.text)
                if not res.get("match", True):
                    return False, f"Gemini: {res.get('reason', 'series mismatch')}"
            except GeminiSpendCapExceeded:
                raise
            except Exception as e:
                logger.warning(f"[Greysheet] validate_match Gemini check failed: {e} — skipping AI check")

        return True, "ok"

    @staticmethod
    def _is_proof_coin(coin_data: Dict[str, Any]) -> bool:
        """Return True if coin_data describes a Proof coin (AI-8)."""
        import re as _re
        strike = str(coin_data.get("strike_type") or coin_data.get("Strike Type") or "").lower()
        cond = str(coin_data.get("Condition") or coin_data.get("condition") or
                   coin_data.get("Grade") or coin_data.get("grade") or "").lower()
        series = str(coin_data.get("Program/Series") or coin_data.get("series") or
                     coin_data.get("ProgramSeries") or "").lower()
        theme = str(coin_data.get("Theme/Subject") or coin_data.get("theme_subject") or "").lower()
        variety = str(coin_data.get("Variety") or coin_data.get("variety") or "").lower()
        sku = str(coin_data.get("sku") or coin_data.get("mint_product_id") or "").strip().upper()
        if sku == "26EA":
            return True
        combined = f"{strike} {cond} {series} {theme} {variety}"
        if "proof" in combined:
            return True
        if _re.search(r"\b(?:pr|pf)[\s\-]?\d{1,2}\b", cond):
            return True
        return False

    @staticmethod
    def _is_proof_greysheet_name(gs_lower: str) -> bool:
        """Return True if a Greysheet row name represents a Proof (PR/PF) issue (AI-8)."""
        import re as _re
        if "proof" in gs_lower or "dcam" in gs_lower or "deep cameo" in gs_lower:
            return True
        if _re.search(r"\b(?:pr|pf)(?:[\s\-]?\d{1,2})?\b", gs_lower):
            return True
        return False

    # ── GSID resolution ───────────────────────────────────────────────────────

    def resolve_gsid_hybrid(
        self,
        coin_data: Dict[str, Any],
        genai_client: Optional[Any] = None,
        primary_model: Optional[str] = None,
    ) -> Optional[tuple]:  # (gsid: int, collectible_name: str) or None
        """
        Map a coin to a Greysheet GSID via plain-language matching.

        Returns (gsid, collectible_name) so callers always know *what* the GSID
        represents in human-readable form — not just an opaque integer.

        Priority order:
          1. Fast-path: if coin already has a stored greysheetName that passes
             validate_match(), trust the cached greysheetGsid and return early.
          2. PCGS number exact match.
          3. Gemini picks from denomination-filtered candidates.
          4. Text-score fallback.

        On success, the result is validated with validate_match() before returning.
        If validation fails the candidate is discarded and we return None, letting
        the caller decide whether to retry later.
        """
        if not primary_model:
            from config import GEMINI_PRO_MODEL
            primary_model = GEMINI_PRO_MODEL
        # ── Guardrails ────────────────────────────────────────────────────────
        item_type = str(coin_data.get("item_type") or coin_data.get("Item Type") or
                        coin_data.get("Item_Type") or "").lower()
        if (item_type in ["paper_currency", "medal", "supply"] or
                "medal" in item_type or "paper" in item_type or "supply" in item_type):
            logger.info(f"[Greysheet] Guardrail: item_type='{item_type}' is non-coin. Skipping.")
            return None

        country = str(coin_data.get("Country") or coin_data.get("country") or "").lower().strip()
        if country and country not in ["us", "usa", "united states", "unknown"]:
            logger.info(f"[Greysheet] Guardrail: country='{country}' is non-U.S. Skipping.")
            return None

        # ── Extract coin attributes ───────────────────────────────────────────
        pcgs_number = (coin_data.get("PCGSNo") or coin_data.get("pcgs_number") or
                       coin_data.get("pcgsNo") or coin_data.get("PCGS Number"))
        year        = str(coin_data.get("Year") or coin_data.get("year") or "")
        mint_mark   = read_mint_mark(coin_data).upper()
        denomination = str(coin_data.get("Denomination") or coin_data.get("denomination") or "")
        series      = str(coin_data.get("ProgramSeries") or coin_data.get("programSeries") or
                          coin_data.get("series") or coin_data.get("Program/Series") or "")
        variety     = str(coin_data.get("Variety") or coin_data.get("variety") or "")

        logger.info(
            f"[Greysheet] Resolving: Year={year}, Mint={mint_mark}, "
            f"Denomination={denomination}, Series={series}, PCGS={pcgs_number}"
        )

        # ── Fast-path: cached GSID with validated name ────────────────────────
        cached_gsid = coin_data.get("greysheetGsid")
        cached_name = coin_data.get("greysheetName")
        if cached_gsid and cached_name:
            valid, reason = self.validate_match(cached_name, coin_data, genai_client, primary_model)
            if valid:
                logger.info(
                    f"[Greysheet] Fast-path: cached GSID {cached_gsid} "
                    f"('{cached_name}') passed validation."
                )
                return (int(cached_gsid), cached_name)
            else:
                logger.warning(
                    f"[Greysheet] Fast-path rejected: cached GSID {cached_gsid} "
                    f"('{cached_name}') failed validation — {reason}. Re-resolving."
                )
                # Fall through to full resolution below.

        # ── Step 1: Find leaf nodes by denomination keyword ───────────────────
        leaf_nodes = self.crawl_all_us_leaf_nodes()
        denom_terms = self._normalise_denomination(denomination) if denomination else []

        matched_nodes = []
        denom_lower = denomination.lower()
        primary_kw = None

        if "double eagle" in denom_lower or "twenty" in denom_lower or "$20" in denom_lower:
            primary_kw = "$20"
        elif "half eagle" in denom_lower or "five dollar" in denom_lower or "five dollars" in denom_lower or "$5" in denom_lower:
            primary_kw = "$5"
        elif "quarter eagle" in denom_lower or "two and half" in denom_lower or "$2.5" in denom_lower or "$2.50" in denom_lower:
            primary_kw = "$2.50"
        elif "ten dollar" in denom_lower or "ten dollars" in denom_lower or "$10" in denom_lower:
            primary_kw = "$10"
        elif "three dollar" in denom_lower or "$3" in denom_lower:
            primary_kw = "$3"
        elif "quarter" in denom_lower:
            primary_kw = "quarter"
        elif "dime" in denom_lower:
            primary_kw = "dime"
        elif "nickel" in denom_lower or "five cents" in denom_lower or "5c" in denom_lower:
            primary_kw = "nickel"
        elif "cent" in denom_lower or "penny" in denom_lower or "1c" in denom_lower:
            primary_kw = "cent"
        elif "half dollar" in denom_lower or ("half" in denom_lower and "dollar" in denom_lower):
            primary_kw = "half dollar"
        elif "half cent" in denom_lower:
            primary_kw = "half cent"
        elif "half dime" in denom_lower:
            primary_kw = "half dime"
        elif "dollar" in denom_lower or "$1" in denom_lower or "1$" in denom_lower:
            primary_kw = "dollar"

        if primary_kw:
            for node in leaf_nodes:
                node_name_lower = node["Name"].lower()
                if primary_kw == "half dollar":
                    if "half dollar" in node_name_lower or "halves" in node_name_lower:
                        matched_nodes.append(node)
                elif primary_kw == "dollar":
                    if "half dollar" in node_name_lower or "halves" in node_name_lower:
                        continue
                    if "so-called" in node_name_lower and "so-called" not in series.lower():
                        continue
                    if ("dollar" in node_name_lower or "$1 " in node_name_lower or node_name_lower.startswith("$1")):
                        matched_nodes.append(node)
                elif primary_kw in node_name_lower:
                    matched_nodes.append(node)

        # Fuzzy fallback on series name
        if not matched_nodes:
            logger.info("[Greysheet] No primary keyword match. Trying series-name fuzzy fallback.")
            search_terms = []
            if series:
                search_terms.append(series.lower())
            search_terms.extend(denom_terms)
            for node in leaf_nodes:
                node_name_lower = node["Name"].lower()
                for term in search_terms:
                    if term in node_name_lower or node_name_lower in term:
                        matched_nodes.append(node)
                        break

        # Narrow matched_nodes by strike (Proof vs MS), year span, and series keyword
        # so we fetch only relevant leaf nodes instead of 40+ unrelated denomination buckets.
        if len(matched_nodes) > 1:
            wants_proof = self._is_proof_coin(coin_data)
            strike_filtered = [
                n for n in matched_nodes
                if (", proof" in n["Name"].lower() or "proof &" in n["Name"].lower()) == wants_proof
            ]
            if strike_filtered:
                matched_nodes = strike_filtered

        if len(matched_nodes) > 1 and year and year.isdigit():
            yr_filtered = [
                n for n in matched_nodes
                if self._year_matches_node_name(n["Name"].lower(), year)
            ]
            if yr_filtered:
                matched_nodes = yr_filtered

        if len(matched_nodes) > 1 and series:
            ser_lower = series.lower()
            series_Filter_kws = []
            if "silver eagle" in ser_lower:
                series_Filter_kws.append("silver eagle")
            elif "gold eagle" in ser_lower:
                series_Filter_kws.append("gold eagle")
            elif "gold buffalo" in ser_lower:
                series_Filter_kws.append("gold buffalo")
            else:
                for series_kw, gs_must_have, _ in self._SERIES_FAMILIES:
                    if series_kw in ser_lower and gs_must_have:
                        series_Filter_kws.append(gs_must_have)
                        break
            if series_Filter_kws:
                ser_filtered = [
                    n for n in matched_nodes
                    if any(kw in n["Name"].lower() for kw in series_Filter_kws)
                ]
                if ser_filtered:
                    matched_nodes = ser_filtered

        # ── Step 2: Fetch candidates under matched nodes ──────────────────────
        candidates = []
        for node in matched_nodes:
            node_id = node["Id"]
            node_name = node.get("Name", "")
            logger.info(f"[Greysheet] Fetching collectibles for node: {node_name} (NodeId={node_id})")
            for c in self.get_collectible_by_node(node_id):
                if isinstance(c, dict):
                    candidates.append({**c, "_node_name": node_name})

        if not candidates:
            logger.warning("[Greysheet] No candidate collectibles found.")
            return None

        # ── Step 3: PCGS number exact match ───────────────────────────────────
        if pcgs_number:
            pcgs_str = str(pcgs_number).strip()
            for cand in candidates:
                if str(cand.get("PcgsNumber", "")).strip() == pcgs_str:
                    name = cand["Name"]
                    gsid = cand["Gsid"]
                    valid, reason = self.validate_match(
                        name, coin_data, genai_client, primary_model, node_name=cand.get("_node_name", "")
                    )
                    if valid:
                        logger.info(f"[Greysheet] PCGS match: '{name}' (GSID={gsid})")
                        return (int(gsid), name)
                    logger.warning(f"[Greysheet] PCGS match '{name}' failed validation: {reason}")

        # ── Step 4: Gemini picks from candidates ──────────────────────────────
        if genai_client:
            logger.info(f"[Greysheet] Invoking Gemini to select from {len(candidates)} candidates.")
            candidate_list_str = "".join(
                f"- GSID: {c['Gsid']} | Name: {c['Name']} | Node: {c.get('_node_name', '')} | PCGS No: {c.get('PcgsNumber', 'N/A')}\n"
                for c in candidates[:250]
            )
            theme = str(coin_data.get("Theme/Subject") or "")
            prompt = f"""You are an expert numismatic data mapper. Select the single best Greysheet collectible for this coin.

COIN:
  Year: {year}
  Mint Mark: {mint_mark}
  Denomination: {denomination}
  Series/Program: {series}
  Theme/Subject: {theme}
  Variety: {variety}

CANDIDATES:
{candidate_list_str}

Return ONLY JSON: {{"gsid": <int or null>, "confidence": <0.0-1.0>, "explanation": "<one sentence>"}}
Set gsid to null if no candidate is a good match. Do not output markdown."""
            try:
                from config import generate_with_fallback
                from services.gemini_spend_guard import GeminiSpendCapExceeded
                resp = generate_with_fallback(
                    genai_client,
                    [primary_model],
                    contents=prompt,
                    config=types.GenerateContentConfig(
                        response_mime_type="application/json",
                        thinking_config=gemini4_thinking_config(primary_model, "low"),
                    ),
                    feature="pro",
                )
                res_json = json.loads(resp.text)
                gsid = res_json.get("gsid")
                confidence = res_json.get("confidence", 0.0)
                logger.info(f"[Greysheet AI] Gemini response: {res_json}")
                if gsid and confidence >= 0.7:
                    chosen = next((c for c in candidates if c["Gsid"] == gsid), None)
                    name = chosen["Name"] if chosen else f"GSID {gsid}"
                    chosen_node = chosen.get("_node_name", "") if chosen else ""
                    valid, reason = self.validate_match(
                        name, coin_data, genai_client, primary_model, node_name=chosen_node
                    )
                    if valid:
                        logger.info(f"[Greysheet AI] Validated: '{name}' (GSID={gsid}, confidence={confidence})")
                        return (int(gsid), name)
                    logger.warning(
                        f"[Greysheet AI] Gemini chose GSID {gsid} ('{name}') "
                        f"but validation failed: {reason}. Discarding."
                    )
            except GeminiSpendCapExceeded:
                raise
            except Exception as e:
                logger.error(f"[Greysheet AI] Gemini resolution failed: {e}")

        # ── Step 5: Text-score fallback ───────────────────────────────────────
        logger.info("[Greysheet] Falling back to text-score matching.")
        import re as _re
        name_val  = coin_data.get("Name") or coin_data.get("name")
        theme_val = coin_data.get("Theme/Subject") or coin_data.get("theme")
        cond_val  = str(coin_data.get("Condition") or coin_data.get("condition") or "")
        descriptive_terms = []
        for src in [name_val, theme_val, variety, series]:
            if src:
                descriptive_terms.extend(str(src).lower().replace("&", " ").replace("-", " ").split())
        stop_words = {
            "&", "and", "or", "the", "a", "an", "of", "in", "on", "at", "to", "with",
            "couple", "compact", "dollar", "dollars", "coin", "coins", "half", "quarter", "dime", "cent", "cents",
        }
        descriptive_terms = list(dict.fromkeys(t for t in descriptive_terms if t not in stop_words and len(t) > 2))

        wants_proof = self._is_proof_coin(coin_data)
        coin_desc = f"{name_val or ''} {variety or ''} {theme_val or ''} {series or ''} {denomination or ''} {cond_val}".lower()
        coin_is_set = any(x in coin_desc for x in ["roll", "set", "bag", "box", "case", "folder", "tribute"])
        wants_type = "type" in coin_desc
        wants_variety = bool(variety.strip()) or any(
            k in coin_desc for k in ("vam", "gsa", "repunched", "doubled", "overdate", "zerbe", "chapman")
        )
        wants_pl = bool(_re.search(r"\b(?:dmpl|pl|prooflike|deep\s+mirror)\b", coin_desc))
        norm_target_mint = "" if mint_mark in ("", "P", "NONE") else mint_mark

        scored_candidates: List[Tuple[int, Dict[str, Any]]] = []
        for cand in candidates:
            cand_name = str(cand.get("Name") or "").lower()
            cand_node = str(cand.get("_node_name") or "").lower()
            cand_combined = f"{cand_name} {cand_node}"

            if (cand.get("IsType") or "[type]" in cand_name) and not wants_type:
                continue
            cand_is_set = bool(cand.get("IsSet")) or any(
                x in cand_name for x in ["roll", "set", "bag", "box", "case", "folder", "tribute"]
            )
            if cand_is_set and not coin_is_set:
                continue

            if not wants_proof:
                if self._is_proof_greysheet_name(cand_name):
                    continue
                if _re.search(r"\bsp\b|special\s+strike|zerbe|chapman", cand_name) and not any(
                    k in coin_desc for k in ("sp", "special strike", "zerbe", "chapman")
                ):
                    continue

            # Year guardrail
            if year and year.isdigit():
                cand_years = [int(y) for y in _re.findall(r"\b\d{4}\b", cand_name)]
                if cand_years:
                    range_m = _re.search(r"(\d{4})\s*[-\u2013to\s]+\s*(\d{4})", cand_name)
                    if range_m:
                        if not (int(range_m.group(1)) <= int(year) <= int(range_m.group(2))):
                            continue
                    elif int(year) not in cand_years:
                        continue

            # Strict mint alignment on single-year issues (prevents 1885 matching 1885-CC/O/S!)
            cand_mint_raw = self._extract_cand_mint(cand)
            norm_cand_mint = "" if cand_mint_raw in ("", "P", "NONE") else cand_mint_raw
            is_single_year_row = bool(year and year in cand_name and not _re.search(r"\d{4}\s*[-\u2013]\s*\d{4}", cand_name))
            if is_single_year_row and norm_target_mint != norm_cand_mint:
                continue

            score = 0
            if year and year in cand_name:
                score += 10
            if norm_target_mint == norm_cand_mint:
                score += 15
            for term in descriptive_terms:
                if term in cand_combined:
                    score += 15

            has_variety_marker = any(
                v_kw in cand_name
                for v_kw in (
                    "vam-", "vam ", "gsa hoard", "repunched", "doubled", "pitted",
                    "clashed", "scribbl", "thorn head", "alligator", "gouge", "cud",
                )
            )
            has_pl_marker = bool(_re.search(r"\b(?:dmpl|pl)\b", cand_name))

            if has_variety_marker and not wants_variety:
                score -= 30
            if has_pl_marker and not wants_pl:
                score -= 25
            if not has_variety_marker and not has_pl_marker:
                score += 10

            scored_candidates.append((score, cand))

        scored_candidates.sort(key=lambda item: item[0], reverse=True)
        for best_score, best_cand in scored_candidates[:5]:
            if best_score < 10:
                break
            name = best_cand["Name"]
            gsid = best_cand["Gsid"]
            valid, reason = self.validate_match(
                name,
                coin_data,
                genai_client,
                primary_model,
                node_name=best_cand.get("_node_name", ""),
            )
            if valid:
                logger.info(f"[Greysheet] Text-score match: '{name}' (GSID={gsid}, score={best_score})")
                return (int(gsid), name)
            logger.warning(
                f"[Greysheet] Text-score match '{name}' (GSID={gsid}) "
                f"failed validation: {reason}. Trying next candidate."
            )

        logger.warning("[Greysheet] Could not resolve a validated GSID.")
        return None

    def resolve_coin_with_timeout(
        self,
        year: str,
        denom: str,
        series: str = "",
        subject: str = "",
        mint: str = "",
        timeout_ms: int = 1000,
        *,
        grade: str = "",
        grading_service: str = "",
        has_cac: bool = False,
        designation: str = "",
        condition: str = "",
    ) -> Optional[Dict[str, Any]]:
        """
        Runs GSID resolution with a hard timeout_ms (default 1000ms).
        Performs grade-aware pricing selection (NEVER falling back to row[0] on a
        numeric grade miss). Returns dict with gsid, name, bid, ask, cpg_retail,
        low_usd, high_usd, assumed_grade, grade_match_type, range_basis,
        range_disclosure, designation_note, and as_of_utc, or None on miss/timeout.
        """
        import concurrent.futures
        coin_data = {
            "Year": str(year),
            "Denomination": denom,
            "Program/Series": series,
            "Theme/Subject": subject,
            "Mint Mark": mint,
            "Condition": condition or grade,
        }
        executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)
        future = executor.submit(self.resolve_gsid_hybrid, coin_data)
        try:
            result = future.result(timeout=timeout_ms / 1000.0)
            if result:
                gsid, g_name = result
                pricing = self.get_pricing(gsid)
                as_of_map = getattr(self, "_pricing_as_of", {})
                as_of_utc = as_of_map.get(gsid) or datetime.now(timezone.utc).isoformat()
                selected = select_pricing_for_grade(
                    pricing,
                    grade=grade,
                    grading_service=grading_service,
                    has_cac=has_cac,
                    designation=designation,
                    condition=condition,
                )
                if selected is None:
                    return None
                return {
                    "gsid": gsid,
                    "name": g_name,
                    "bid": selected["bid"],
                    "ask": selected["ask"],
                    "cpg_retail": selected["cpg_retail"],
                    "low_usd": selected["low_usd"],
                    "high_usd": selected["high_usd"],
                    "assumed_grade": selected["assumed_grade"],
                    "grade_match_type": selected["grade_match_type"],
                    "range_basis": selected["range_basis"],
                    "range_disclosure": selected["range_disclosure"],
                    "designation_note": selected["designation_note"],
                    "as_of_utc": as_of_utc,
                }
        except concurrent.futures.TimeoutError:
            future.cancel()
            logger.warning(f"[Greysheet] Resolution timed out after {timeout_ms}ms for {year} {denom} {subject}")
        except Exception as e:
            logger.warning(f"[Greysheet] Resolution exception: {e}")
        finally:
            executor.shutdown(wait=False, cancel_futures=True)
        return None

    def update_async_greysheet_resolution(self, coin_ref, gsid_data: Dict[str, Any]):
        """
        Updates Firestore coin document after async resolution.
        VALUATION OVERWRITE GUARD: Only updates estimated_value if valuation_source is baseline or unmapped,
        preserving user-edited or AI-updated values.
        """
        try:
            doc = coin_ref.get()
            if not doc.exists:
                return
            data = doc.to_dict() or {}
            current_source = data.get("valuation_source", "")

            update_payload = {
                "greysheet_gsid": gsid_data.get("gsid"),
                "greysheet_bid": gsid_data.get("bid"),
                "greysheet_ask": gsid_data.get("ask"),
                "valuation_updated_at": datetime.now(timezone.utc).isoformat()
            }

            if current_source in ["Local Catalog Baseline", "Unmapped – Manual Review Required", "Initial Fallback", ""]:
                cpg_val = gsid_data.get("cpg_retail") or gsid_data.get("ask") or 0.0
                if cpg_val > 0:
                    update_payload["estimated_value"] = float(cpg_val)
                    update_payload["AI Estimated Value"] = f"${cpg_val:.2f}"
                    update_payload["valuation_source"] = "Greysheet Production API (Async Queue)"

            coin_ref.update(update_payload)
            logger.info(f"[Greysheet Async Guard] Updated coin {coin_ref.id} with GSID {gsid_data.get('gsid')}")
        except Exception as e:
            logger.error(f"[Greysheet Async Guard] Failed to update coin: {e}")


_PREFIX_SHELDON_RE = re.compile(
    r"\b(?:(?:PCGS|NGC|CACG|CAC)\s+)?"
    r"(MS|PR|PF|SP|AU|XF|EF|VF|VG|AG|FR|PO|F|G)[-\s]*"
    r"(70|[1-6]\d|[1-9])(?![0-9])",
    re.IGNORECASE,
)

_SERVICE_SHELDON_RE = re.compile(
    r"\b(?:PCGS|NGC|CACG|CAC|GRADE)\s*#?\s*(70|[1-6]\d|[1-9])(?![0-9])",
    re.IGNORECASE,
)

_BARE_SHELDON_RE = re.compile(
    r"^\s*(70|[1-6]\d|[1-9])\s*$",
)


def parse_sheldon_grade(grade_str: Optional[str]) -> Tuple[Optional[int], Optional[str]]:
    """
    Extracts (numeric_sheldon_grade, strike_hint) from strings like 'MS70', 'CAC MS-65',
    'PR 70 DCAM', 'AU58', '69'. Returns (None, None) for descriptive raw strings
    such as 'Uncirculated' or 'Circulated'.
    """
    raw = str(grade_str or "").strip()
    if not raw:
        return (None, None)
    # Reject descriptive-only words unless paired with digits
    if not any(ch.isdigit() for ch in raw):
        return (None, None)
    m = _PREFIX_SHELDON_RE.search(raw)
    if m:
        prefix = (m.group(1) or "").upper()
        num = int(m.group(2))
    else:
        ms = _SERVICE_SHELDON_RE.search(raw)
        if ms:
            prefix = ""
            num = int(ms.group(1))
        else:
            mb = _BARE_SHELDON_RE.match(raw)
            if not mb:
                return (None, None)
            prefix = ""
            num = int(mb.group(1))
    if num < 1 or num > 70:
        return (None, None)
    if prefix in ("PR", "PF"):
        strike = "Proof"
    elif prefix in ("MS", "AU", "XF", "EF", "VF", "VG", "F", "G", "AG", "FR", "PO", "SP"):
        strike = "Business Strike"
    else:
        strike = None
    return (num, strike)


def _parse_pos_float(val: Any) -> float:
    if val is None or val == "":
        return 0.0
    try:
        parsed = float(str(val).replace("$", "").replace(",", "").strip())
        return parsed if parsed > 0 else 0.0
    except (TypeError, ValueError):
        return 0.0


def _flatten_pricing_rows(pricing: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    rows: List[Dict[str, Any]] = []
    for entry in (pricing or []):
        if not isinstance(entry, dict):
            continue
        pdata = entry.get("PricingData")
        if isinstance(pdata, list):
            for r in pdata:
                if isinstance(r, dict):
                    rows.append(r)
        elif "Grade" in entry or "CpgVal" in entry or "GreyVal" in entry:
            rows.append(entry)
    return rows


def select_pricing_for_grade(
    pricing: List[Dict[str, Any]],
    *,
    grade: Optional[str] = None,
    grading_service: Optional[str] = None,
    has_cac: bool = False,
    designation: Optional[str] = None,
    condition: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """
    Grade-aware retail selector (A2, V2, GEM Advisory #1).
    - NEVER falls back to PricingData[0] when a numeric target_grade does not match!
    - For single-point guide retail values, computes ±10% band with explicit disclosure.
    - For raw coins (target_grade is None), aggregates matching condition grade band rows.
    """
    rows = _flatten_pricing_rows(pricing)
    if not rows:
        return None

    target_grade, strike_hint = parse_sheldon_grade(grade)
    if target_grade is None:
        target_grade, strike_hint = parse_sheldon_grade(condition)

    effective_cac = bool(
        has_cac or str(grading_service or "").strip().upper() in ("CAC", "CACG")
    )
    clean_designation = str(designation or "").strip()

    if target_grade is not None:
        grade_rows = []
        for r in rows:
            try:
                r_grade = int(r.get("Grade")) if r.get("Grade") is not None else None
            except (TypeError, ValueError):
                r_grade = None
            if r_grade == target_grade and _parse_pos_float(r.get("CpgVal") or r.get("GreyAskVal")) > 0:
                grade_rows.append(r)

        if not grade_rows:
            return None

        # Prefer exact designation match if present in row metadata
        matched_row = None
        if clean_designation:
            des_lower = clean_designation.lower()
            for r in grade_rows:
                row_des = str(r.get("Designation") or r.get("Label") or "").strip().lower()
                if row_des and des_lower in row_des and bool(r.get("IsCac")) == effective_cac:
                    matched_row = r
                    break

        grade_match_type = "exact_slab" if grading_service else "exact_grade"
        designation_note: Optional[str] = None

        if matched_row is None:
            exact_cac_rows = [r for r in grade_rows if bool(r.get("IsCac")) == effective_cac]
            if exact_cac_rows:
                matched_row = exact_cac_rows[0]
            elif effective_cac:
                # Fallback to non-CAC row of the EXACT same numeric grade with honest note
                base_rows = [r for r in grade_rows if not bool(r.get("IsCac"))]
                matched_row = base_rows[0] if base_rows else grade_rows[0]
                grade_match_type = "cac_base_with_note"
                designation_note = (
                    f"Base MS/PR-{target_grade} guide shown; CAC sticker/holder premiums vary."
                )
            else:
                matched_row = grade_rows[0]

        cpg = _parse_pos_float(matched_row.get("CpgVal"))
        bid = _parse_pos_float(matched_row.get("GreyVal") or matched_row.get("GreyVal1"))
        ask = _parse_pos_float(matched_row.get("GreyAskVal"))
        retail_point = cpg or ask or (round(bid * 1.25, 2) if bid > 0 else 0.0)
        if retail_point <= 0:
            return None

        svc_prefix = str(grading_service or "").strip().upper()
        grade_prefix = "PR" if strike_hint == "Proof" else "MS"
        if target_grade < 60:
            grade_prefix = "Grade "
            assumed_grade = f"{svc_prefix} {target_grade}".strip() if svc_prefix else f"{target_grade}"
        else:
            assumed_grade = (
                f"{svc_prefix} {grade_prefix}{target_grade}".strip()
                if svc_prefix
                else f"{grade_prefix}{target_grade}"
            )

        if clean_designation:
            row_des = str(matched_row.get("Designation") or matched_row.get("Label") or "").strip().lower()
            if not row_des or clean_designation.lower() not in row_des:
                des_note = (
                    f"Guide price is for {assumed_grade}; '{clean_designation}' label premiums "
                    "vary by dealer and are not separately listed."
                )
                designation_note = f"{designation_note} {des_note}".strip() if designation_note else des_note

        pub_low = _parse_pos_float(matched_row.get("CpgLowVal"))
        pub_high = _parse_pos_float(matched_row.get("CpgHighVal"))
        if pub_low > 0 and pub_high > pub_low:
            low_usd = round(pub_low, 2)
            high_usd = round(pub_high, 2)
            range_basis = "published_grade_band"
            range_disclosure = None
        else:
            low_usd = round(retail_point * 0.90, 2)
            high_usd = round(retail_point * 1.10, 2)
            range_basis = "estimated_band_from_single_point"
            range_disclosure = "Estimated ±10% band around guide retail"

        return {
            "bid": bid,
            "ask": ask,
            "cpg_retail": retail_point,
            "low_usd": low_usd,
            "high_usd": high_usd,
            "assumed_grade": assumed_grade,
            "grade_match_type": grade_match_type,
            "range_basis": range_basis,
            "range_disclosure": range_disclosure,
            "designation_note": designation_note,
        }

    # Raw coin condition-band mapping (V3 + E2)
    cond_lower = str(condition or "").strip().lower()
    if any(k in cond_lower for k in ("shiny", "uncirculated", "bu", "mint state")):
        min_g, max_g, band_label = 60, 65, "Raw (Uncirculated MS60–MS65)"
    elif any(k in cond_lower for k in ("light wear", "about uncirculated", "almost uncirculated")) or re.search(r"\bau\b", cond_lower):
        min_g, max_g, band_label = 50, 58, "Raw (Light Wear AU50–AU58)"
    elif any(k in cond_lower for k in ("extremely fine",)) or re.search(r"\b(xf|ef)\b", cond_lower):
        min_g, max_g, band_label = 40, 45, "Raw (Extremely Fine XF40–XF45)"
    elif "very fine" in cond_lower or re.search(r"\bvf\b", cond_lower):
        min_g, max_g, band_label = 20, 35, "Raw (Very Fine VF20–VF35)"
    elif any(k in cond_lower for k in ("worn", "circulated")):
        min_g, max_g, band_label = 12, 50, "Raw (Worn / Circulated F12–AU50)"
    elif any(k in cond_lower for k in ("fine", "very good", "good", "heavy wear")):
        min_g, max_g, band_label = 4, 15, "Raw (Good–Fine G4–F15)"
    else:
        min_g, max_g, band_label = 20, 58, "Raw (Circulated–AU VF20–AU58)"

    band_rows: List[Tuple[int, float, float, float]] = []
    for r in rows:
        if bool(r.get("IsCac")):
            continue
        try:
            g = int(r.get("Grade")) if r.get("Grade") is not None else None
        except (TypeError, ValueError):
            g = None
        if g is None or not (min_g <= g <= max_g):
            continue
        cpg_v = _parse_pos_float(r.get("CpgVal"))
        if cpg_v > 0:
            bid_v = _parse_pos_float(r.get("GreyVal") or r.get("GreyVal1"))
            ask_v = _parse_pos_float(r.get("GreyAskVal"))
            band_rows.append((g, cpg_v, bid_v, ask_v))

    if not band_rows:
        # Modern bullion / MS-only Greysheet tables (e.g. Silver Eagles or unstated condition="")
        # often begin at Grade 60 with zero <60 circulated rows. Fall back to non-CAC MS60–MS65
        # ONLY for non-numeric raw/unstated requests (numeric grade misses already returned None above).
        for r in rows:
            if bool(r.get("IsCac")):
                continue
            try:
                g = int(r.get("Grade")) if r.get("Grade") is not None else None
            except (TypeError, ValueError):
                g = None
            if g is None or not (60 <= g <= 65):
                continue
            cpg_v = _parse_pos_float(r.get("CpgVal"))
            if cpg_v > 0:
                bid_v = _parse_pos_float(r.get("GreyVal") or r.get("GreyVal1"))
                ask_v = _parse_pos_float(r.get("GreyAskVal"))
                band_rows.append((g, cpg_v, bid_v, ask_v))
        if band_rows:
            band_label = "Raw (Mint-State Baseline MS60–MS65; circulated grades not listed)"
        else:
            return None

    cpg_vals = [x[1] for x in band_rows]
    mid_row = band_rows[len(band_rows) // 2]
    if len(cpg_vals) >= 2 and min(cpg_vals) < max(cpg_vals):
        low_usd = round(min(cpg_vals), 2)
        high_usd = round(max(cpg_vals), 2)
        range_basis = "adjacent_grade_rows" if len(cpg_vals) == 2 else "published_grade_band"
        range_disclosure = None
    else:
        single = cpg_vals[0]
        low_usd = round(single * 0.90, 2)
        high_usd = round(single * 1.10, 2)
        range_basis = "estimated_band_from_single_point"
        range_disclosure = "Estimated ±10% band around guide retail"

    return {
        "bid": mid_row[2],
        "ask": mid_row[3],
        "cpg_retail": round(sum(cpg_vals) / len(cpg_vals), 2),
        "low_usd": low_usd,
        "high_usd": high_usd,
        "assumed_grade": band_label,
        "grade_match_type": "raw_grade_band",
        "range_basis": range_basis,
        "range_disclosure": range_disclosure,
        "designation_note": None,
    }


def lookup_greysheet_value(
    coin_data: Dict[str, Any],
    db: Optional[firestore.Client] = None,
) -> Optional[Dict[str, Any]]:
    """
    Grade-aware Greysheet value wrapper for post-commit enrichment (fixes main.py:3894).
    Supports both Title Case and camelCase coin document keys.
    """
    if not isinstance(coin_data, dict):
        return None
    year = str(coin_data.get("Year") or coin_data.get("year") or "").strip()
    denom = str(coin_data.get("Denomination") or coin_data.get("denomination") or "").strip()
    if not year or not denom:
        return None
    series = str(
        coin_data.get("Program/Series")
        or coin_data.get("program_series")
        or coin_data.get("series")
        or ""
    ).strip()
    subject = str(
        coin_data.get("Theme/Subject")
        or coin_data.get("theme_subject")
        or coin_data.get("subject")
        or ""
    ).strip()
    mint = str(coin_data.get("Mint Mark") or coin_data.get("mint_mark") or "").strip()
    grade = str(coin_data.get("grade") or coin_data.get("Grade") or "").strip()
    condition = str(coin_data.get("Condition") or coin_data.get("condition") or "").strip()
    grading_service = str(
        coin_data.get("grading_service") or coin_data.get("Grading Service") or ""
    ).strip()
    has_cac = bool(coin_data.get("has_cac") or coin_data.get("hasCac") or False)
    designation = str(coin_data.get("designation") or coin_data.get("Designation") or "").strip()

    service = GreysheetService(db=db)
    return service.resolve_coin_with_timeout(
        year=year,
        denom=denom,
        series=series,
        subject=subject,
        mint=mint,
        timeout_ms=2500,
        grade=grade,
        grading_service=grading_service,
        has_cac=has_cac,
        designation=designation,
        condition=condition,
    )


