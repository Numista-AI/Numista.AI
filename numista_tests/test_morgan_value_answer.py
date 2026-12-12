"""
test_morgan_value_answer.py
---------------------------
Comprehensive backend regression suite for VALUE-ANSWER-FIX v1.1 (02b9c1d6).
Covers all 17 backend specs (T01-T10, T10b, T13-T18) with strictly synthetic
fixtures (V7: zero Greysheet prices, zero GSIDs, zero Greysheet URLs, zero PII).
"""

from __future__ import annotations

import io
import json
import os
import sys
import time
from datetime import datetime, timezone
from unittest.mock import MagicMock

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "numista_backend"))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import main  # noqa: E402
import routes.morgan_routes as morgan_routes  # noqa: E402
import routes.valuation_routes as valuation_routes  # noqa: E402
import services.gemini_spend_guard as spend_guard  # noqa: E402
import services.greysheet_service as gs_mod  # noqa: E402
from services.greysheet_service import (  # noqa: E402
    GreysheetService,
    lookup_greysheet_value,
    parse_sheldon_grade,
    select_pricing_for_grade,
)
from services.morgan_valuation_service import (  # noqa: E402
    CoinValueQuery,
    value_coin,
)

client = TestClient(main.app)

SYNTH_SPOT = {
    "Gold": 2000.0,
    "Silver": 30.0,
    "Platinum": 900.0,
    "Palladium": 900.0,
    "status": "live",
    "is_fallback": False,
    "as_of_utc": "2026-12-10T12:00:00+00:00",
    "source": "Live Market Spot",
}

SYNTH_PRICING_TABLE = [
    {
        "PricingData": [
            {"Grade": 20, "CpgVal": "25.00", "GreyVal": "18.00", "GreyAskVal": "22.00", "IsCac": False},
            {"Grade": 50, "CpgVal": "50.00", "GreyVal": "38.00", "GreyAskVal": "44.00", "IsCac": False},
            {"Grade": 58, "CpgVal": "70.00", "GreyVal": "52.00", "GreyAskVal": "60.00", "IsCac": False},
            {"Grade": 63, "CpgVal": "100.00", "GreyVal": "80.00", "GreyAskVal": "90.00", "IsCac": False},
            {"Grade": 69, "CpgVal": "110.00", "GreyVal": "85.00", "GreyAskVal": "95.00", "IsCac": False},
            {"Grade": 70, "CpgVal": "150.00", "GreyVal": "120.00", "GreyAskVal": "135.00", "IsCac": False},
            {"Grade": 70, "CpgVal": "200.00", "GreyVal": "160.00", "GreyAskVal": "180.00", "IsCac": True},
        ]
    }
]


class _FakeSnap:
    def __init__(self, data: dict | None):
        self._data = data
        self.exists = data is not None

    def to_dict(self):
        return dict(self._data) if self._data is not None else None


class _FakeDocRef:
    def __init__(self, store: dict, path: str):
        self._store = store
        self._path = path

    def get(self, transaction=None):
        return _FakeSnap(self._store.get(self._path))

    def set(self, data: dict, merge: bool = False):
        cur = dict(self._store.get(self._path) or {}) if merge else {}
        for k, v in data.items():
            # Handle firestore.Increment sentinel cleanly
            if hasattr(v, "value"):
                cur[k] = (cur.get(k) or 0) + v.value
            else:
                cur[k] = v
        self._store[self._path] = cur


class _FakeColRef:
    def __init__(self, store: dict, prefix: str):
        self._store = store
        self._prefix = prefix

    def document(self, doc_id: str):
        return _FakeDocRef(self._store, f"{self._prefix}/{doc_id}")


class _FakeTxn:
    def get(self, ref):
        return ref.get()

    def set(self, ref, payload, merge=False):
        ref.set(payload, merge=merge)


class _FakeFirestore:
    def __init__(self, initial: dict | None = None):
        self.store = dict(initial or {})

    def collection(self, name: str):
        class _Chain:
            def __init__(self, store, path):
                self._store = store
                self._path = path

            def document(self, doc_id: str):
                p = f"{self._path}/{doc_id}"
                return _DocNode(self._store, p)

        class _DocNode(_FakeDocRef):
            def collection(self, sub: str):
                return _Chain(self._store, f"{self._path}/{sub}")

        return _Chain(self.store, name)

    def transaction(self):
        return _FakeTxn()


