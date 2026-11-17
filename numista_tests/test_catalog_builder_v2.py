import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO_ROOT / "tools" / "catalog"))

import build_public_catalog as bpc  # noqa: E402
import pii_gate_validator as pgv  # noqa: E402


def _write_jsonl(path: Path, rows: list[dict]) -> Path:
    path.write_text(
        "\n".join(json.dumps(r) for r in rows) + "\n",
        encoding="utf-8",
    )
    return path


def test_fixture1_blank_source_url_null(tmp_path: Path):
    """Fixture 1: url: null in sources must not crash and preserves null url."""
    inp = _write_jsonl(
        tmp_path / "master.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1793.P.BASE.1",
                "name": "Test Cent",
                "sources": [{"label": "Mass. Order", "url": None}],
            }
        ],
    )
    out = tmp_path / "out.json"
    rep = tmp_path / "report.json"
    rc = bpc.main(["--mode", "full", "--input", str(inp), "--output", str(out), "--report", str(rep)])
    assert rc == 0
    data = json.loads(out.read_text(encoding="utf-8"))
    assert len(data) == 1
    assert data[0]["sources"] == [{"label": "Mass. Order", "url": None}]


def test_fixture2_non_dict_image_dropped(tmp_path: Path, capsys):
    """Fixture 2: non-dict primary_image is dropped, logged, and recorded in build_report."""
    nac = "NAC1.CN.US.50C.FRANKLINHA.1952.XX.BASE.S"
    inp = _write_jsonl(
        tmp_path / "master.jsonl",
        [
            {
                "nac_code": nac,
                "name": "1952 Franklin Half",
                "primary_image": "/workspace/catalog-research/eric_photos/OBV_CROPPED.jpg",
            }
        ],
    )
    out = tmp_path / "out.json"
    rep = tmp_path / "report.json"
    rc = bpc.main(["--mode", "full", "--input", str(inp), "--output", str(out), "--report", str(rep)])
    assert rc == 0
    captured = capsys.readouterr()
    assert f"DROPPED non-dict primary_image for {nac}" in captured.out
    data = json.loads(out.read_text(encoding="utf-8"))
    assert data[0]["primary_image"] is None
    report = json.loads(rep.read_text(encoding="utf-8"))
    assert report["dropped_non_dict_images"] == [[nac, "primary_image"]]


