# PRE-LAUNCH SCAN REPORT ($Mode Mode)

- **Status:** **🟡 PASS WITH HOLDS (Quick Mode Only — Run -Mode Full + Gate 9 Before Launch)**
- **Scan Timestamp:** 2026-11-15 11:09:56
- **Git Branch / SHA:** `agent/fix-pr289-ci` @ `9fabd1fd4f6cbc5aeaad59a4eb807a2f09f60d31`
- **Automated Score:** **85 / 85** (Full Gate 9 adds 5 pts manual Eric Sign-Off = 100 pts)

| Gate | Domain | Status | Score | Duration | Detail |
|---|---|---|---|---:|---|
| **Gate 0** | Git Hygiene, origin/dev Sync & .env/.venv | 🟢 PASS | 5 / 5 | 9.3s | All assertions passed |
| **Gate 1** | Gemini 4 Model Governance & Config Parity | 🟢 PASS | 10 / 10 | 22.7s | All assertions passed |
| **Gate 2** | Security, Route Parity, Auth & Firestore/Storage | 🟢 PASS | 20 / 20 | 181.7s | All assertions passed |
| **Gate 3** | Backend Pytest, Hardware Filter & Container Parity | 🟢 PASS | 15 / 15 | 1418.8s | All assertions passed |
| **Gate 4** | Flutter Analyze, Track Suites & Release Web Build | 🟢 PASS | 15 / 15 | 1482.8s | All assertions passed |
| **Gate 5** | Domain Invariants (35 Programs, 2-Field Mint, CPG, Estate) | 🟢 PASS | 10 / 10 | 87.9s | All assertions passed |
| **Gate 6** | Cloud Run Secret Bindings & Live Endpoint Probes | 🟢 PASS | 10 / 10 | 27.6s | All assertions passed |

## Holds & Caveats
- Cloud Run numista-backend missing pre-launch bindings: STRIPE_SECRET_KEY, CRON_SECRET (must be bound in GCP before -Mode Full Launch Gate)