@pytest.fixture(autouse=True)
def _clean_overrides(monkeypatch):
    spend_guard.reset_spend_warn_memos_for_testing()
    monkeypatch.setattr(morgan_routes, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(morgan_routes, "_enforce_signed_in_valuation_cap", lambda *a, **kw: {"uid": "u1"})
    monkeypatch.setattr(morgan_routes, "_check_and_increment_rate_cap", lambda *a, **kw: None)
    monkeypatch.setattr(morgan_routes, "_record_copilot_telemetry", lambda *a, **kw: None)
    monkeypatch.setattr(valuation_routes, "get_live_spot_prices_with_meta", lambda *a, **kw: dict(SYNTH_SPOT))
    import services.morgan_valuation_service as mvs
    monkeypatch.setattr(mvs, "get_live_spot_prices_with_meta", lambda *a, **kw: dict(SYNTH_SPOT))
    yield


def _stub_gs(monkeypatch, grade_price_override=None):
    def _fake_resolve(self, year, denom, series="", subject="", mint="", timeout_ms=1000, **kw):
        pricing = grade_price_override if grade_price_override is not None else SYNTH_PRICING_TABLE
        sel = select_pricing_for_grade(
            pricing,
            grade=kw.get("grade"),
            grading_service=kw.get("grading_service"),
            has_cac=bool(kw.get("has_cac")),
            designation=kw.get("designation"),
            condition=kw.get("condition"),
        )
        if sel is None:
            return None
        return {
            "gsid": 1,
            "name": f"{year} {denom}",
            **sel,
            "as_of_utc": "2026-12-10T12:00:00+00:00",
        }

    monkeypatch.setattr(GreysheetService, "resolve_coin_with_timeout", _fake_resolve)


# T01: Copilot value intent (typed) — stated grade vs raw unstated E2
def test_t01_copilot_value_intent_stated_and_raw(monkeypatch):
    _stub_gs(monkeypatch)
    fake_db = _FakeFirestore()
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    # Stated grade ASE -> collector value + melt FIRST, add AFTER
    resp = client.post(
        "/api/morgan/copilot",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert len(data["valuations"]) == 1
    v = data["valuations"][0]
    assert v["status"] == "valued"
    assert v["collector_value"]["low_usd"] == 135.0
    assert v["collector_value"]["high_usd"] == 165.0
    assert v["collector_value"]["source_label"] == "Numista Market Price Guide (Retail)"
    assert v["melt_value"]["troy_oz"] == 1.0
    assert v["melt_value"]["amount_usd"] == 30.0
    assert data["response"].index("Estimated Collector Value") < data["response"].index("add this coin to your collection")
    assert "GreyVal" not in data["response"]

    # Raw unstated 1949-D Franklin half -> E2 Turn-1 needs_condition + 0.36169 oz melt
    resp_raw = client.post(
        "/api/morgan/copilot",
        json={"query": "how much is a 1949-D Franklin half worth"},
    )
    assert resp_raw.status_code == 200
    raw_data = resp_raw.json()
    vr = raw_data["valuations"][0]
    assert vr["status"] == "needs_condition"
    assert vr["collector_value"] is None
    assert vr["melt_value"]["troy_oz"] == 0.36169
    assert len(vr["condition_options"]) == 4


# T02: Copilot follow-up memory with photo_bytes stripped
def test_t02_copilot_followup_memory(monkeypatch):
    _stub_gs(monkeypatch)
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    history = [
        {"role": "user", "content": "what is this worth?", "photo_bytes": [1, 2, 3, 4]},
        {
            "role": "assistant",
            "content": "2025 American Silver Eagle CAC MS70",
            "coin_context": {
                "year": "2025",
                "denomination": "Dollar",
                "program_series": "American Silver Eagle",
                "grading_service": "CAC",
                "grade": "MS70",
                "has_cac": True,
                "is_slabbed": True,
                "is_silver": True,
            },
        },
    ]
    resp = client.post(
        "/api/morgan/copilot",
        json={"query": "What if it were MS69?", "chat_history": history},
    )
    assert resp.status_code == 200
    data = resp.json()
    v = data["valuations"][0]
    assert v["status"] == "valued"
    assert "69" in v["collector_value"]["assumed_grade"]
    assert v["collector_value"]["low_usd"] == 99.0
    assert v["collector_value"]["high_usd"] == 121.0


# T03: Reachability guard — deterministic plan never hijacks value queries
def test_t03_reachability_guard_does_not_hijack_value(monkeypatch):
    _stub_gs(monkeypatch)
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(morgan_routes, "genai_client", None)
    monkeypatch.setattr(
        morgan_routes,
        "_deterministic_copilot_plan",
        lambda q, s: {"response": "NAV_HIJACK", "actions": []},
    )
    resp = client.post(
        "/api/morgan/copilot",
        json={"query": "what is a 1949-D Franklin half worth"},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["response"] != "NAV_HIJACK"
    assert data["valuations"][0]["status"] == "needs_condition"


# T04: Group photo slab extraction (AAR Coin #1 synthetic CAC MS70 FDOD)
def test_t04_group_photo_slab_extraction(monkeypatch):
    _stub_gs(monkeypatch)
    monkeypatch.setattr(main, "_authenticate_request", lambda *a, **kw: "tester@numista.ai")
    monkeypatch.setattr(main, "_upload_to_gcs", lambda *a, **kw: "https://storage.example/test.jpg")
    monkeypatch.setattr(main, "_enforce_valuation_rate_cap", lambda *a, **kw: {"uid": "u1"})
    monkeypatch.setattr(main, "db", _FakeFirestore())

    import services.morgan_valuation_service as mvs
    mock_resp = MagicMock()
    mock_resp.text = json.dumps({
        "coins": [{
            "index": 1,
            "year": "2025",
            "denomination": "Dollar",
            "program_series": "American Silver Eagle",
            "theme_subject": "Walking Liberty",
            "mint_mark": "W",
            "is_slabbed": True,
            "grading_service": "CAC",
            "grade": "MS70",
            "designation": "First Day of Delivery",
            "has_cac": True,
            "cert_number": "000000.70/000000001",
            "condition": "MS70",
            "side_visible": "obverse",
            "metal_content": "99.9% Silver",
            "is_silver": True,
            "is_gold": False,
        }],
        "appears_grouped": False,
        "coin_count": 1,
    })
    mock_client = MagicMock()
    mock_client.models.generate_content.return_value = mock_resp
    monkeypatch.setattr(main, "genai_client", mock_client)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    files = {"image": ("ase.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    resp = client.post("/api/identify_group_photo", files=files, data={"user_email": "tester@numista.ai"})
    assert resp.status_code == 200
    body = resp.json()
    v = body["valuations"][0]
    assert v["slab_details"]["grading_service"] == "CAC"
    assert v["slab_details"]["grade"] == "MS70"
    assert v["slab_details"]["designation"] == "First Day of Delivery"
    assert v["collector_value"]["low_usd"] == 180.0
    assert v["collector_value"]["high_usd"] == 220.0
    assert "First Day of Delivery" in body["morgan_reply"]
    assert body["morgan_reply"].index("Estimated Collector Value") < body["morgan_reply"].index("add this coin")


# T05: Photo message parameter is read and preserved
def test_t05_photo_message_preserved(monkeypatch):
    _stub_gs(monkeypatch)
    monkeypatch.setattr(main, "_authenticate_request", lambda *a, **kw: "tester@numista.ai")
    monkeypatch.setattr(main, "_upload_to_gcs", lambda *a, **kw: "https://storage.example/test.jpg")
    monkeypatch.setattr(main, "_enforce_valuation_rate_cap", lambda *a, **kw: {"uid": "u1"})
    monkeypatch.setattr(main, "db", _FakeFirestore())

    import services.morgan_valuation_service as mvs
    captured_prompts = []
    mock_resp = MagicMock()
    mock_resp.text = json.dumps({
        "coins": [{
            "index": 1,
            "year": "2025",
            "denomination": "Dollar",
            "program_series": "American Silver Eagle",
            "is_slabbed": True,
            "grading_service": "CAC",
            "grade": "MS70",
            "has_cac": True,
            "is_silver": True,
        }],
        "coin_count": 1,
    })

    def _gen(**kwargs):
        captured_prompts.append(str(kwargs.get("contents")))
        return mock_resp

    mock_client = MagicMock()
    mock_client.models.generate_content.side_effect = _gen
    monkeypatch.setattr(main, "genai_client", mock_client)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    files = {"image": ("ase.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    resp = client.post(
        "/api/identify_group_photo",
        files=files,
        data={"user_email": "tester@numista.ai", "message": "what's this worth?"},
    )
    assert resp.status_code == 200
    assert any("what's this worth?" in p for p in captured_prompts)
    assert "Estimated Collector Value" in resp.json()["morgan_reply"]


# T06: Zero invented values & honest failure (V4, V5)
def test_t06_zero_invented_values_honest_failure(monkeypatch):
    monkeypatch.setattr(GreysheetService, "resolve_coin_with_timeout", lambda *a, **kw: None)

    silver_res = value_coin(
        CoinValueQuery(
            year="1951",
            denomination="Half Dollar",
            program_series="Franklin Half Dollars",
            condition="Circulated",
            metal_content="90% Silver",
            is_silver=True,
        ),
        spot_meta=SYNTH_SPOT,
    )
    assert silver_res.collector_value is None
    assert silver_res.unconfirmed is True
    assert silver_res.status == "melt_only"
    assert silver_res.melt_value is not None
    assert silver_res.melt_value.amount_usd == round(30.0 * 0.36169, 2)

    clad_res = value_coin(
        CoinValueQuery(
            year="2024",
            denomination="Quarter Dollar",
            condition="Circulated",
            metal_content="Cupro-Nickel Clad",
            is_silver=False,
            is_gold=False,
        ),
        spot_meta=SYNTH_SPOT,
    )
    assert clad_res.collector_value is None
    assert clad_res.melt_value is None
    assert clad_res.unconfirmed is True
    assert clad_res.status == "unconfirmed"


# T07: Grade-aware Greysheet resolver (A2) — NEVER silently returns row[0]
def test_t07_grade_aware_resolver_never_row0():
    ms70_cac = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="MS70", grading_service="CAC", has_cac=True)
    ms70_base = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="MS70", grading_service="PCGS", has_cac=False)
    ms69 = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="MS69", grading_service="PCGS")
    au50 = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="AU50")
    missing = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="MS68", grading_service="PCGS")
    raw_band = select_pricing_for_grade(SYNTH_PRICING_TABLE, condition="Circulated")

    assert ms70_cac["cpg_retail"] == 200.0
    assert ms70_base["cpg_retail"] == 150.0
    assert ms69["cpg_retail"] == 110.0
    assert au50["cpg_retail"] == 50.0
    assert missing is None  # Critical A2: NEVER falls back to row[0]!
    assert raw_band["low_usd"] == 25.0 and raw_band["high_usd"] == 50.0
    assert parse_sheldon_grade("Uncirculated") == (None, None)


# T08: Side Finding #1 lookup_greysheet_value import & execution
def test_t08_lookup_greysheet_value_import_and_exec(monkeypatch):
    _stub_gs(monkeypatch)
    res = lookup_greysheet_value(
        {
            "Year": "2025",
            "Denomination": "Dollar",
            "Program/Series": "American Silver Eagle",
            "Grading Service": "CAC",
            "grade": "MS70",
            "hasCac": True,
        }
    )
    assert res is not None
    assert res["cpg_retail"] == 200.0


# T09: Side Finding #2 spot price guard (stale cache labeled; HTTP 503 when unavailable)
def test_t09_spot_prices_no_silent_defaults(monkeypatch):
    # (a) Valid <=24h stale cache when yfinance raises
    old_ts = datetime.now(timezone.utc).timestamp() - 3600
    stale_db = _FakeFirestore({
        "config/spot_prices": {
            "prices": {"Gold": 2200.0, "Silver": 28.0, "Platinum": 950.0, "Palladium": 950.0},
            "updated_at": old_ts,
            "as_of_utc": "2026-12-10T11:00:00+00:00",
        }
    })
    monkeypatch.setattr(valuation_routes, "db", stale_db)
    monkeypatch.setattr(valuation_routes.yf, "Ticker", MagicMock(side_effect=RuntimeError("feed down")))
    monkeypatch.undo()  # keep real get_live_spot_prices_with_meta for this test!
    # Re-apply only stale_db & yf mock
    monkeypatch.setattr(valuation_routes, "db", stale_db)
    monkeypatch.setattr(valuation_routes.yf, "Ticker", MagicMock(side_effect=RuntimeError("feed down")))

    resp_stale = client.get("/api/spot_prices")
    assert resp_stale.status_code == 200
    js = resp_stale.json()
    assert js["status"] == "stale_cache"
    assert js["is_fallback"] is True
    assert js["Silver"] == 28.0

    # (b) Empty cache + yfinance down -> HTTP 503 (NEVER 3100/35/1000!)
    monkeypatch.setattr(valuation_routes, "db", _FakeFirestore())
    resp_503 = client.get("/api/spot_prices")
    assert resp_503.status_code == 503
    assert resp_503.json()["detail"]["error"] == "spot_prices_unavailable"


# T10: Signed-in rate cap & AI Spend Stop cutoff
def test_t10_signed_in_rate_cap_and_spend_stop(monkeypatch):
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(
        morgan_routes,
        "_enforce_signed_in_valuation_cap",
        MagicMock(side_effect=HTTPException(status_code=429, detail={"message": "Daily limit reached"})),
    )
    r_cap = client.post("/api/morgan/copilot", json={"query": "What is a 2025 ASE MS70 worth?"})
    assert r_cap.status_code == 200
    assert r_cap.json()["status"] == "cap_reached"
    assert r_cap.json()["tokens_billed"] == 0

    monkeypatch.setattr(
        morgan_routes,
        "check_ai_spend_allowed",
        MagicMock(side_effect=spend_guard.AISpendStopError()),
    )
    r_stop = client.post("/api/morgan/copilot", json={"query": "What is a 2025 ASE MS70 worth?"})
    assert r_stop.status_code == 200
    assert r_stop.json()["status"] == "spend_stopped"
    assert r_stop.json()["tokens_billed"] == 0


# T10b: AAR Raw Coins (E2) & Reverse-Only Morgan (V3)
def test_t10b_aar_raw_franklins_and_morgan_reverse_only(monkeypatch):
    _stub_gs(monkeypatch)
    # 1949-D & 1951 raw Franklins -> E2 Turn 1 needs_condition + 0.36169 oz melt
    r49 = value_coin(
        CoinValueQuery(
            year="1949",
            denomination="Half Dollar",
            mint_mark="D",
            program_series="Franklin Half Dollars",
            condition="Raw",
            metal_content="90% Silver",
            is_silver=True,
        ),
        spot_meta=SYNTH_SPOT,
    )
    assert r49.status == "needs_condition"
    assert r49.collector_value is None
    assert r49.melt_value.troy_oz == 0.36169

    # Morgan reverse-only -> melt shown, zero invented collector range, asks for obverse
    rev_morgan = value_coin(
        CoinValueQuery(
            year="",
            denomination="Dollar",
            program_series="Morgan Dollar",
            side_visible="reverse",
            metal_content="90% Silver",
            is_silver=True,
        ),
        spot_meta=SYNTH_SPOT,
    )
    assert rev_morgan.status == "melt_only"
    assert rev_morgan.collector_value is None
    assert rev_morgan.melt_value.troy_oz == 0.77344
    assert "obverse" in (rev_morgan.follow_up_question or "").lower()


# T13: Neon -> Hydrogen D11 outage fallback
def test_t13_neon_to_hydrogen_fallback(monkeypatch):
    import services.morgan_valuation_service as mvs

    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    calls = []
    ok_resp = MagicMock()
    ok_resp.text = "{}"
    ok_resp.usage_metadata = MagicMock(prompt_token_count=10, candidates_token_count=5)

    def _gen(model, contents, config):
        calls.append(model)
        if model == "gemini-4-neon":
            raise RuntimeError("503 Service Unavailable")
        return ok_resp

    fake_client = MagicMock()
    fake_client.models.generate_content.side_effect = _gen

    resp, used_model, disclosure = mvs.call_neon_with_hydrogen_fallback(
        fake_client,
        ["hello"],
        db_client=_FakeFirestore(),
        route="/api/morgan/copilot",
    )
    assert calls == ["gemini-4-neon", "gemini-4-hydrogen"]
    assert used_model == "gemini-4-hydrogen"
    assert disclosure is not None
    assert "backup helper" in disclosure
    assert "model" not in disclosure.lower()


# T14: History payload sanitizer strips photo_bytes and caps length
def test_t14_history_sanitizer_strips_photo_bytes():
    huge_hist = [
        {"role": "user", "content": "x" * 600, "photo_bytes": list(range(5000))},
        {"role": "assistant", "content": "ok", "coin_context": {"year": "2025", "denomination": "Dollar"}},
    ]
    formatted, ctx = morgan_routes._format_safe_chat_history(huge_hist)
    assert "photo_bytes" not in formatted
    assert len(formatted) <= 2400
    assert ctx["year"] == "2025"


# T15: E1 Signed-out rough value preview (typed & photo without auth token)
def test_t15_signed_out_rough_value_preview_typed_and_photo(monkeypatch):
    _stub_gs(monkeypatch)
    fake_db = _FakeFirestore()
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    # Confirm authenticated routes still stay OUT of _PUBLIC_PATHS
    assert "/api/morgan/copilot" not in main._PUBLIC_PATHS
    assert "/api/identify_group_photo" not in main._PUBLIC_PATHS
    assert "/api/public/morgan/value_preview" in main._PUBLIC_PATHS
    assert "/api/public/morgan/photo_value_preview" in main._PUBLIC_PATHS

    # Typed public preview works without Bearer token
    r_typed = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "203.0.113.10"},
    )
    assert r_typed.status_code == 200
    dt = r_typed.json()
    assert dt["is_signed_out_preview"] is True
    assert dt["remaining_anonymous_previews"] == 2
    assert dt["valuations"][0]["can_add_to_collection"] is False
    assert dt["valuations"][0]["collector_value"]["low_usd"] == 135.0
    assert "Sign in free" in dt["response"]

    # Photo public preview works without Bearer token & performs zero GCS writes
    import services.morgan_valuation_service as mvs
    mock_resp = MagicMock()
    mock_resp.text = json.dumps({
        "coins": [{
            "index": 1,
            "year": "2025",
            "denomination": "Dollar",
            "program_series": "American Silver Eagle",
            "is_slabbed": True,
            "grading_service": "CAC",
            "grade": "MS70",
            "designation": "First Day of Delivery",
            "has_cac": True,
            "is_silver": True,
        }],
        "coin_count": 1,
    })
    mock_client = MagicMock()
    mock_client.models.generate_content.return_value = mock_resp
    monkeypatch.setattr(morgan_routes, "genai_client", mock_client)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    files = {"image": ("ase.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    r_photo = client.post(
        "/api/public/morgan/photo_value_preview",
        files=files,
        data={"message": "what's this worth?"},
        headers={"X-Forwarded-For": "203.0.113.10"},
    )
    assert r_photo.status_code == 200
    dp = r_photo.json()
    assert dp["is_signed_out_preview"] is True
    assert dp["can_add_to_collection"] is False
    assert dp["remaining_anonymous_previews"] == 1
    assert dp["valuations"][0]["collector_value"]["low_usd"] == 180.0


# T16: E1 Anonymous rate limits, XFF anti-spoofing, fail-closed 429, & Spend Stop
def test_t16_anonymous_rate_caps_xff_antispoof_and_spend_stop(monkeypatch):
    _stub_gs(monkeypatch)
    fake_db = _FakeFirestore()
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    # 3 allowed lookups, forging leading XFF IP cannot bypass LAST XFF IP (198.51.100.42)
    for idx, spoof in enumerate(["1.1.1.1", "2.2.2.2", "3.3.3.3"]):
        r = client.post(
            "/api/public/morgan/value_preview",
            json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
            headers={"X-Forwarded-For": f"{spoof}, 198.51.100.42"},
        )
        assert r.status_code == 200
        assert r.json()["remaining_anonymous_previews"] == 2 - idx

    # 4th attempt from same LAST IP fails with HTTP 429
    r4 = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "9.9.9.9, 198.51.100.42"},
    )
    assert r4.status_code == 429
    assert "Sign in free" in r4.json()["detail"]["message"] or "sign in free" in r4.json()["detail"]["message"]

    # AI Spend Stop halts anonymous calls with 0 Gemini tokens billed
    monkeypatch.setattr(
        morgan_routes,
        "check_ai_spend_allowed",
        MagicMock(side_effect=spend_guard.AISpendStopError()),
    )
    r_stop = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "203.0.113.99"},
    )
    assert r_stop.status_code == 200
    assert r_stop.json()["status"] == "spend_stopped"
    assert r_stop.json()["tokens_billed"] == 0


