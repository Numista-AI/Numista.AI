"""T11: Dual-repo firestore.rules byte-sync check + real Firestore Emulator rules verification.

Run via:
  firebase emulators:exec --only firestore --project demo-numista-rules "<python> -m pytest ../numista_tests/test_physical_inventory_rules_emulator.py -v"
"""
import base64
import json
import os
import re
import urllib.error
import urllib.parse
import urllib.request

import pytest

# Always bypass any sandbox HTTP proxy when talking to localhost Firestore emulator
for _k in (
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "http_proxy",
    "https_proxy",
    "ALL_PROXY",
    "all_proxy",
):
    os.environ.pop(_k, None)
os.environ["NO_PROXY"] = "127.0.0.1,localhost"
os.environ["GRPC_ENABLE_HTTP_PROXY"] = "0"

_NO_PROXY_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
MOBILE_RULES = os.path.join(REPO_ROOT, "numista_mobile", "firestore.rules")
BACKEND_RULES = os.path.join(REPO_ROOT, "numista_backend", "firestore.rules")


def _extract_block(text: str, header: str) -> str:
    start = text.index(header)
    end = text.index("\n    }\n", start)
    return text[start : end + len("\n    }")]


def test_dual_repo_firestore_rules_inventory_containers_byte_sync():
    with open(MOBILE_RULES, encoding="utf-8") as fm:
        mobile_text = fm.read()
    with open(BACKEND_RULES, encoding="utf-8") as fb:
        backend_text = fb.read()

    header = "match /users/{email}/inventory_containers/{containerId} {"
    assert _extract_block(mobile_text, header) == _extract_block(backend_text, header)

    m_wild = re.findall(r"!\(sub in \[(.*?)\]\)", mobile_text, flags=re.S)
    b_wild = re.findall(r"!\(sub in \[(.*?)\]\)", backend_text, flags=re.S)
    assert len(m_wild) == 2 and len(b_wild) == 2
    assert m_wild == b_wild
    for lst in m_wild:
        assert "'inventory_containers'" in lst


def _b64url(data: dict) -> str:
    raw = json.dumps(data, separators=(",", ":")).encode("utf-8")
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def _emulator_jwt(email: str, uid: str) -> str:
    header = {"alg": "none", "typ": "JWT"}
    payload = {
        "iss": "https://securetoken.google.com/demo-numista-rules",
        "aud": "demo-numista-rules",
        "auth_time": 1700000000,
        "user_id": uid,
        "sub": uid,
        "iat": 1700000000,
        "exp": 1999999999,
        "email": email,
        "email_verified": True,
        "firebase": {
            "identities": {"email": [email]},
            "sign_in_provider": "password",
        },
    }
    return f"{_b64url(header)}.{_b64url(payload)}."


def _emulator_base() -> str:
    host = os.environ.get("FIRESTORE_EMULATOR_HOST", "").strip()
    if not host:
        pytest.skip("FIRESTORE_EMULATOR_HOST not set; run under firebase emulators:exec")
    return f"http://{host}/v1/projects/demo-numista-rules/databases/(default)/documents"


def _req(
    method: str,
    path: str,
    token: str | None,
    body: dict | None = None,
    query: str = "",
) -> tuple[int, dict]:
    url = f"{_emulator_base()}/{path.lstrip('/')}"
    if query:
        url = f"{url}?{query}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with _NO_PROXY_OPENER.open(req, timeout=10) as resp:
            raw = resp.read().decode("utf-8")
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as err:
        raw = err.read().decode("utf-8")
        try:
            parsed = json.loads(raw) if raw else {}
        except Exception:
            parsed = {"raw": raw}
        return err.code, parsed


def _admin_seed(doc_path: str, fields: dict):
    # "Bearer owner" bypasses security rules in Firestore emulator for seeding fixtures.
    st, res = _req(
        "PATCH",
        doc_path,
        "owner",
        {"fields": fields},
    )
    assert st == 200, f"Admin seed failed for {doc_path}: {st} {res}"


