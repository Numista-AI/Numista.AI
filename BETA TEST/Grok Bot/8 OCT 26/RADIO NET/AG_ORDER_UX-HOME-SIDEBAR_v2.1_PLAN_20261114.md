# ORDER FOR ANTIGRAVITY: UX-HOME-SIDEBAR v2.1, PLAN ONLY
From Chief of Staff for Eric Seaman, 14 Nov 2026. This replaces the earlier UX-HOME-SIDEBAR baton.

## Task
Write an implementation PLAN (no code, no branch, no deploy) to build the approved Home screen and sidebar design in this folder. Read SPEC_v2_1.md and every PNG here first.
Approvals: Eric t52u (11 Nov), t2789u, t2796u, t62u (14 Nov). Reviews: CoS 99, Grok 99, second reviewer 100.

## Split into two pieces
- Piece 1: the sidebar and phone menu. Items: Add to collection, Home, My Collection, Coin Programs, Wishlist, Review, then the accordion groups Research, Estate & Transfers, and Settings & Help, with the exact sub-items from the spec. Desktop uses an inline accordion with one group open at a time; the phone uses a labeled Menu button, a full-screen menu and drill-ins with Back.
- Piece 2: Home. The Ask Morgan card on top, Collection value hidden behind Show value / Hide value, Coin program progress, Your next action, Recently added, plus the empty, loading and error states. The phone also has an Add to collection button on Home.

## Build rules (must be in the plan and tested)
1. Never ship the concept SVG coins. Use real catalog or user photos, and fall back to the No photo yet tile.
2. Collection value is hidden by default. No dollar figures show until the user taps Show value.
3. All text 18px or larger, tap targets 56px tall, every icon labeled, AAA contrast using the spec palette.
4. Don't rename or remove existing pages; only regroup them as in the spec.
5. Wishlist auto-fill from coin programs is OUT of scope (a separate plan).

## Plan must include
file:line for every change, the base commit (use ca4e3d33, never a3d7dca2 or the held commits), widget/screen tests per rule above, 1440/1024/390 screenshots plan, and rollback.

## Gates
CoS score 95+, then full-plan SAG 95+, then Eric's typed YES before any build. Deploy needs its own YES. Field Tester scores the preview, then UX Designer reviews it.