# T17: E2 Raw-coin condition-first 2-turn flow
def test_t17_e2_raw_coin_condition_first_2_turn(monkeypatch):
    _stub_gs(monkeypatch)
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    # Turn 1: raw unstated condition
    r1 = client.post(
        "/api/morgan/copilot",
        json={"query": "how much is a 1949-D Franklin half worth"},
    )
    assert r1.status_code == 200
    d1 = r1.json()
    assert d1["valuations"][0]["status"] == "needs_condition"
    assert d1["valuations"][0]["collector_value"] is None
    assert d1["valuations"][0]["melt_value"]["troy_oz"] == 0.36169

    # Turn 2: condition selected using coin_context from Turn 1
    r2 = client.post(
        "/api/morgan/copilot",
        json={
            "query": "Light Wear (AU)",
            "chat_history": [
                {"role": "user", "content": "how much is a 1949-D Franklin half worth"},
                {"role": "assistant", "content": d1["response"], "coin_context": d1["coin_context"]},
            ],
        },
    )
    assert r2.status_code == 200
    d2 = r2.json()
    v2 = d2["valuations"][0]
    assert v2["status"] == "valued"
    assert "AU50" in v2["collector_value"]["assumed_grade"]
    assert v2["collector_value"]["low_usd"] == 50.0
    assert v2["collector_value"]["high_usd"] == 70.0