def test_fixture3_ordered_folds_blanking_guard_and_diff_invariant(tmp_path: Path):
    """Fixture 3: ordered folds, Morgan-ruled blanking guard, and no-unexpected-diff invariant."""
    base_rows = [
        {
            "nac_code": "NAC1.CN.US.10C.CAPPEDBUST.1820.P.BASE.W",
            "mintage": {"value": 100, "label": "Needs source", "source_url": None},
            "figures": {"mintage": {"value": 100, "unit": "pieces", "label": "Needs source", "source_url": None}},
            "is_pre_federal": False,
            "is_placeholder": False,
            "status_badge": "Needs source",
        },
        {
            "nac_code": "NAC1.CN.US.GD1.INDIANHEAD.1854.XX.TY2.1",
            "mintage": {"value": 90000, "label": "old", "source_url": None},
            "figures": {"mintage": {"value": 90000, "unit": "pieces", "label": "old", "source_url": None}},
            "is_pre_federal": False,
            "is_placeholder": False,
            "status_badge": None,
        },
        {
            "nac_code": "NAC1.CN.US.5CENTS.X.1925.XX.BASE.8",
            "mintage": {"value": 50000, "label": "old", "source_url": None},
            "figures": {"mintage": {"value": 50000, "unit": "pieces", "label": "old", "source_url": None}},
            "is_pre_federal": False,
            "is_placeholder": False,
            "status_badge": None,
        },
        {
            "nac_code": "NAC1.CN.US.X.X.1796.P.V7.1",
            "history": "initial",
            "is_pre_federal": False,
            "is_placeholder": False,
            "status_badge": None,
        },
        {
            "nac_code": "NAC1.CN.US.1C.UNTOUCHED.1800.P.BASE.1",
            "mintage": {"value": 2822175, "label": "Mint report", "source_url": "https://example.org"},
            "history": "untouched",
            "is_pre_federal": False,
            "is_placeholder": False,
            "status_badge": None,
        },
    ]
    base_path = tmp_path / "base.json"
    base_path.write_text(json.dumps(base_rows, indent=2), encoding="utf-8")

    f1 = _write_jsonl(
        tmp_path / "f1.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.10C.CAPPEDBUST.1820.P.BASE.W",
                "fields": ["mintage", "figures.mintage"],
                "new_value": {
                    "mintage": {"value": 942587, "label": "Mint report", "source_url": "https://example.org"},
                    "figures.mintage": {"value": 942587, "unit": "pieces", "label": "Mint report", "source_url": "https://example.org"},
                },
            },
            {
                "nac_code": "NAC1.CN.US.GD1.INDIANHEAD.1854.XX.TY2.1",
                "fields": ["mintage", "figures.mintage"],
                "new_value": {
                    "mintage": {"value": None, "label": "Needs source", "source_url": None},
                    "figures.mintage": {"value": None, "unit": None, "label": "Needs source", "source_url": None},
                },
            },
            {
                "nac_code": "NAC1.CN.US.5CENTS.X.1925.XX.BASE.8",
                "fields": ["mintage", "figures.mintage"],
                "new_value": {
                    "mintage": {"value": None, "label": "Needs source", "source_url": None},
                    "figures.mintage": {"value": None, "unit": None, "label": "Needs source", "source_url": None},
                },
            },
        ],
    )
    f3 = _write_jsonl(
        tmp_path / "f3.jsonl",
        [{"nac_code": "NAC1.CN.US.X.X.1796.P.V7.1", "field": "history", "new_value": "from F3"}],
    )
    f3b = _write_jsonl(
        tmp_path / "f3b.jsonl",
        [{"nac_code": "NAC1.CN.US.X.X.1796.P.V7.1", "field": "history", "new_value": "from F3B"}],
    )

    out = tmp_path / "out.json"
    rep = tmp_path / "report.json"
    rc = bpc.main([
        "--mode", "fold1",
        "--base", str(base_path),
        "--folds", str(f1), str(f3), str(f3b),
        "--output", str(out),
        "--report", str(rep),
    ])
    assert rc == 0
    out_rows = {r["nac_code"]: r for r in json.loads(out.read_text(encoding="utf-8"))}
    assert out_rows["NAC1.CN.US.10C.CAPPEDBUST.1820.P.BASE.W"]["mintage"]["value"] == 942587
    assert out_rows["NAC1.CN.US.GD1.INDIANHEAD.1854.XX.TY2.1"]["mintage"]["value"] is None
    assert out_rows["NAC1.CN.US.5CENTS.X.1925.XX.BASE.8"]["mintage"]["value"] is None
    assert out_rows["NAC1.CN.US.X.X.1796.P.V7.1"]["history"] == "from F3B"

    # No-unexpected-diff invariant on synthetic fixture
    base_by_code = {r["nac_code"]: r for r in base_rows}
    assert out_rows["NAC1.CN.US.1C.UNTOUCHED.1800.P.BASE.1"] == base_by_code["NAC1.CN.US.1C.UNTOUCHED.1800.P.BASE.1"]

    # Negative fixture: blanking any other row raises ValueError
    bad_fold = _write_jsonl(
        tmp_path / "bad.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.10C.CAPPEDBUST.1820.P.BASE.W",
                "field": "mintage",
                "new_value": {"value": None, "label": "Needs source", "source_url": None},
            }
        ],
    )
    with pytest.raises(ValueError, match="Unauthorized mintage blanking"):
        bpc.main([
            "--mode", "fold1",
            "--base", str(base_path),
            "--folds", str(bad_fold),
            "--output", str(tmp_path / "bad_out.json"),
            "--report", str(tmp_path / "bad_rep.json"),
        ])


