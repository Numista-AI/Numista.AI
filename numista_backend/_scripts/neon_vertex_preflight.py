"""Deploy-time Vertex global probe for gemini-4-neon.

Do not run this against live credentials from CI or from this pull request.
Pass is HTTP 200 from location global. Never retry against us-central1.
Print only the status and yes/no. Do not print tokens, keys, or response bodies.
"""

from __future__ import annotations

import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from config import assert_neon_location, gemini4_thinking_config  # noqa: E402
from google.genai import types as genai_types  # noqa: E402

PROJECT_ID = "studio-9101802118-8c9a8"
LOCATION = "global"
MODEL_ID = "gemini-4-neon"
PROMPT = "Reply with ok."


def probe(client, *, location: str = LOCATION) -> int:
    """Return 0 on HTTP 200 from global, 1 otherwise."""
    loc = assert_neon_location(location)
    try:
        client.models.generate_content(
            model=MODEL_ID,
            contents=PROMPT,
            config=genai_types.GenerateContentConfig(
                thinking_config=gemini4_thinking_config(MODEL_ID, "low"),
            ),
        )
    except Exception as exc:
        status = getattr(exc, "status_code", None) or getattr(exc, "code", None) or "error"
        print(f"status={status} ok=no location={loc}")
        return 1
    print(f"status=200 ok=yes location={loc}")
    return 0


def main() -> int:
    from google import genai

    client = genai.Client(vertexai=True, project=PROJECT_ID, location=LOCATION)
    return probe(client, location=LOCATION)


if __name__ == "__main__":
    raise SystemExit(main())