# T18: GEM Advisories #1 (±10% disclosure) & #2 (real Firestore-backed spend guard, aligned with 3aa76e14)
def test_t18_gem_advisories_single_point_band_and_real_spend_guard(monkeypatch, caplog):
    import logging

    caplog.set_level(logging.CRITICAL)

    # (a) Single-point CpgVal emits range_basis & explicit ±10% disclosure
    sel = select_pricing_for_grade(SYNTH_PRICING_TABLE, grade="MS70", grading_service="CAC", has_cac=True)
    assert sel["range_basis"] == "estimated_band_from_single_point"
    assert sel["range_disclosure"] == "Estimated ±10% band around guide retail"
    assert sel["low_usd"] == 180.0 and sel["high_usd"] == 220.0

    # (b) Hard-max clamps & malformed env rejection (3aa76e14 N1)
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "999")
    monkeypatch.setenv("GEMINI_SPEND_MONTHLY_CAP_USD", "999")
    assert spend_guard.cap_usd() == 25.0
    assert spend_guard.monthly_cap_usd() == 250.0
    assert spend_guard.alert_usd() == 20.0
    assert spend_guard.monthly_alert_usd() == 200.0

    for bad_val in ("nan", "inf", "-5", "not-a-number"):
        monkeypatch.setenv("GEMINI_SPEND_CAP_USD", bad_val)
        assert spend_guard.cap_usd() == 25.0

    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "10.0")
    assert spend_guard.cap_usd() == 10.0
    assert spend_guard.alert_usd() == 8.0
    monkeypatch.delenv("GEMINI_SPEND_CAP_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_MONTHLY_CAP_USD", raising=False)

    # (c) Real Firestore-backed spend guard on _finops/gemini_spend/{days_et,months_et}
    fixed_now = datetime(2026, 12, 10, 17, 0, 0, tzinfo=timezone.utc)
    day_k, month_k = spend_guard._et_date_keys(fixed_now)
    db_real = _FakeFirestore()

    # $21/day triggers GEMINI_SPEND_GUARD_ALERT; +$4.50 -> $25.50 trips GEMINI_SPEND_GUARD_TRIPPED
    spend_guard.record_ai_spend(db_real, model_name="gemini-4-neon", input_tokens=0, output_tokens=0, cost_usd=21.00, now_utc=fixed_now)
    ok = spend_guard.check_ai_spend_allowed(db_real, route="/test", now_utc=fixed_now)
    assert ok["daily_usd"] == 21.00
    assert "_finops/gemini_spend/days_et/" + day_k in db_real.store
    assert "_finops/gemini_spend/months_et/" + month_k in db_real.store
    assert "event=GEMINI_SPEND_GUARD_ALERT" in caplog.text

    spend_guard.record_ai_spend(db_real, model_name="gemini-4-neon", input_tokens=0, output_tokens=0, cost_usd=4.50, now_utc=fixed_now)
    with pytest.raises(spend_guard.GeminiSpendCapExceeded) as exc_d:
        spend_guard.check_ai_spend_allowed(db_real, route="/test", now_utc=fixed_now)
    assert exc_d.value.scope == "daily"
    assert exc_d.value.reason == "cap"
    assert "event=GEMINI_SPEND_GUARD_TRIPPED" in caplog.text

    # (d) Monthly cap ($250) takes precedence over daily cap & emits GEMINI_SPEND_GUARD_MONTHLY_*
    caplog.clear()
    db_both = _FakeFirestore({
        f"_finops/gemini_spend/days_et/{day_k}": {"total_usd": 30.0},
        f"_finops/gemini_spend/months_et/{month_k}": {"total_usd": 250.50},
    })
    with pytest.raises(spend_guard.GeminiSpendCapExceeded) as exc_m:
        spend_guard.check_ai_spend_allowed(db_both, route="/test", now_utc=fixed_now)
    assert exc_m.value.scope == "monthly"
    assert exc_m.value.reason == "monthly_cap"
    assert "event=GEMINI_SPEND_GUARD_MONTHLY_ALERT" in caplog.text
    assert "event=GEMINI_SPEND_GUARD_MONTHLY_TRIPPED" in caplog.text

    # (e) E7 write-miss: emits GEMINI_SPEND_GUARD_WRITE_FAILED, returns write_miss=True without raising,
    #     and adds missed spend into in-process memo so subsequent check_ai_spend_allowed fails closed on cap
    caplog.clear()
    broken_db = MagicMock()
    broken_db.collection.side_effect = RuntimeError("firestore down")
    res_miss = spend_guard.record_ai_spend(broken_db, model_name="gemini-4-neon", input_tokens=0, output_tokens=0, cost_usd=26.0, now_utc=fixed_now)
    assert res_miss["recorded"] is False and res_miss["write_miss"] is True
    assert "event=GEMINI_SPEND_GUARD_WRITE_FAILED" in caplog.text
    with pytest.raises(spend_guard.GeminiSpendCapExceeded) as exc_memo:
        spend_guard.check_ai_spend_allowed(_FakeFirestore(), route="/test", now_utc=fixed_now)
    assert exc_memo.value.reason == "cap"

    # (f) Kill-switch emits GEMINI_SPEND_GUARD_DISABLED once per process
    spend_guard.reset_spend_warn_memos_for_testing()
    caplog.clear()
    monkeypatch.setenv("GEMINI_SPEND_GUARD_ENABLED", "false")
    res_dis = spend_guard.check_ai_spend_allowed(_FakeFirestore(), route="/test", now_utc=fixed_now)
    assert res_dis["disabled"] is True
    assert "event=GEMINI_SPEND_GUARD_DISABLED" in caplog.text


