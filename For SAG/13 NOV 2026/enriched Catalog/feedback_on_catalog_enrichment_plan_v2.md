This V2 iteration is a massive improvement over V1—grounding the plan in the exact SQLite schemas, providing the concrete `LEFT JOIN` diff query, and introducing a timestamped `.bak` guardrail alongside `--dry-run` elevates this from a rough outline to an actionable engineering specification. Evaluating this as a senior data-engineering plan, it now sits at an **Outstanding** proficiency level.

You requested a numeric score, so I assign this a **97/100**.

You closed almost all the architectural gaps from the initial review. To lock in a truly bulletproof **100/100** before running any enrichment scripts, there are two subtle data-integrity edge cases to resolve:

* **SQLite `NULL` String Concatenation Trap in Phase 1**

  * *The text:* In §1.1, the exact SQL diff query joins the tables using: `ON dr.doc_id = 'ref_coin_type_' || CAST(c.id AS TEXT) WHERE dr.id IS NULL`.

  * *The issue:* While `c.id` is an integer primary key here, if `dr.doc_id` contains empty strings or whitespace in legacy rows, or if you ever run a similar query without `CAST`, SQLite string concatenation (`||`) propagates `NULL` if *either* operand is `NULL`. More importantly, relying solely on `doc_id` string matching ignores rows in `definitive_reference` that might already exist for that coin with a `NULL` or legacy `doc_id` format, risking duplicate promotions in Phase 2.

  * *Next step:* Could you add a secondary deduplication check in Phase 2 (§2.3) so `enrich_catalog.py` checks for an existing `(year, denomination, mint_mark, variety, series)` tuple in `definitive_reference` before inserting a new row, rather than relying exclusively on `doc_id`?

* **Incomplete Scope in Phase 2 Eligibility (`Foreign / Other`)**

  * *The text:* In §2.3, the deterministic eligibility rules state that *any* `coins` row not in `definitive_reference` is eligible for promotion if it has a `title`, `issuer`, and parsable `year`. Meanwhile, the Phase 1 sample table shows ~3,900 rows in the `Foreign / Other` bucket.

  * *The issue:* Your title and Phase 3 focus specifically on **US/Territory Legal Tender**, yet the Phase 2 rule as written would promote all 3,900+ foreign coins and exonumia into `definitive_reference` at once—potentially polluting your US legal tender baseline with thousands of unverified foreign rows if a regex misparses a foreign date.

  * *Next step:* Will you update §2.3 to explicitly scope Phase 2 promotion to `issuer_bucket IN ('United States', 'US Territory')` (or require a `--scope us-only` default flag on `enrich_catalog.py`) so foreign rows remain safely in `coins` until explicitly requested?

Which of these two final data-integrity safeguards would you like to tackle first to reach 100/100?