def test_fixture3_live_fold1_output_invariants():
    """Verify the built Fold 1 catalog_public_v1.json against base 1363848b (3,202 rows & diff invariant)."""
    live_path = REPO_ROOT / "numista_mobile" / "assets" / "catalog" / "catalog_public_v1.json"
    folded_rows = json.loads(live_path.read_text(encoding="utf-8"))
    assert len(folded_rows) == 3202
    folded_by_code = {r["nac_code"]: r for r in folded_rows}
    assert len(folded_by_code) == 3202

    # Key Morgan-ruled mintage checks
    assert folded_by_code["NAC1.CN.US.10C.CAPPEDBUST.1820.P.BASE.W"]["mintage"]["value"] == 942587
    assert folded_by_code["NAC1.CN.US.5C.BUFFALONIC.1925.XX.NATIVEAMER.0"]["mintage"]["value"] == 35565100
    assert folded_by_code["NAC1.CN.US.GD1.INDIANHEAD.1854.XX.TY2.1"]["mintage"]["value"] is None
    assert folded_by_code["NAC1.CN.US.5CENTS.X.1925.XX.BASE.8"]["mintage"]["value"] is None

    # No social_posts[].note anywhere
    for r in folded_rows:
        assert "staff_notes" not in r and "social_notes" not in r
        for sp in (r.get("social_posts") or []):
            assert "note" not in sp

    # Compare against base 1363848b if git object is available
    proc = subprocess.run(
        ["git", "-C", str(REPO_ROOT), "show", "1363848b:numista_mobile/assets/catalog/catalog_public_v1.json"],
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if proc.returncode == 0:
        base_rows = json.loads(proc.stdout)
        base_by_code = {r["nac_code"]: r for r in base_rows}
        assert set(folded_by_code.keys()) == set(base_by_code.keys())
        allowed_changed_fields = {"mintage", "figures", "history", "sources", "status_badge", "social_posts"}
        for code, f_row in folded_by_code.items():
            b_row = base_by_code[code]
            if f_row != b_row:
                changed_keys = {k for k in set(f_row) | set(b_row) if f_row.get(k) != b_row.get(k)}
                assert changed_keys.issubset(allowed_changed_fields), (
                    f"Unexpected changed fields on {code}: {changed_keys - allowed_changed_fields}"
                )


def test_fixture4_social_posts_note_dropped_post_fold(tmp_path: Path):
    """Fixture 4: social_posts[].note stripped in full mode AND post-fold in fold1 mode."""
    # Full mode
    inp = _write_jsonl(
        tmp_path / "master.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.10D.CAPBUST.1795.P.BASE.G",
                "social_posts": [
                    {"platform": "x", "url": "https://x.com/example", "note": "PLACEHOLDER: post scheduled tonight"}
                ],
            }
        ],
    )
    out = tmp_path / "full_out.json"
    rep = tmp_path / "full_rep.json"
    bpc.main(["--mode", "full", "--input", str(inp), "--output", str(out), "--report", str(rep)])
    full_data = json.loads(out.read_text(encoding="utf-8"))
    assert full_data[0]["social_posts"] == [{"platform": "x", "url": "https://x.com/example"}]

    # Fold1 mode: manifest targets social_posts[0].note with non-null string, post-fold strip removes it
    base_path = tmp_path / "base.json"
    base_path.write_text(
        json.dumps([
            {
                "nac_code": "NAC1.CN.US.10D.CAPBUST.1795.P.BASE.G",
                "social_posts": [{"platform": "x", "url": "https://x.com/example"}],
                "is_pre_federal": False,
                "is_placeholder": False,
            }
        ]),
        encoding="utf-8",
    )
    fold = _write_jsonl(
        tmp_path / "fold_sp.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.10D.CAPBUST.1795.P.BASE.G",
                "field": "social_posts[0].note",
                "new_value": "staff note injected by fold",
            }
        ],
    )
    fold_out = tmp_path / "fold_out.json"
    fold_rep = tmp_path / "fold_rep.json"
    bpc.main([
        "--mode", "fold1",
        "--base", str(base_path),
        "--folds", str(fold),
        "--output", str(fold_out),
        "--report", str(fold_rep),
    ])
    fold_data = json.loads(fold_out.read_text(encoding="utf-8"))
    assert fold_data[0]["social_posts"] == [{"platform": "x", "url": "https://x.com/example"}]