# T19: Live Gemini int/null JSON normalization in CoinValueQuery across E1 and E2
def test_t19_coin_value_query_normalizes_gemini_int_and_null_payloads(monkeypatch):
    import services.morgan_valuation_service as mvs

    _stub_gs(monkeypatch)
    fake_db = _FakeFirestore()
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    # (a) Direct model normalization against integer year + None/null/bool fields
    q = CoinValueQuery(
        year=2025,
        denomination="Dollar",
        mint_mark=None,
        program_series="American Silver Eagle",
        theme_subject=None,
        grade="MS70",
        grading_service="null",
        has_cac=None,
        designation=None,
        is_slabbed=None,
        condition=None,
        metal_content=None,
        is_silver="true",
        is_gold=None,
        side_visible=None,
        uses_prior_coin_context=None,
    )
    assert q.year == "2025"
    assert q.mint_mark == ""
    assert q.theme_subject == ""
    assert q.grading_service == ""
    assert q.has_cac is False
    assert q.designation == ""
    assert q.is_slabbed is False
    assert q.condition == ""
    assert q.is_silver is True
    assert q.is_gold is False
    assert q.side_visible == "unknown"
    assert q.uses_prior_coin_context is False

    # Mock live Gemini returning integer year + JSON nulls for optional fields
    ase_resp = MagicMock()
    ase_resp.text = json.dumps({
        "year": 2025,
        "denomination": "Dollar",
        "mint_mark": None,
        "program_series": "American Silver Eagle",
        "theme_subject": None,
        "grade": "MS70",
        "grading_service": None,
        "has_cac": None,
        "designation": None,
        "is_slabbed": None,
        "condition": None,
        "metal_content": "99.9% Silver",
        "is_silver": True,
        "is_gold": False,
        "uses_prior_coin_context": False,
    })
    ase_resp.usage_metadata = MagicMock(prompt_token_count=42, candidates_token_count=28)

    raw_franklin_resp = MagicMock()
    raw_franklin_resp.text = json.dumps({
        "year": 1949,
        "denomination": "Half Dollar",
        "mint_mark": "D",
        "program_series": "Franklin Half Dollars",
        "theme_subject": None,
        "grade": None,
        "grading_service": None,
        "has_cac": None,
        "designation": None,
        "is_slabbed": None,
        "condition": None,
        "metal_content": "90% Silver",
        "is_silver": True,
        "is_gold": None,
        "uses_prior_coin_context": None,
    })
    raw_franklin_resp.usage_metadata = MagicMock(prompt_token_count=40, candidates_token_count=25)

    mock_client = MagicMock()
    mock_client.models.generate_content.side_effect = [ase_resp, ase_resp, raw_franklin_resp]
    monkeypatch.setattr(morgan_routes, "genai_client", mock_client)

    # (b) Signed-out E1 (/api/public/morgan/value_preview)
    r_pub = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "203.0.113.77"},
    )
    assert r_pub.status_code == 200
    d_pub = r_pub.json()
    assert d_pub["is_signed_out_preview"] is True
    assert d_pub["valuations"][0]["status"] == "valued"
    assert d_pub["valuations"][0]["collector_value"]["low_usd"] == 135.0
    assert d_pub["valuations"][0]["melt_value"]["troy_oz"] == 1.0

    # (c)(i) Signed-in stated-grade (/api/morgan/copilot)
    r_copilot_ase = client.post(
        "/api/morgan/copilot",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
    )
    assert r_copilot_ase.status_code == 200
    d_ase = r_copilot_ase.json()
    assert d_ase["valuations"][0]["status"] == "valued"
    assert d_ase["valuations"][0]["collector_value"]["low_usd"] == 135.0

    # (c)(ii) Signed-in raw coin E2 (/api/morgan/copilot -> needs_condition + melt)
    r_copilot_raw = client.post(
        "/api/morgan/copilot",
        json={"query": "how much is a 1949-D Franklin half worth"},
    )
    assert r_copilot_raw.status_code == 200
    d_raw = r_copilot_raw.json()
    assert d_raw["valuations"][0]["status"] == "needs_condition"
    assert d_raw["valuations"][0]["collector_value"] is None
    assert d_raw["valuations"][0]["melt_value"]["troy_oz"] == 0.36169


