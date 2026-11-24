"""
Spot Price, Precious Metal Melt Value, and Valuation History Routes
"""

import time
from datetime import datetime, timezone
from typing import Dict, Any, Tuple
from fastapi import APIRouter, Query
import yfinance as yf
from routes.deps import db, logger

router = APIRouter(prefix="/api", tags=["Live Metal Spot Prices & Portfolio Valuation"])

_DEFAULT_SPOT_PRICES: Dict[str, float] = {
    "Gold": 3100.0,
    "Silver": 35.0,
    "Platinum": 1000.0,
    "Palladium": 1000.0,
}


def _to_iso_utc(epoch_ts: float) -> str:
    return datetime.fromtimestamp(float(epoch_ts), tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _load_spot_prices_with_meta() -> Tuple[Dict[str, float], float, str]:
    """
    Returns (prices_dict, updated_at_epoch, as_of_iso_utc) with a 15-minute Firestore TTL cache.
    """
    now = time.time()
    cache_ttl = 900  # 15 minutes

    try:
        cache_ref = db.collection("config").document("spot_prices")
        cache_doc = cache_ref.get()
        if cache_doc.exists:
            cache_data = cache_doc.to_dict() or {}
            last_updated = cache_data.get("updated_at", 0)
            if isinstance(last_updated, (int, float)) and (now - last_updated) < cache_ttl and "prices" in cache_data:
                ts = float(last_updated) if last_updated > 0 else now
                return cache_data["prices"], ts, _to_iso_utc(ts)
    except Exception as ce:
        logger.warning(f"Failed to read spot price cache from Firestore: {ce}")

    try:
        gold = yf.Ticker("GC=F").fast_info.last_price
        silver = yf.Ticker("SI=F").fast_info.last_price
        plat = yf.Ticker("PL=F").fast_info.last_price
        pall = yf.Ticker("PA=F").fast_info.last_price

        prices = {
            "Gold": float(gold) if gold else _DEFAULT_SPOT_PRICES["Gold"],
            "Silver": float(silver) if silver else _DEFAULT_SPOT_PRICES["Silver"],
            "Platinum": float(plat) if plat else _DEFAULT_SPOT_PRICES["Platinum"],
            "Palladium": float(pall) if pall else _DEFAULT_SPOT_PRICES["Palladium"],
        }

        try:
            db.collection("config").document("spot_prices").set({
                "prices": prices,
                "updated_at": now,
            })
        except Exception as se:
            logger.warning(f"Failed to save spot price cache to Firestore: {se}")

        return prices, now, _to_iso_utc(now)
    except Exception:
        logger.exception("Error fetching fresh metal prices from yfinance")
        try:
            cache_doc = db.collection("config").document("spot_prices").get()
            if cache_doc.exists:
                cache_data = cache_doc.to_dict() or {}
                if "prices" in cache_data:
                    cached_ts = cache_data.get("updated_at")
                    ts = float(cached_ts) if isinstance(cached_ts, (int, float)) and cached_ts > 0 else now
                    return cache_data["prices"], ts, _to_iso_utc(ts)
        except Exception:
            pass
        return dict(_DEFAULT_SPOT_PRICES), now, _to_iso_utc(now)


@router.get("/spot_prices")
def get_live_metal_prices(include_meta: bool = Query(default=False)):
    """
    Returns live metal spot prices with a 15-minute Firestore TTL cache.
    Prevents yfinance rate-limiting bottlenecks across container recycles.
    Pass ?include_meta=true to include updated_at and as_of_iso metadata.
    """
    prices, updated_at, as_of_iso = _load_spot_prices_with_meta()
    if include_meta:
        return {
            "prices": prices,
            "updated_at": updated_at,
            "as_of_iso": as_of_iso,
        }
    return prices


@router.get("/v1/spot_prices/meta")
def get_live_metal_prices_meta() -> Dict[str, Any]:
    """
    Public spot prices endpoint with explicit freshness timestamp metadata
    for Custom Reports headers (Plan A v1.1).
    """
    prices, updated_at, as_of_iso = _load_spot_prices_with_meta()
    return {
        "prices": prices,
        "updated_at": updated_at,
        "as_of_iso": as_of_iso,
    }
