"""Phase 2 catalog enrichment script for numista_coins.db.

Safely promotes eligible un-enriched `coins` rows into `definitive_reference`
without deleting any rows from either table. Defaults to --dry-run and --scope us-only.
"""

import argparse
import datetime
import os
import re
import shutil
import sqlite3

DB_PATH = os.path.join("numista_backend", "database", "numista_coins.db")
BACKUP_DIR = os.path.join("numista_backend", "database", "backups")

US_TERRITORIES = {
    "Philippines",
    "Puerto Rico",
    "Hawaii",
    "Panama Canal Zone",
    "Danish West Indies",
    "Guam",
}

YEAR_RE = re.compile(r"\b(1[7-9]\d{2}|20[0-2]\d|2030)\b")
MINT_RE = re.compile(r"\b(1[7-9]\d{2}|20[0-2]\d|2030)[-\s]?(CC|D|S|P|W|O|M)\b")


def get_issuer_bucket(issuer: str) -> str:
    if issuer == "United States":
        return "United States"
    if issuer in US_TERRITORIES:
        return "US Territory"
    return "Foreign / Other"


def parse_year_and_mint(title: str) -> tuple[str, str]:
    mint_match = MINT_RE.search(title)
    if mint_match:
        return mint_match.group(1), mint_match.group(2)
    year_match = YEAR_RE.search(title)
    if year_match:
        return year_match.group(1), ""
    return "", ""


def backup_database(db_path: str, backup_dir: str) -> str:
    os.makedirs(backup_dir, exist_ok=True)
    ts = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    bak_path = os.path.join(backup_dir, f"numista_coins_{ts}.db.bak")
    shutil.copy2(db_path, bak_path)
    return bak_path


def main() -> None:
    parser = argparse.ArgumentParser(description="Enrich definitive_reference from coins.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Preview changes without writing (default).")
    mode.add_argument("--execute", action="store_true", help="Backup DB and commit promotions.")
    parser.add_argument(
        "--scope",
        choices=["us-only", "all"],
        default="us-only",
        help="Scope of coins to promote (default: us-only).",
    )
    args = parser.parse_args()
    execute = args.execute

    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()

    existing_doc_ids = {
        r[0] for r in cur.execute("SELECT doc_id FROM definitive_reference WHERE doc_id IS NOT NULL").fetchall()
    }
    existing_tuples = {
        (
            (r[0] or "").strip(),
            (r[1] or "").strip().lower(),
            (r[2] or "").strip().upper(),
            (r[3] or "").strip().lower(),
            (r[4] or "").strip().lower(),
        )
        for r in cur.execute(
            "SELECT year, denomination, mint_mark, variety, series FROM definitive_reference"
        ).fetchall()
    }

    candidates = cur.execute(
        "SELECT id, title, issuer, value, composition, category FROM coins"
    ).fetchall()

    to_insert = []
    skipped_scope = 0
    skipped_doc_id = 0
    skipped_no_year = 0
    skipped_dup_tuple = 0

    for cid, title, issuer, value, composition, category in candidates:
        title = (title or "").strip()
        issuer = (issuer or "").strip()
        if not title or not issuer:
            continue

        bucket = get_issuer_bucket(issuer)
        if args.scope == "us-only" and bucket not in ("United States", "US Territory"):
            skipped_scope += 1
            continue

        doc_id = f"ref_coin_type_{cid}"
        if doc_id in existing_doc_ids:
            skipped_doc_id += 1
            continue

        year, mint_mark = parse_year_and_mint(title)
        if not year:
            skipped_no_year += 1
            continue

        denomination = (value or "").strip() or (category or "").strip() or "Unknown"
        variety = title
        series = (category or "").strip() or issuer
        dedup_key = (year, denomination.lower(), mint_mark.upper(), variety.lower(), series.lower())

        if dedup_key in existing_tuples:
            skipped_dup_tuple += 1
            continue

        existing_tuples.add(dedup_key)
        to_insert.append(
            (
                year,
                denomination,
                mint_mark,
                variety,
                f"Promoted from coins.id={cid}",
                series,
                "coin",
                doc_id,
                "",
                "",
                (composition or "").strip(),
            )
        )

    print(f"Mode: {'EXECUTE' if execute else 'DRY-RUN'} | Scope: {args.scope}")
    print(f"Eligible rows to insert: {len(to_insert)}")
    print(
        f"Skipped -> scope: {skipped_scope}, existing_doc_id: {skipped_doc_id}, "
        f"no_parsable_year: {skipped_no_year}, duplicate_tuple: {skipped_dup_tuple}"
    )

    if execute and to_insert:
        bak_path = backup_database(DB_PATH, BACKUP_DIR)
        print(f"Backup created: {bak_path}")
        cur.executemany(
            """
            INSERT INTO definitive_reference (
                year, denomination, mint_mark, variety, note, series,
                category, doc_id, design_obverse, design_reverse, composition
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            to_insert,
        )
        conn.commit()
        print(f"Committed {len(to_insert)} rows into definitive_reference.")

    conn.close()


if __name__ == "__main__":
    main()