def test_real_firestore_emulator_physical_inventory_rules():
    owner_email = "owner@example.com"
    other_email = "other@example.com"
    owner_jwt = _emulator_jwt(owner_email, "uid_owner_1")
    other_jwt = _emulator_jwt(other_email, "uid_other_2")

    # 1. Owner create inventory_containers/BOX-001 (PATCH with currentDocument.exists=false) -> 200
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-001",
        owner_jwt,
        {
            "fields": {
                "code": {"stringValue": "BOX-001"},
                "name": {"stringValue": "Morgan Dollars Box #1"},
                "type": {"stringValue": "Box"},
                "storage_location": {"stringValue": "Safe Box 1"},
                "status": {"stringValue": "open"},
            }
        },
        query="currentDocument.exists=false",
    )
    assert st == 200

    # 2. Owner read -> 200; update status to sealed -> 200
    st, _ = _req("GET", f"users/{owner_email}/inventory_containers/BOX-001", owner_jwt)
    assert st == 200
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-001",
        owner_jwt,
        {
            "fields": {
                "code": {"stringValue": "BOX-001"},
                "name": {"stringValue": "Morgan Dollars Box #1"},
                "type": {"stringValue": "Box"},
                "storage_location": {"stringValue": "Safe Box 1"},
                "status": {"stringValue": "sealed"},
            }
        },
    )
    assert st == 200

    # 2b. Owner archive & restore status transitions ('archived' -> 'open') -> 200
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-001",
        owner_jwt,
        {
            "fields": {
                "code": {"stringValue": "BOX-001"},
                "name": {"stringValue": "Safe Box 1"},
                "type": {"stringValue": "Box"},
                "status": {"stringValue": "archived"},
            }
        },
        query="updateMask.fieldPaths=code&updateMask.fieldPaths=name&updateMask.fieldPaths=type&updateMask.fieldPaths=status",
    )
    assert st == 200

    # 3. Missing required fields OR invalid status -> 403
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-BAD",
        owner_jwt,
        {"fields": {"code": {"stringValue": "BOX-BAD"}}},
    )
    assert st == 403
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-BAD2",
        owner_jwt,
        {
            "fields": {
                "code": {"stringValue": "BOX-BAD2"},
                "name": {"stringValue": "Bad Status"},
                "type": {"stringValue": "Box"},
                "status": {"stringValue": "deleted"},
            }
        },
    )
    assert st == 403

    # 4. Owner client hard delete on inventory_containers -> 403 (allow delete: if false)
    st, _ = _req("DELETE", f"users/{owner_email}/inventory_containers/BOX-001", owner_jwt)
    assert st == 403

    # 5. Cross-user denial on inventory_containers -> 403
    st, _ = _req("GET", f"users/{owner_email}/inventory_containers/BOX-001", other_jwt)
    assert st == 403
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/inventory_containers/BOX-HACK",
        other_jwt,
        {
            "fields": {
                "code": {"stringValue": "BOX-HACK"},
                "name": {"stringValue": "Intruder"},
                "type": {"stringValue": "Box"},
                "status": {"stringValue": "open"},
            }
        },
    )
    assert st == 403

    # 6. Coins create requires is_demo: false & is_demo_cleared: false -> 200; missing -> 403
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/coins/QA-COIN-1",
        owner_jwt,
        {
            "fields": {
                "is_demo": {"booleanValue": False},
                "is_demo_cleared": {"booleanValue": False},
                "status": {"stringValue": "active"},
                "Year": {"stringValue": "1899"},
                "inventoried": {"booleanValue": True},
                "container_id": {"stringValue": "BOX-001"},
            }
        },
        query="currentDocument.exists=false",
    )
    assert st == 200

    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/coins/QA-COIN-NO-DEMO-FLAG",
        owner_jwt,
        {"fields": {"Year": {"stringValue": "1899"}}},
        query="currentDocument.exists=false",
    )
    assert st == 403

    # 7. Owner .update() check-off & soft-void Undo (status: 'voided') -> 200
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/coins/QA-COIN-1",
        owner_jwt,
        {
            "fields": {
                "status": {"stringValue": "voided"},
                "inventoried": {"booleanValue": False},
                "inventoried_qty": {"integerValue": "0"},
            }
        },
        query="updateMask.fieldPaths=status&updateMask.fieldPaths=inventoried&updateMask.fieldPaths=inventoried_qty",
    )
    assert st == 200

    # 8. Sold coin & pending-transfer currency write guards remain enforced -> 403
    _admin_seed(
        f"users/{owner_email}/coins/SOLD-COIN-1",
        {
            "is_demo": {"booleanValue": False},
            "is_demo_cleared": {"booleanValue": False},
            "status": {"stringValue": "sold"},
        },
    )
    _admin_seed(
        f"users/{owner_email}/currency/PEND-NOTE-1",
        {
            "transferStatus": {"stringValue": "pending"},
            "status": {"stringValue": "active"},
        },
    )
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/coins/SOLD-COIN-1",
        owner_jwt,
        {"fields": {"inventoried": {"booleanValue": True}}},
        query="updateMask.fieldPaths=inventoried",
    )
    assert st == 403
    st, _ = _req(
        "PATCH",
        f"users/{owner_email}/currency/PEND-NOTE-1",
        owner_jwt,
        {"fields": {"inventoried": {"booleanValue": True}}},
        query="updateMask.fieldPaths=inventoried",
    )
    assert st == 403
