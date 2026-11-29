import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "numista_backend"))

from services.greysheet_service import GreysheetService


def test_ai8_proof_coin_rejects_ms_row_and_accepts_proof_row():
    svc = GreysheetService.__new__(GreysheetService)

    # 26EA 2026-W Proof Silver Eagle (synthetic names only; zero real GSIDs or wholesale values)
    proof_coin = {
        "Year": "2026",
        "Mint Mark": "W",
        "Denomination": "Silver Eagle",
        "Program/Series": "American Silver Eagle",
        "Condition": "PR70",
        "strike_type": "Proof",
        "sku": "26EA",
    }

    ok_ms, reason_ms = svc.validate_match("2026-W Silver Eagle $1 (MS)", proof_coin)
    assert ok_ms is False
    assert "AI-8" in reason_ms or "Proof" in reason_ms

    ok_pr, reason_pr = svc.validate_match("2026-W Silver Eagle $1 Proof", proof_coin)
    assert ok_pr is True, reason_pr

    # Business-strike coin still allowed to match MS row
    ms_coin = {
        "Year": "2026",
        "Mint Mark": "W",
        "Denomination": "Silver Eagle",
        "Program/Series": "American Silver Eagle",
        "Condition": "MS70",
        "strike_type": "Business Strike",
    }
    ok_biz, reason_biz = svc.validate_match("2026-W Silver Eagle $1 (MS)", ms_coin)
    assert ok_biz is True, reason_biz


def test_ai9_add_coins_html_escaping_and_copy():
    html = (ROOT / "numista_mobile" / "web" / "add_coins.html").read_text(encoding="utf-8")
    assert "escHtml(maskPII(rec.invoice_number || '&mdash;'))" not in html
    assert "rec.invoice_number ? escHtml(maskPII(rec.invoice_number)) : '&mdash;'" in html
    assert "image:'Image / Receipt Scan'" in html
    assert "15\\u201345 seconds" in html or "usually 15" in html
    assert "s elapsed" in html
    assert "Open Numista.AI" in html
    assert "alert('Please open this page from the Numista.AI app.')" not in html
