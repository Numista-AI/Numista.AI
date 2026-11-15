# ORDER FOR ANTIGRAVITY: WISHLIST AUTO-FILL FROM COIN PROGRAMS, PLAN ONLY
From Chief of Staff for Eric Seaman (t2796u), 14 Nov 2026.

## What Eric wants
When a user owns coins from an official US Mint program (for example, 50 State Quarters), the coins they still need to finish it, including each mint mark (P, D, S and so on), are added to their Wishlist automatically. Users can still add or delete coins, and they can share the list with family or friends as a Christmas or birthday wish list.

## What exists today (CoS check of code at d132da60, 12 Nov)
- numista_mobile/lib/services/wishlist_service.dart has addToWishlist, removeFromWishlist, addProgramToWishlist (only called by seedInitialWishlist, which is test data), and checkMatchAndMarkAsFound.
- program_manager_screen.dart:1682 has a manual "Add Selected Coins to Wishlist / Collection" button.
- numista_backend/main.py /api/wishlist/create-share makes a share link.
- The Wishlist is stored at users/{email}/wishlist (note the known email vs uid data split; the plan must say which path it uses).
- Nothing auto-adds the missing program coins.

## Plan must cover
How missing coins are computed per program and mint mark; when auto-fill runs (and that it never re-adds a coin the user deleted); keeping the list in sync when a coin is found; the share link showing it; tests; base ca4e3d33; rollback.
Gates: CoS 95+, SAG 95+, then Eric's typed YES before any build.
