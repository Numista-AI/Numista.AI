# Agent Drive Routing & Drop-Box Protocol (`KMA1` / `b1912742`)

**Status:** Built on branch `build/kma-wave3-inbox-and-first60s-ea3b612e` from `origin/main` `ea3b612ec0fd39699d215287d29b5647d57e505e` (`ea3b612e`).
**Main POC:** AG Battle Plan Coordinator (`13be9389-2129-45b5-bf7a-efa00cf168e3`)

## 1. Chat ID Registry

| Role / Call Sign | 8-Char Chat ID | Notes |
|---|---|---|
| AG Battle Plan Coordinator | `13be9389` | Full ID: `13be9389-2129-45b5-bf7a-efa00cf168e3`; KMA1-KMA5 Main POC |
| Offline Camera Lot Workflow Plan | `0e82e052` | QR-LABEL-LINKS-AJSCOLLECTIONS |
| FIN OPS | `ec46d6ac` | Assigns 4:00-8:00 AM ET deployment windows |
| Deployment Agent Handover | `bfb52576` | Full ID: `bfb52576-48f8-450f-8f74-8666ff545812`; sole `main` merger & Cloud Run/Hosting deployer |
| Field Tester | `824651c6` | Independent P28 smoke verification |
| Newly spawned peer chats | *Pending CoS confirmation* | Add to this table only after CoS registers the new UUID8 |

## 2. Mandatory 6-Line Guard Header

Every `TO_<CHAT8>_*.md` order drop and prompt must begin with these 6 lines:

```text
FROM: <Sender Call Sign>
TO: <Target Call Sign>
TARGET_CHAT_ID: <target 8-char lowercase hex chat ID>
TOPIC: <SHORT_UPPERCASE_TOPIC>
CREATED_ET: <YYYY-MM-DD HH:MM ET>
AUTHORITY: <PLAN-ONLY | READ-ONLY | AUTH_BUILD_DEC | AUTH_DEPLOY_DEC>
```

### Misroute Fail-Closed Rule
Any agent receiving a prompt or Drive order whose `TARGET_CHAT_ID` does not match its own Conversation ID **MUST** halt immediately before executing tool calls or file writes and reply:

```text
WRONG CHAT — Route to <TARGET_CALLSIGN> (<TARGET_CHAT8>)
```

## 3. Drop-Box File Naming & Deterministic 1-Call Pairing

Canonical folder: `Google Drive -> Numista.Ai -> Numista_HQ -> ORDERS_AND_CARDS` (`1zgDnhNGIVKxhSFZ9vAiwySL4Lwtqe7vy`), inside dated daily subfolders (e.g., `17 DEC 2026`, `12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw`).

- **Inbound order:** `TO_<TARGET_CHAT8>_<TOPIC>_<YYYYMMDD>_<HHMM>ET.md`
- **Acknowledgement (written by recipient):** `ACK_<CHAT8>_<TOPIC>_<YYYYMMDD>_<HHMM>ET.md` (reference the `TO_*` Drive ID in the body and optionally include the 8-char `TO_` Drive ID prefix `<TO_ID8>` in the ACK filename).
- **1-API-Call Pairing Rule (`scripts/check_agent_inbox.ps1`):**
  - Default execution runs **1** `gdrive readonly ls <FolderId> --max 0 --json` call.
  - A `TO_ORDER` is marked `hasAck = true` only when a matching `ACK_<CHAT8>_*` exists with `ACK.modifiedTime >= TO.modifiedTime` and either identical `<TOPIC>` or `<TO_ID8>` in the ACK filename. A newer `TO_` after an older `ACK_` on the same topic stays `hasAck = false`.
  - `AUTH_*` / `DEPLOY_*` cards are matched by **filename only** (`^(AUTH|DEPLOY)_.*<ChatId>.*\.md$`) to preserve the 1-API-call quota invariant.
  - `-SinceUtc` filters returned items to `modifiedTime >= SinceUtc`; omitting `-SinceUtc` scans all files in the folder.
  - `-VerifyAckBodies` defaults to `$false`; if explicitly enabled by an operator, inter-call spacing of `>= 8s` is enforced.
  - HTTP `403` / `RATE_LIMIT_EXCEEDED` retries are strictly capped at 2 retries (`20s`, then `40s`) before clean exit code `3`.

## 4. Governance & Hard Locks (`KMA1` + GEM `M1-M5`)

1. **Zero Extra Spend & Zero New Packages:** Uses only Windows PowerShell 5.1 (strictly no PS7-only `??` / `?:` operators) and the pre-installed `gdrive` CLI.
2. **Sole-Writer Lock (`GEMINI.md` Rule 1):** `scripts/check_agent_inbox.ps1` never modifies `00_MISSION_CONTROL`, `00_STATUS_BOARD.md`, `01_DECISION_LOG.md`, or `02_REVIEW_QUEUE.md`, and never writes to Drive or legacy `RADIO NET` / `INBOX`.
3. **Secret Hygiene:** Never reads, prints, or references `.doorbell/ag_doorbell_key.txt`, `.env`, keys, or tokens.
4. **Testing & Account Isolation:** Preview/live testing runs **only** as `grokbot@numista.ai`; zero AJ account (`alex...` / AJ) touches or writes.
5. **Transport & Git Security:** SSL verification stays intact at all times (`git -c http.sslBackend=openssl`); never disable SSL.
6. **Deploy Authority & Cloud Run Scaling:** `Deployment Agent Handover (bfb52576-48f8-450f-8f74-8666ff545812)` is the sole merger/deployer after Eric's typed `YES DEPLOY`. Cloud Run `--min-instances` / `--max-instances`: **N/A — local PowerShell script & documentation only, zero Cloud Run deploy**.
7. **Standing Holds In Force:** `41b8bd5f`, `1799 $5`, `19-20 Nov`, and `DEC-025 (e4deffb0)` remain active and untouched.
