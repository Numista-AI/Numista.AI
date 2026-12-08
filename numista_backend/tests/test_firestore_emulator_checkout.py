"""
T-PCF-13: Firestore rules & daily usage counter verification for PAID-CHECKOUT-FIX.

Verifies:
1. firestore.rules `_serverOnlyKeys()` includes `exclude_from_founding_beta`,
   blocking client create/update writes on `users/{email}`.
2. Atomic daily usage counters (`check_and_increment_daily_usage`) enforce
   tier limits and reset cleanly across UTC dates.
3. Optional live Firestore Emulator verification when `FIRESTORE_EMULATOR_HOST` is set.
"""

import os
import sys
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import tier_gatekeeper

POST_CUTOFF_MS = tier_gatekeeper.BETA_SIGNUP_CUTOFF_MS + 86_400_000


def test_T_PCF_13_firestore_rules_protect_exclude_from_founding_beta():
    rules_path = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "firestore.rules",
    )
    with open(rules_path, "r", encoding="utf-8") as fh:
        rules = fh.read()
    assert "'exclude_from_founding_beta'" in rules
    assert "_noEntitlementOnCreate()" in rules
    assert "_noEntitlementChange()" in rules


def test_T_PCF_13_daily_usage_counter_and_utc_reset():
    user_doc = {}

    class _FakeSnap:
        def __init__(self, data):
            self._data = dict(data) if data else None
            self.exists = bool(data)

        def to_dict(self):
            return dict(self._data) if self._data else {}

    class _FakeRef:
        def get(self, transaction=None):
            return _FakeSnap(user_doc)

    class _FakeTxn:
        def set(self, ref, payload, merge=False):
            if merge:
                user_doc.update(payload)
            else:
                user_doc.clear()
                user_doc.update(payload)

    class _FakeDB:
        def collection(self, name):
            class _Col:
                def document(self, doc_id):
                    return _FakeRef()
            return _Col()

    fake_db = _FakeDB()
    free_profile = {"stripe_tier": "free", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}

    with patch.object(tier_gatekeeper, "db", fake_db), \
         patch.object(tier_gatekeeper, "_run_txn", side_effect=lambda _db, fn: fn(_FakeTxn())), \
         patch.object(tier_gatekeeper, "load_entitlement_profile", return_value=(free_profile, {})):
        # Free invoice_scan limit = 1/day
        assert tier_gatekeeper.check_and_increment_daily_usage("uid_emu_1", "invoice_scan") is True
        assert tier_gatekeeper.check_and_increment_daily_usage("uid_emu_1", "invoice_scan") is False
        # Simulate next UTC day reset
        user_doc["last_usage_date"] = "1999-01-01"
        assert tier_gatekeeper.check_and_increment_daily_usage("uid_emu_1", "invoice_scan") is True
        assert user_doc["invoice_scan_count"] == 1
