"""
Spot Price, Precious Metal Melt Value, and Valuation History Routes
"""

import time
from datetime import datetime, timezone
from typing import Dict, Any, Optional
from fastapi import APIRouter, HTTPException
import yfinance as yf
from routes.deps import db, logger

router = APIRouter(prefix="/api", tags=["Live Metal Spot Prices & Portfolio Valuation"])


class SpotPricesUnavailableError(Exception):
    """Raised when live metal spot prices cannot be fetched and no valid <=24h cache exists."""


def _pos_float(val: Any) -> Optional[float]:
    try:
        parsed = float(val)
        return parsed if parsed > 0 else None
    except (TypeError, ValueError):
        return None


def _iso_from_epoch(ts: Any) -> str:
    try:
        return datetime.fromtimestamp(float(ts), tz=timezone.utc).isoformat()
    except (TypeError, ValueError, OSError):
        return datetime.now(timezone.utc).isoformat()


def get_live_spot_prices_with_meta(
    db_client: Any = None,
    max_stale_seconds: int = 86400,
) -> Dict[str, Any]:
    """
    Returns live precious metal spot prices with explicit provenance & freshness metadata.
    - Fresh (<15 min cache or live yfinance): status='live', is_fallback=False
    - Stale cache (15 min <= age <= 24h when yfinance fails): status='stale_cache', is_fallback=True
    - Unavailable (yfinance fails AND no <=24h valid cache): raises SpotPricesUnavailableError
    NEVER returns silent hard-coded fallback metal prices.
    """
    client = db_client if db_client is not None else db
    now = time.time()
    cache_ttl = 900  # 15 minutes
    cached_prices: Optional[Dict[str, float]] = None
    cached_updated_at: Optional[float] = None
    cached_as_of_utc: Optional[str] = None

    if client is not None:
        try:
            cache_ref = client.collection("config").document("spot_prices")
            cache_doc = cache_ref.get()
            if getattr(cache_doc, "exists", False) is True:
                cache_data = cache_doc.to_dict()
                if not isinstance(cache_data, dict):
                    cache_data = {}
                last_updated = cache_data.get("updated_at")
                raw_prices = cache_data.get("prices") or {}
                if not isinstance(raw_prices, dict):
                    raw_prices = {}
                gold = _pos_float(raw_prices.get("Gold"))
                silver = _pos_float(raw_prices.get("Silver"))
                if gold is not None and silver is not None and last_updated is not None:
                    cached_updated_at = float(last_updated)
                    cached_as_of_utc = str(
                        cache_data.get("as_of_utc") or _iso_from_epoch(cached_updated_at)
                    )
                    cached_prices = {
                        "Gold": gold,
                        "Silver": silver,
                        "Platinum": _pos_float(raw_prices.get("Platinum")) or 0.0,
                        "Palladium": _pos_float(raw_prices.get("Palladium")) or 0.0,
                    }
                    if 0 <= (now - cached_updated_at) < cache_ttl:
                        return {
                            **cached_prices,
                            "status": "live",
                            "is_fallback": False,
                            "as_of_utc": cached_as_of_utc,
                            "source": "Live Market Spot",
                        }
        except Exception as ce:
            logger.warning(f"Failed to read spot price cache from Firestore: {ce}")

    try:
        gold = _pos_float(yf.Ticker("GC=F").fast_info.last_price)
        silver = _pos_float(yf.Ticker("SI=F").fast_info.last_price)
        plat = _pos_float(yf.Ticker("PL=F").fast_info.last_price)
        pall = _pos_float(yf.Ticker("PA=F").fast_info.last_price)

        if gold is None or silver is None:
            raise ValueError("Live spot feed returned missing or non-positive Gold/Silver prices.")

        as_of_iso = datetime.now(timezone.utc).isoformat()
        prices = {
            "Gold": gold,
            "Silver": silver,
            "Platinum": plat or 0.0,
            "Palladium": pall or 0.0,
        }

        if client is not None:
            try:
                client.collection("config").document("spot_prices").set({
                    "prices": prices,
                    "updated_at": now,
                    "as_of_utc": as_of_iso,
                })
            except Exception as we:
                logger.warning(f"Failed to write spot price cache to Firestore: {we}")

        return {
            **prices,
            "status": "live",
            "is_fallback": False,
            "as_of_utc": as_of_iso,
            "source": "Live Market Spot",
        }
    except Exception as e:
        logger.warning(f"Error fetching yfinance metal spot prices: {e}")
        if (
            cached_prices is not None
            and cached_updated_at is not None
            and (now - cached_updated_at) <= max_stale_seconds
        ):
            return {
                **cached_prices,
                "status": "stale_cache",
                "is_fallback": True,
                "as_of_utc": cached_as_of_utc or _iso_from_epoch(cached_updated_at),
                "source": "Cached Market Spot",
                "warning": "Live spot feed temporarily unavailable; using cached spot prices.",
            }
        raise SpotPricesUnavailableError(
            "Live precious metal spot prices are temporarily unavailable."
        ) from e


@router.get("/spot_prices")
def get_live_metal_prices():
    """
    Returns live metal spot prices (or explicitly labeled <=24h stale cache).
    Returns HTTP 503 if live feed fails and no valid <=24h cache exists.
    """
    try:
        return get_live_spot_prices_with_meta(db)
    except SpotPricesUnavailableError as exc:
        raise HTTPException(
            status_code=503,
            detail={
                "error": "spot_prices_unavailable",
                "message": str(exc),
            },
        ) from exc