# T20: FT-8 Signed-out value_preview < 15s even with hung/slow model + uses fast Hydrogen path
def test_t20_signed_out_value_preview_under_15s_with_slow_model_and_fast_path(monkeypatch):
    import services.morgan_valuation_service as mvs

    _stub_gs(monkeypatch)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})
    assert morgan_routes.PUBLIC_VALUE_PREVIEW_MODEL_TIMEOUT_SECONDS <= 8.0

    # (a) Normal signed-out value_preview prefers fast Hydrogen model (not slow Neon)
    seen_models = []
    ok_resp = MagicMock()
    ok_resp.text = json.dumps({
        "year": "2025",
        "denomination": "Dollar",
        "program_series": "American Silver Eagle",
        "grade": "MS70",
        "is_silver": True,
    })
    ok_resp.usage_metadata = MagicMock(prompt_token_count=20, candidates_token_count=15)

    def _fast_gen(model, contents, config):
        seen_models.append(model)
        return ok_resp

    fast_client = MagicMock()
    fast_client.models.generate_content.side_effect = _fast_gen
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(morgan_routes, "genai_client", fast_client)

    r_fast = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "203.0.113.81"},
    )
    assert r_fast.status_code == 200
    assert seen_models == [mvs.GEMINI_HYDROGEN_MODEL]
    assert r_fast.json()["valuations"][0]["collector_value"]["low_usd"] == 135.0

    # (b) Mocked hung/slow model (20s sleep) hits hard timeout and returns cleanly < 15s via fallback
    monkeypatch.setattr(morgan_routes, "PUBLIC_VALUE_PREVIEW_MODEL_TIMEOUT_SECONDS", 0.5)

    def _slow_gen(model, contents, config):
        time.sleep(5.0)
        return ok_resp

    slow_client = MagicMock()
    slow_client.models.generate_content.side_effect = _slow_gen
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(morgan_routes, "genai_client", slow_client)

    t0 = time.perf_counter()
    r_slow = client.post(
        "/api/public/morgan/value_preview",
        json={"query": "What is a 2025 American Silver Eagle MS70 worth?"},
        headers={"X-Forwarded-For": "203.0.113.82"},
    )
    elapsed = time.perf_counter() - t0
    assert elapsed < 15.0
    assert elapsed < 2.5
    assert r_slow.status_code == 200
    ds = r_slow.json()
    assert ds["is_signed_out_preview"] is True
    assert ds["remaining_anonymous_previews"] == 2
    assert ds["valuations"][0]["collector_value"]["low_usd"] == 135.0
    assert ds["valuations"][0]["melt_value"]["troy_oz"] == 1.0