def test_fixture5_greysheet_cdn_api_gsid_and_extra_urls(tmp_path: Path):
    """Fixture 5: Greysheet/CDN/API/GSID rejected; valid source_url_2+ and mint_limits copied."""
    # Valid source_url_2+ and mint_limits in full mode
    inp = _write_jsonl(
        tmp_path / "master.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.1D.TEST.2024.P.BASE.1",
                "mintage": {
                    "value": 1000,
                    "label": "US Mint",
                    "source_url": "https://www.usmint.gov/1",
                    "source_url_2": "https://www.usmint.gov/2",
                },
                "figures": {
                    "mintage": {
                        "value": 1000,
                        "unit": "pieces",
                        "label": "US Mint",
                        "source_url": "https://www.usmint.gov/1",
                        "source_url_2": "https://www.usmint.gov/2",
                    }
                },
                "mint_limits": {
                    "product_limit": 500,
                    "label": "US Mint",
                    "status": "CONFIRMED",
                    "source_url": "https://www.usmint.gov/limit",
                    "source_url_2": "https://www.usmint.gov/limit2",
                },
            }
        ],
    )
    out = tmp_path / "out.json"
    rep = tmp_path / "rep.json"
    assert bpc.main(["--mode", "full", "--input", str(inp), "--output", str(out), "--report", str(rep)]) == 0
    rec = json.loads(out.read_text(encoding="utf-8"))[0]
    assert rec["mintage"]["source_url_2"] == "https://www.usmint.gov/2"
    assert rec["figures"]["mintage"]["source_url_2"] == "https://www.usmint.gov/2"
    assert rec["mint_limits"]["product_limit"] == 500
    assert rec["mint_limits"]["source_url_2"] == "https://www.usmint.gov/limit2"

    # Negative checks in builder guard & validator
    for bad_record in [
        {"nac_code": "X", "mintage": {"source_url_2": "https://cdn.greysheet.com/img.jpg"}},
        {"nac_code": "X", "mintage": {"source_url_2": "https://api.greysheet.com/v1/x"}},
        {"nac_code": "X", "mintage": {"source_url": "https://internal.example.org/api/v2/coin"}},
        {"nac_code": "X", "gsid": 12345},
    ]:
        with pytest.raises(ValueError):
            bpc.assert_no_greysheet_or_gsid([bad_record])
        assert pgv.scan_text_for_leaks(json.dumps(bad_record))


def test_fixture6_exact_privacy_whitelist():
    """Fixture 6: private collection fails, National Numismatic Collection passes, wildcard rejected."""
    assert pgv.scan_text_for_leaks("from a private collection")
    assert pgv.scan_text_for_leaks("National Numismatic Collection") == []
    assert pgv.validate_whitelist_format(pgv.EXACT_WHITELIST) is True
    with pytest.raises(ValueError, match="Wildcard"):
        pgv.validate_whitelist_format(["loc.gov/*"])


def test_m1_unknown_keys_dropped_by_allowlist(tmp_path: Path):
    """M-1: unknown keys in social_posts, mintage, figures.mintage, and sources are dropped."""
    base_path = tmp_path / "base.json"
    base_path.write_text(
        json.dumps([
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "mintage": {"value": 100, "label": "old", "source_url": None},
                "figures": {"mintage": {"value": 100, "unit": "pieces", "label": "old", "source_url": None}},
                "sources": [],
                "social_posts": [
                    {
                        "platform": "x",
                        "url": "https://x.com/example",
                        "role": "launch",
                        "date_et": "2026-11-17",
                        "unexpected_social_key": "MUST_BE_DROPPED",
                    }
                ],
                "is_pre_federal": False,
                "is_placeholder": False,
            }
        ]),
        encoding="utf-8",
    )
    fold = _write_jsonl(
        tmp_path / "fold_m1.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "mintage",
                "new_value": {
                    "value": 200,
                    "label": "Mint",
                    "source_url": "https://usmint.gov/1",
                    "source_url_2": "https://usmint.gov/2",
                    "unexpected_mintage_key": "MUST_BE_DROPPED",
                },
            },
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "figures.mintage",
                "new_value": {
                    "value": 200,
                    "unit": "pieces",
                    "label": "Mint",
                    "source_url": "https://usmint.gov/1",
                    "source_url_2": "https://usmint.gov/2",
                    "unexpected_fig_key": "MUST_BE_DROPPED",
                },
            },
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "sources",
                "new_value": [
                    {
                        "label": "US Mint",
                        "url": "https://usmint.gov/1",
                        "title": "Mint Report",
                        "unexpected_source_key": "MUST_BE_DROPPED",
                    }
                ],
            },
        ],
    )
    out = tmp_path / "out.json"
    rep = tmp_path / "rep.json"
    rc = bpc.main([
        "--mode", "fold1",
        "--base", str(base_path),
        "--folds", str(fold),
        "--output", str(out),
        "--report", str(rep),
    ])
    assert rc == 0
    rec = json.loads(out.read_text(encoding="utf-8"))[0]
    assert rec["social_posts"] == [
        {"platform": "x", "url": "https://x.com/example", "role": "launch", "date_et": "2026-11-17"}
    ]
    assert rec["mintage"] == {
        "value": 200,
        "label": "Mint",
        "source_url": "https://usmint.gov/1",
        "source_url_2": "https://usmint.gov/2",
    }
    assert rec["figures"]["mintage"] == {
        "value": 200,
        "unit": "pieces",
        "label": "Mint",
        "source_url": "https://usmint.gov/1",
        "source_url_2": "https://usmint.gov/2",
    }
    assert rec["sources"] == [
        {"label": "US Mint", "url": "https://usmint.gov/1", "title": "Mint Report"}
    ]


