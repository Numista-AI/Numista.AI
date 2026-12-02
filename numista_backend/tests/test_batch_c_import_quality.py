"""Batch C-small: notes, dollar signs, duplicate flag, and dash placeholders."""

from services.denomination_normalizer import normalize_denomination
from services.duplicate_check import flag_shared_mint_item_number
from services.import_quality import (
    blank_invoice_placeholder,
    finalize_import_coin,
    import_destination,
    preserve_dollar_text,
    preserve_user_notes,
)


def _row(item_type, denomination, name, notes, invoice):
    return {
        "item_type": item_type,
        "denomination": denomination,
        "name": name,
        "personal_notes": notes,
        "invoice_number": invoice,
    }


def test_eleven_row_import_fixture_keeps_notes_dollars_and_types():
    rows = [
        _row("coin", "Dollar", "Morgan", "kept note 1", "INV-1"),
        _row("coin", "Half Dollar", "Walker", "kept note 2", "INV-2"),
        _row("paper_currency", "$100", "$100 Gold Certificate", "my banknote note", "INV-3"),
        _row("paper_currency", "$1", "$1 Note", "note four", "INV-4"),
        _row("medal", "Medal", "Exhibition medal", "medal note", "INV-5"),
        _row("token", "Token", "Transit token", "token note", "INV-6"),
        _row("coin", "Quarter Dollar", "State quarter", "quarter note", "&mdash;"),
        _row("coin", "Dime", "Roosevelt", "dime note", "&amp;mdash;"),
        _row("coin", "Cent", "Lincoln", "cent note", "\u2014"),
        _row("bar", "Bar", "Silver bar", "bar note", "INV-10"),
        _row("exonumia", "Exonumia", "So-called dollar", "exo note", "INV-11"),
    ]
    assert len(rows) == 11

    for row in rows:
        canon, _, _ = normalize_denomination(row["denomination"], item_type=row["item_type"])
        staged = dict(row)
        staged["denomination"] = canon
        finished = finalize_import_coin(staged, row)
        assert finished["user_notes"] == row["personal_notes"]
        assert finished["personal_notes"] == row["personal_notes"]
        assert "Mint Facility" not in finished["personal_notes"]
        assert "$" not in row["denomination"] or "$" in finished["denomination"]
        assert "$" not in row["name"] or "$" in finished["name"]
        assert finished["item_type"] == row["item_type"]
        assert import_destination(finished["item_type"]) == {
            "paper_currency": "currency",
            "medal": "world_items",
            "token": "world_items",
            "bar": "world_items",
            "exonumia": "world_items",
        }.get(row["item_type"], "coins")

    hundred = next(r for r in rows if r["denomination"] == "$100")
    canon_hundred, _, _ = normalize_denomination(hundred["denomination"], item_type="paper_currency")
    assert canon_hundred == "$100"
    assert preserve_dollar_text("$100", "100") == "$100"
    restored = finalize_import_coin(
        {"item_type": "paper_currency", "denomination": "100", "name": "100 Gold Certificate", "personal_notes": "kept"},
        {"denomination": "$100", "name": "$100 Gold Certificate", "personal_notes": "kept"},
    )
    assert restored["denomination"] == "$100"
    assert restored["name"] == "$100 Gold Certificate"

    dashed = finalize_import_coin(_row("coin", "Dollar", "Dash", "kept", "&mdash;"))
    assert "invoice_number" not in dashed
    encoded = finalize_import_coin(_row("coin", "Dollar", "Dash", "kept", "&amp;mdash;"))
    assert "invoice_number" not in encoded
    em = finalize_import_coin(_row("coin", "Dollar", "Dash", "kept", "\u2014"))
    assert "invoice_number" not in em
    real = finalize_import_coin(_row("coin", "Dollar", "Real", "kept", "USM-26-QA-748291"))
    assert real["invoice_number"] == "USM-26-QA-748291"
    assert blank_invoice_placeholder("&mdash;") is None
    assert blank_invoice_placeholder("&amp;mdash;") is None
    assert blank_invoice_placeholder("\u2014") is None


def test_manual_26ea_flags_invoice_line_and_leaves_a_different_code():
    manual = {
        "source": "manual",
        "sku": "26EA",
        "mint_product_id": "26EA",
        "Year": "2026",
        "Denomination": "Dollar",
    }
    invoice_line = {
        "source": "invoice",
        "sku": "26EA",
        "item_number": "26EA",
        "Year": "2026",
        "Denomination": "Dollar",
    }
    assert flag_shared_mint_item_number([manual], invoice_line) is True
    assert invoice_line["possible_duplicate"] is True

    other = {"source": "invoice", "sku": "26RG", "Year": "2026"}
    assert flag_shared_mint_item_number([manual], other) is False
    assert "possible_duplicate" not in other


def test_user_notes_are_not_replaced_by_generated_text():
    coin = preserve_user_notes({"personal_notes": "stored in the blue box", "Personal Notes": "stored in the blue box"})
    assert coin["user_notes"] == "stored in the blue box"
    assert "Mint Facility" not in coin["user_notes"]
