"""Coin-level Estate PDF FMV for unconfirmed Photo ID estimates.

Photo ID counts only a positive CPG retail amount. A clean AI string or a
range, even with greysheet and cost present, is not an FMV.
"""

import os
import sys

scan_service_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "scan_service"))
if scan_service_dir not in sys.path:
    sys.path.insert(0, scan_service_dir)

from estate_report_generator import select_coin_fmv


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


def test_non_photo_id_clean_ai_still_parses():
    coin = {
        "AI Estimated Value": "$12.00",
        "greysheetBid": "5",
        "Cost": "1",
    }
    assert select_coin_fmv(coin) == 12.0


def test_estate_fmv_override_still_wins():
    coin = {
        "source": "AI Photo Identifier",
        "AI Estimated Value": "$15,000",
        "greysheetBid": "400",
    }
    assert select_coin_fmv(coin, fmv_override=99) == 99.0