# T21: FT-5 Raw Franklin photo asks E2 condition with 4 chips + ignores Vision condition guess + timeout guard
def test_t21_e2_raw_photo_asks_condition_with_chips_and_timeout_guard(monkeypatch):
    import services.morgan_valuation_service as mvs

    _stub_gs(monkeypatch)
    monkeypatch.setattr(morgan_routes, "db", _FakeFirestore())
    monkeypatch.setattr(main, "_authenticate_request", lambda *a, **kw: "grokbot@numista.ai")
    monkeypatch.setattr(main, "_upload_to_gcs", lambda *a, **kw: "https://storage.example/franklin.jpg")
    monkeypatch.setattr(main, "_enforce_valuation_rate_cap", lambda *a, **kw: {"uid": "grok"})
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    # (a) Signed-in /api/identify_group_photo where Vision guessed "condition": "Uncirculated" on raw Franklin
    vis_resp = MagicMock()
    vis_resp.text = json.dumps({
        "coins": [{
            "index": 1,
            "year": "1949",
            "denomination": "Half Dollar",
            "mint_mark": "D",
            "program_series": "Franklin Half Dollars",
            "is_slabbed": False,
            "grading_service": "None",
            "grade": "",
            "condition": "Uncirculated",
            "side_visible": "obverse",
            "metal_content": "90% Silver",
            "is_silver": True,
            "is_gold": False,
        }],
        "appears_grouped": False,
        "coin_count": 1,
    })
    vis_resp.usage_metadata = MagicMock(prompt_token_count=30, candidates_token_count=20)
    mock_client = MagicMock()
    mock_client.models.generate_content.return_value = vis_resp
    monkeypatch.setattr(main, "genai_client", mock_client)

    files = {"image": ("franklin.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    r_id = client.post(
        "/api/identify_group_photo",
        files=files,
        data={"user_email": "grokbot@numista.ai", "message": "What is this coin worth?"},
        headers={"Authorization": "Bearer mock_token"},
    )
    assert r_id.status_code == 200
    d_id = r_id.json()
    assert d_id["valuations"][0]["status"] == "needs_condition"
    assert d_id["valuations"][0]["collector_value"] is None
    assert len(d_id["valuations"][0]["condition_options"]) == 4
    assert "Worn / Circulated" in d_id["valuations"][0]["condition_options"]
    assert d_id["valuations"][0]["melt_value"]["troy_oz"] == 0.36169
    assert "Quick options:" in d_id["morgan_reply"]

    # (b) Signed-out /api/public/morgan/photo_value_preview ignores Vision condition guess on raw coin
    monkeypatch.setattr(morgan_routes, "genai_client", mock_client)
    files2 = {"image": ("franklin.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    r_pub_photo = client.post(
        "/api/public/morgan/photo_value_preview",
        files=files2,
        data={"message": "What is this coin worth?"},
        headers={"X-Forwarded-For": "203.0.113.83"},
    )
    assert r_pub_photo.status_code == 200
    dp = r_pub_photo.json()
    assert dp["valuations"][0]["status"] == "needs_condition"
    assert len(dp["valuations"][0]["condition_options"]) == 4

    # (c) When user explicitly states condition ("What is this AU Franklin worth?"), proceeds to valued
    payloads_stated, _, _ = mvs.value_identified_coins(
        [{
            "year": "1949",
            "denomination": "Half Dollar",
            "mint_mark": "D",
            "program_series": "Franklin Half Dollars",
            "is_slabbed": False,
            "condition": "Uncirculated",
            "is_silver": True,
        }],
        user_message="What is this AU Franklin worth?",
    )
    assert payloads_stated[0].status == "valued"

    # (d) Timed-out Vision call returns clean 200 JSON with vision_timeout (no 3-min hang or 500)
    monkeypatch.setattr(
        mvs,
        "call_neon_with_hydrogen_fallback",
        MagicMock(side_effect=TimeoutError("Gemini model call timed out after 22.0s")),
    )
    files3 = {"image": ("franklin.jpg", io.BytesIO(b"\xff\xd8\xff\xe0\x00\x10JFIF"), "image/jpeg")}
    r_timeout = client.post(
        "/api/identify_group_photo",
        files=files3,
        data={"user_email": "grokbot@numista.ai", "message": "What is this coin worth?"},
        headers={"Authorization": "Bearer mock_token"},
    )
    assert r_timeout.status_code == 200
    assert r_timeout.json()["error"] == "vision_timeout"


# T22: FT-6 4th signed-out lookup with 6-entry chat_history + raw coin hits friendly 429, NOT 422
def test_t22_signed_out_4th_lookup_with_6_history_entries_returns_friendly_429_not_422(monkeypatch):
    import services.morgan_valuation_service as mvs

    _stub_gs(monkeypatch)
    fake_db = _FakeFirestore()
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(mvs, "check_ai_spend_allowed", lambda *a, **kw: {"allowed": True})
    monkeypatch.setattr(mvs, "record_ai_spend", lambda *a, **kw: {"recorded": True})

    # Track Gemini invocations so we can prove 4th call spends 0 Gemini tokens
    call_count = {"n": 0}
    ase_resp = MagicMock()
    ase_resp.text = json.dumps({
        "year": "2025",
        "denomination": "Dollar",
        "program_series": "American Silver Eagle",
        "grade": "MS70",
        "is_silver": True,
    })
    ase_resp.usage_metadata = MagicMock(prompt_token_count=20, candidates_token_count=15)

    def _cnt_gen(model, contents, config):
        call_count["n"] += 1
        return ase_resp

    mc = MagicMock()
    mc.models.generate_content.side_effect = _cnt_gen
    monkeypatch.setattr(morgan_routes, "genai_client", mc)

    history = []
    for idx in range(3):
        r = client.post(
            "/api/public/morgan/value_preview",
            json={
                "query": "What is a 2025 American Silver Eagle MS70 worth?",
                "chat_history": history,
            },
            headers={"X-Forwarded-For": "198.51.100.88"},
        )
        assert r.status_code == 200
        assert r.json()["remaining_anonymous_previews"] == 2 - idx
        history.append({"role": "user", "content": "What is a 2025 American Silver Eagle MS70 worth?"})
        history.append({"role": "assistant", "content": "Silver Melt Value: $30.00"})

    assert len(history) == 6
    calls_before_4th = call_count["n"]

    # 4th lookup sends 6-entry history AND asks about a raw Morgan dollar (1881-S)
    r4 = client.post(
        "/api/public/morgan/value_preview",
        json={
            "query": "1881-S Morgan dollar worth?",
            "chat_history": history,
        },
        headers={"X-Forwarded-For": "198.51.100.88"},
    )
    assert r4.status_code == 429
    detail = r4.json()["detail"]
    assert detail["error"] == "anonymous_preview_cap_reached"
    msg_low = detail["message"].lower()
    assert "sign in free" in msg_low
    assert "reset" in msg_low
    assert call_count["n"] == calls_before_4th


# T23: P28 Blocker 1 regression — PermitAccess=False metadata nodes + 1885 AU & 1921 PCGS MS64 Morgan lookup
def test_t23_greysheet_permit_false_metadata_and_morgan_dollar_resolution(monkeypatch):
    gs_mod.clear_greysheet_memory_caches()
    monkeypatch.setenv("GREYSHEET_API_KEY", "synth-key")
    monkeypatch.setenv("GREYSHEET_API_TOKEN", "synth-token")

    # Synthetic node tree & collectibles mirroring v2 metadata shape (PermitAccess=False with Data; zero real GSIDs/prices)
    synth_children = {
        1: [
            {"Id": 10, "Name": "Half Dollars", "CollectibleChildrenCountLive": 0, "NodeChildrenCountLive": 1},
            {"Id": 20, "Name": "Dollars", "CollectibleChildrenCountLive": 0, "NodeChildrenCountLive": 3},
        ],
        10: [
            {"Id": 101, "Name": "Franklin Half Dollars (1948–1963)", "CollectibleChildrenCountLive": 2, "NodeChildrenCountLive": 0},
        ],
        20: [
            {"Id": 201, "Name": "Morgan Dollars (1878–1921)", "CollectibleChildrenCountLive": 9, "NodeChildrenCountLive": 0},
            {"Id": 202, "Name": "Morgan Dollars, Proof (1878–1921)", "CollectibleChildrenCountLive": 2, "NodeChildrenCountLive": 0},
            {"Id": 203, "Name": "Peace Dollars (1921–1935)", "CollectibleChildrenCountLive": 2, "NodeChildrenCountLive": 0},
        ],
    }
    synth_collectibles = {
        201: [
            {"Gsid": 90001, "Name": "Morgan $1 Pre-1921 MS [Type]", "IsType": True, "MintMark": None},
            {"Gsid": 90002, "Name": "1885 $1 VAM-5 MS", "MintMark": None},
            {"Gsid": 90003, "Name": "1885 $1 MS PL", "MintMark": None},
            {"Gsid": 90004, "Name": "1885-CC $1 MS", "MintMark": "CC"},
            {"Gsid": 90005, "Name": "1885-O $1 MS", "MintMark": "O"},
            {"Gsid": 90006, "Name": "1885 $1 MS", "MintMark": None},
            {"Gsid": 90007, "Name": "1921 $1 Zerbe Special Strike SP", "MintMark": None},
            {"Gsid": 90008, "Name": "1921 $1 Morgan, Pitted Reverse, VAM-41A MS", "MintMark": None},
            {"Gsid": 90009, "Name": "1921 $1 Morgan MS", "MintMark": None},
            {"Gsid": 90010, "Name": "1921-D $1 MS", "MintMark": "D"},
        ],
        202: [
            {"Gsid": 90020, "Name": "1921 $1 Chapman PR", "MintMark": None},
        ],
        203: [
            {"Gsid": 90030, "Name": "1921 $1 Peace MS", "MintMark": None},
        ],
    }
    synth_pricing = {
        90006: [{"PricingData": [
            {"Grade": 50, "CpgVal": "52.00", "GreyVal": "40.00", "IsCac": False},
            {"Grade": 55, "CpgVal": "58.00", "GreyVal": "44.00", "IsCac": False},
            {"Grade": 58, "CpgVal": "64.00", "GreyVal": "48.00", "IsCac": False},
            {"Grade": 63, "CpgVal": "85.00", "GreyVal": "66.00", "IsCac": False},
        ]}],
        90004: [{"PricingData": [
            {"Grade": 50, "CpgVal": "700.00", "GreyVal": "560.00", "IsCac": False},
            {"Grade": 58, "CpgVal": "780.00", "GreyVal": "620.00", "IsCac": False},
        ]}],
        90009: [{"PricingData": [
            {"Grade": 50, "CpgVal": "42.00", "GreyVal": "33.00", "IsCac": False},
            {"Grade": 64, "CpgVal": "80.00", "GreyVal": "62.00", "IsCac": False},
        ]}],
    }

    def _fake_http_get(url, headers=None, params=None, verify=True, timeout=15):
        resp = MagicMock()
        resp.status_code = 200
        nid = (params or {}).get("NodeId")
        gsid = (params or {}).get("Gsid")
        if url.endswith("/GetNodeChildrenRequest"):
            resp.json.return_value = {
                "PermitAccess": False,
                "AccessDeniedMessage": "",
                "Data": synth_children.get(nid, []),
            }
        elif url.endswith("/GetCollectibleByNodeRequest"):
            resp.json.return_value = {
                "PermitAccess": False,
                "AccessDeniedMessage": "",
                "Data": synth_collectibles.get(nid, []),
            }
        elif url.endswith("/GetPricingRequest"):
            if gsid == 99999:
                resp.json.return_value = {
                    "PermitAccess": False,
                    "AccessDeniedMessage": "Subscription required",
                    "Data": [],
                }
            else:
                resp.json.return_value = {
                    "PermitAccess": True,
                    "AccessDeniedMessage": "",
                    "Data": synth_pricing.get(gsid, []),
                }
        else:
            resp.json.return_value = {"PermitAccess": False, "Data": []}
        return resp

    monkeypatch.setattr("requests.get", _fake_http_get)
    fake_db = _FakeFirestore()
    svc = GreysheetService(db=fake_db)

    # Denied empty Data still returns None
    assert svc._get("GetPricingRequest", {"Gsid": 99999}) is None

    # Turn 1 -> Turn 2 E2 flow for 'What is my 1885 Morgan dollar worth?' -> 'Light Wear (AU)'
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(morgan_routes, "genai_client", None)

    t1 = client.post("/api/morgan/copilot", json={"query": "What is my 1885 Morgan dollar worth?"})
    assert t1.status_code == 200
    d1 = t1.json()
    assert d1["valuations"][0]["status"] == "needs_condition"
    assert len(d1["valuations"][0]["condition_options"]) == 4

    t2 = client.post(
        "/api/morgan/copilot",
        json={
            "query": "Light Wear (AU)",
            "chat_history": [
                {"role": "user", "content": "What is my 1885 Morgan dollar worth?"},
                {"role": "assistant", "content": d1["response"], "coin_context": d1["coin_context"]},
            ],
        },
    )
    assert t2.status_code == 200
    d2 = t2.json()
    v2 = d2["valuations"][0]
    assert v2["status"] == "valued"
    assert v2["collector_value"]["low_usd"] == 52.0
    assert v2["collector_value"]["high_usd"] == 64.0
    assert "AU50" in v2["collector_value"]["assumed_grade"]
    assert "melt floor" in d2["response"].lower()
    assert "model" not in d2["response"].lower()

    # Certified 1921 Morgan Dollar PCGS MS64 -> picks 90009 ('1921 $1 Morgan MS'), NOT Peace/Chapman/Zerbe/VAM
    for cert_q in ("What is a 1921 Morgan Dollar PCGS MS64 worth?", "1921 Morgan Dollar PCGS MS64"):
        t_cert = client.post("/api/morgan/copilot", json={"query": cert_q})
        assert t_cert.status_code == 200
        d_cert = t_cert.json()
        vc = d_cert["valuations"][0]
        assert vc["status"] == "valued"
        assert vc["collector_value"]["assumed_grade"] == "PCGS MS64"
        assert vc["collector_value"]["low_usd"] == 72.0
        assert vc["collector_value"]["high_usd"] == 88.0

    # Branch-mint 1885-CC picks 90004 ('1885-CC $1 MS'), NOT Philadelphia 90006
    cc_val = value_coin(
        CoinValueQuery(
            year="1885",
            mint_mark="CC",
            denomination="Dollar",
            program_series="Morgan Dollar",
            condition="Light Wear (AU)",
            is_silver=True,
        ),
        gs_service=svc,
        spot_meta=SYNTH_SPOT,
    )
    assert cc_val.status == "valued"
    assert cc_val.collector_value.low_usd == 700.0
    gs_mod.clear_greysheet_memory_caches()
