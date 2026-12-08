from datetime import datetime, timezone
import os
import sys

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from services import sba_vetcert_config as svc


def test_default_params_match_flag_on_auth_and_preserve_off_switch():
    assert svc.DEFAULT_PARAMS["sba_vetcert_display_enabled"] is True
    assert svc.DEFAULT_PARAMS["sba_vetcert_lapsed"] is False
    assert svc.DEFAULT_PARAMS["sba_vetcert_sunset_utc"] == "2029-12-05T23:59:59Z"
    assert (
        svc.DEFAULT_PARAMS["sba_vetcert_listing_url"]
        == "https://search.certifications.sba.gov/profile/XTPVBN1JKY68/283S7"
    )
    assert svc.DEFAULT_PARAMS["sba_vetcert_listed_name"] == "SGROUP LLC"
    assert svc.DEFAULT_PARAMS["sba_vetcert_schema_enabled"] is False


def test_evaluate_gate_active_before_sunset():
    now = datetime(2026, 12, 8, 12, 0, tzinfo=timezone.utc)
    assert svc.evaluate_sba_vetcert_gate(svc.DEFAULT_PARAMS, now_utc=now) is True


def test_evaluate_gate_off_when_display_disabled():
    params = dict(svc.DEFAULT_PARAMS, sba_vetcert_display_enabled=False)
    assert svc.evaluate_sba_vetcert_gate(params) is False


def test_evaluate_gate_off_when_lapsed_true():
    params = dict(svc.DEFAULT_PARAMS, sba_vetcert_lapsed=True)
    assert svc.evaluate_sba_vetcert_gate(params) is False


def test_evaluate_gate_off_at_or_after_sunset_and_on_malformed_sunset():
    sunset = datetime(2029, 12, 5, 23, 59, 59, tzinfo=timezone.utc)
    assert svc.evaluate_sba_vetcert_gate(svc.DEFAULT_PARAMS, now_utc=sunset) is False
    after = datetime(2029, 12, 6, 0, 0, 0, tzinfo=timezone.utc)
    assert svc.evaluate_sba_vetcert_gate(svc.DEFAULT_PARAMS, now_utc=after) is False
    before = datetime(2029, 12, 5, 23, 59, 58, tzinfo=timezone.utc)
    assert svc.evaluate_sba_vetcert_gate(svc.DEFAULT_PARAMS, now_utc=before) is True

    for bad_sunset in ("", "not-a-date", "2029-12-05T23:59:59"):
        params = dict(svc.DEFAULT_PARAMS, sba_vetcert_sunset_utc=bad_sunset)
        assert svc.evaluate_sba_vetcert_gate(params, now_utc=before) is False


def test_force_off_env_kill_switch_overrides_on(monkeypatch):
    monkeypatch.setenv("SBA_VETCERT_FORCE_OFF", "true")
    assert svc.evaluate_sba_vetcert_gate(svc.DEFAULT_PARAMS) is False


def test_fetch_remote_config_fails_closed_on_exception(monkeypatch):
    svc.clear_cache_for_test()
    import firebase_admin.remote_config as fb_rc

    def _boom():
        raise RuntimeError("IAM missing")

    if hasattr(fb_rc, "get_server_template"):
        monkeypatch.setattr(fb_rc, "get_server_template", _boom)
    else:
        monkeypatch.setattr(fb_rc, "get_template", _boom)

    params = svc.fetch_remote_config_params(force_refresh=True)
    assert svc.evaluate_sba_vetcert_gate(params) is False
    svc.clear_cache_for_test()