def test_m2_report_required_and_refuses_numista_mobile(tmp_path: Path):
    """M-2: --report is required and refuses any path under numista_mobile/."""
    inp = _write_jsonl(tmp_path / "m.jsonl", [{"nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1"}])
    out = tmp_path / "out.json"

    with pytest.raises(SystemExit):
        bpc.main(["--mode", "full", "--input", str(inp), "--output", str(out)])

    with pytest.raises(ValueError, match="numista_mobile"):
        bpc.main([
            "--mode", "full",
            "--input", str(inp),
            "--output", str(out),
            "--report", "numista_mobile/assets/catalog/build_report.json",
        ])

    abs_mobile_report = REPO_ROOT / "numista_mobile" / "build_report.json"
    with pytest.raises(ValueError, match="numista_mobile"):
        bpc.main([
            "--mode", "full",
            "--input", str(inp),
            "--output", str(out),
            "--report", str(abs_mobile_report),
        ])


def test_n1_reproducible_across_pythonhashseed(tmp_path: Path):
    """N-1: two builds with different PYTHONHASHSEED values produce byte-identical output."""
    base_path = tmp_path / "base.json"
    base_path.write_text(
        json.dumps([
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "mintage": {"value": 100, "label": "old", "source_url": None},
                "figures": {"mintage": {"value": 100, "unit": "pieces", "label": "old", "source_url": None}},
                "sources": [],
                "social_posts": [
                    {"date_et": "2026-11-17", "role": "launch", "url": "https://x.com/a", "platform": "x"}
                ],
                "is_pre_federal": False,
                "is_placeholder": False,
            }
        ]),
        encoding="utf-8",
    )
    fold = _write_jsonl(
        tmp_path / "fold.jsonl",
        [
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "mintage",
                "new_value": {"source_url": "https://usmint.gov/1", "label": "Mint", "value": 200},
            },
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "figures.mintage",
                "new_value": {"source_url": "https://usmint.gov/1", "unit": "pieces", "label": "Mint", "value": 200},
            },
            {
                "nac_code": "NAC1.CN.US.1C.TEST.1800.P.BASE.1",
                "field": "sources",
                "new_value": [{"title": "Mint Report", "url": "https://usmint.gov/1", "label": "US Mint"}],
            },
        ],
    )
    script = str(REPO_ROOT / "tools" / "catalog" / "build_public_catalog.py")
    outputs = []
    for seed in ("1", "2"):
        out = tmp_path / f"out_{seed}.json"
        rep = tmp_path / f"rep_{seed}.json"
        env = os.environ.copy()
        env["PYTHONHASHSEED"] = seed
        proc = subprocess.run(
            [
                sys.executable, script,
                "--mode", "fold1",
                "--base", str(base_path),
                "--folds", str(fold),
                "--output", str(out),
                "--report", str(rep),
            ],
            env=env,
            capture_output=True,
            text=True,
        )
        assert proc.returncode == 0, proc.stderr
        outputs.append(out.read_bytes())
    assert outputs[0] == outputs[1]


def test_m1_fail_closed_types_and_nested_values():
    """M-1 residual: filter_* helpers and sanitize_social_posts fail closed on wrong types/nested values."""
    with pytest.raises(TypeError):
        bpc.filter_mintage_dict(["gsid_x"])
    with pytest.raises(TypeError):
        bpc.filter_mintage_dict({"value": {"secret": "leak"}})
    with pytest.raises(TypeError):
        bpc.filter_mintage_dict({"value": 100, "source_url_2": {"nested": "https://bad"}})
    with pytest.raises(TypeError):
        bpc.filter_figures_metric_dict({"value": {"secret": "leak"}})
    with pytest.raises(TypeError):
        bpc.filter_sources_list("plain string sources")
    with pytest.raises(TypeError):
        bpc.sanitize_social_posts([{"nac_code": "X", "social_posts": [{"platform": ["x"]}]}])


@pytest.mark.parametrize(
    "bad_report_path",
    [
        "tools/../numista_mobile/build_report.json",
        "NUMISTA_MOBILE/build_report.json",
        "Numista_Mobile /build_report.json",
        r"numista_mobile\foo\build_report.json",
    ],
)
def test_n1_minor_normalized_report_path_refusal(bad_report_path: str):
    """CR n-1: validate_report_path normalizes .., case, trailing spaces, and backslashes."""
    with pytest.raises(ValueError, match="numista_mobile"):
        bpc.validate_report_path(bad_report_path)
