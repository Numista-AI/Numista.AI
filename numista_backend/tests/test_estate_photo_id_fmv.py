"""Coin-level Estate PDF FMV for unconfirmed Photo ID estimates.

Photo ID counts only a positive CPG retail amount. A clean AI string or a
range, even with greysheet and cost present, is not an FMV.
"""

import os
import sys

scan_service_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "scan_service"))
if scan_service_dir not in sys.path:
    sys.path.insert(0, scan_service_dir)

from unittest.mock import MagicMock

from collection_inventory import expand_collection_inventory
from estate_report_generator import build_collection_summary, parse_fmv, select_coin_fmv, _positive_cpg


def test_unconfirmed_photo_id_does_not_fall_through():
    clean = {
        "source": "AI Photo Identifier",
        "AI Estimated Value": "$15,000",
        "greysheetBid": "400",
        "Cost": "25",
    }
    ranged = {
        "save_path": "photo_id_fast_save",
        "AI Estimated Value": "$12,000 - $18,000",
        "greysheetAsk": "900",
        "purchase_cost": "30",
    }
    assert select_coin_fmv(clean) is None
    assert select_coin_fmv(ranged) is None


def test_photo_id_positive_cpg_counts():
    by_retail = {
        "source": "AI Photo Identifier",
        "AI Estimated Value": "$15,000",
        "cpgRetail": 250,
        "greysheetBid": "400",
        "Cost": "25",
    }
    by_snake = {
        "save_path": "photo_id_fast_save",
        "AI Estimated Value": "$15,000",
        "cpg_retail": 80,
        "Cost": "10",
    }
    assert select_coin_fmv(by_retail) == 250
    assert select_coin_fmv(by_snake) == 80


def test_trailing_usd_is_stripped_before_the_amount_parse():
    assert parse_fmv("$50 USD") == 50.0
    assert parse_fmv("$1,250.50 usd") == 1250.50
    assert parse_fmv("$15 - $25 USD") == 20.0


def test_non_photo_id_clean_ai_still_parses():
    coin = {
        "AI Estimated Value": "$12.00",
        "greysheetBid": "5",
        "Cost": "1",
    }
    assert select_coin_fmv(coin) == 12.0


def test_zero_cpg_sibling_does_not_hide_a_positive_cpg():
    coin = {
        "source": "AI Photo Identifier",
        "cpg_retail": 0,
        "cpgRetail": 250,
        "AI Estimated Value": "$15,000",
        "greysheetBid": "400",
        "Cost": "25",
    }
    assert select_coin_fmv(coin) == 250
    assert _positive_cpg({"cpgRetail": "", "cpg_retail": "80"}) == 80
    assert _positive_cpg({"cpgRetail": "12-18", "cpg_retail": 3}) == 3


def test_valuation_identity_survives_expansion_into_summary():
    loose = MagicMock()
    loose.id = "loose"
    loose.to_dict.return_value = {
        "item_type": "coin",
        "Year": "1793",
        "Denomination": "Cent",
        "source": "AI Photo Identifier",
        "save_path": "photo_id_fast_save",
        "cpg_retail": 0,
        "cpgRetail": 250,
        "AI Estimated Value": "$15,000",
        "greysheetBid": "400",
        "Cost": "25",
    }
    parent = MagicMock()
    parent.id = "set-1"
    parent.to_dict.return_value = {
        "item_type": "set",
        "Year": "1921",
        "Denomination": "Set",
        "source": "manual",
        "cpgRetail": 10,
        "set_contents": [
            {
                "Year": "1921",
                "Denomination": "Dollar",
                "source": "AI Photo Identifier",
                "save_path": "photo_id_fast_save",
                "cpg_retail": 80,
                "AI Estimated Value": "$9,000",
            }
        ],
    }
    inventory, _stats = expand_collection_inventory([loose, parent], include_financial=True)
    for row in inventory:
        row["_doc_id"] = row["coin_id"]

    loose_row = next(row for row in inventory if row["coin_id"] == "loose")
    child_row = next(row for row in inventory if str(row["coin_id"]).endswith("__set_coin_0"))
    assert loose_row["source"] == "AI Photo Identifier"
    assert loose_row["save_path"] == "photo_id_fast_save"
    assert loose_row["cpgRetail"] == 250
    assert loose_row["cpg_retail"] == 0
    assert child_row["source"] == "AI Photo Identifier"
    assert child_row["save_path"] == "photo_id_fast_save"
    assert child_row["cpg_retail"] == 80

    summary = build_collection_summary(inventory, {}, {})
    enriched = {row["coin_id"]: row for row in summary["enriched_coins"]}
    assert enriched["loose"]["source"] == "AI Photo Identifier"
    assert enriched["loose"]["save_path"] == "photo_id_fast_save"
    assert enriched["loose"]["cpgRetail"] == 250
    assert enriched["loose"]["cpg_retail"] == 0
    assert enriched["loose"]["_fmv"] == 250
    assert enriched[child_row["coin_id"]]["cpg_retail"] == 80
    assert enriched[child_row["coin_id"]]["save_path"] == "photo_id_fast_save"
    assert enriched[child_row["coin_id"]]["_fmv"] == 80


def test_estate_fmv_override_still_wins():
    coin = {
        "source": "AI Photo Identifier",
        "AI Estimated Value": "$15,000",
        "greysheetBid": "400",
    }
    assert select_coin_fmv(coin, fmv_override=99) == 99.0
