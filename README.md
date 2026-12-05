# Waylaid Wise

Which Waylaid Crate gets you Merchant's Favor cheapest **right now**, and buys it.

A Waylaid Crate is filled with any **one** of several bundles (20 Briarthorn, or 10 Mageroyal, or ...), sealed, and handed in at your faction's trade camp for Merchant's Favor. Crates don't pay the same: raw goods pay 5/10/15 favor by tier (Apprentice/Journeyman/Expert), made goods (fabrics, ingots, parts) pay double. Waylaid Wise prices every crate as

> **cost per favor = (1 crate + the cheapest bundle that fills it) / favor**

from the last AH scan, buying the actual listings from the cheapest up (so 10 cheap units and 10 expensive ones count as what they really cost), then buys the winner's crate and ingredients.

## Use

- `./install.sh` links this folder into WoW Forever's AddOns folder (once).
- Open the Auction House and click **Waylaid Wise** under its window (it no longer opens by itself; `/waylaid autoopen` brings that back). The button shares one row under the AH with Auction Tides, Farm Folio and VendorPrinter (`AHButtons.lua`). If the prices are over 10 minutes old, a small **Scan the Auction House?** window asks first: **Full scan (every addon)** (when the 15-minute cooldown allows it), **WaylaidWise: Check crates**, or **Not now**. It's one window shared with AuctionTides and VendorPrinter, so you only get asked once. `/waylaid onopen auto` checks right away instead; `off` never asks.
- The list shows **all 30 crates** (scroll for more), sorted by **Per favor**; crates nothing can be priced for go last, and crates above your level are marked "(level 35)". The status line counts them ("30 crates, 28 priced, 8 above your level"). The plan always picks the best crate your level can use, shown in green. Hover a crate for every bundle that fills it and what each costs. Click a crate to plan that one instead of the best (click it again, or the top row, to follow the best).
- The plan shows the crate and the bundle, what's in your bags, and what's still to buy. **Buy** buys the next item: the first click asks the AH for the live price, the second confirms it. Repeat until it says "You have everything: fill the crate".
- If the live price is more than 10% above the scan (`/waylaid tolerance`), the purchase is cancelled and nothing is bought: the AH changed, so scan again.

| Command | What it does |
| --- | --- |
| `/waylaid` | Open or close the window |
| `/waylaid best` | The best crate and what to buy, in chat |
| `/waylaid scan` | Check crate and ingredient prices (AH open) |
| `/waylaid full` | Full AH scan (the server allows one per 15 minutes) |
| `/waylaid favor <crate> <n>` | Set a crate's real favor, e.g. `/waylaid favor artisan ore 20`; `/waylaid favor reset <crate>` undoes it |
| `/waylaid tolerance <0-50>` | How far above the scanned price a purchase may go (default 10%) |
| `/waylaid filter` | List every crate (default), or only those your level can use |
| `/waylaid autoopen` | Open the window with the AH (off: use the Waylaid Wise button under the AH window) |
| `/waylaid onopen ask\|auto\|off` | Old prices when the AH opens: ask whether to scan (default), check right away, or nothing |
| `/waylaid log [n]`, `level`, `echo`, `clear` | The action log (also in `WTF/Account/<ACCOUNT>/SavedVariables/WaylaidWise.lua`) |

## Prices

- **Full AH scans** are read whenever one arrives, whoever asked for it (the shared prompt's Full scan, VendorPrinter, AuctionTides). That gives every listing of every crate and ingredient.
- **Scan crates** is the fast way between full scans. A quick pass asks for the cheapest price and total count of all ~110 crates and ingredients (3 requests). Then it searches the real listings only for the items of the current best plan, again and again until the best plan is priced from real listings. The quick price is the lowest anything can cost, so a crate that loses at quick prices can't win at real ones: a handful of searches confirm the winner.
- A `*` after a total means it is still a cheapest-listing price (the real cost may be a little higher). Picking such a crate checks its real listings.
- Items already in your bags are counted at market price in the ranking, so crates compare fairly. The plan only buys what you're missing.

## Favor values

The crates, their bundles and their favor come from FojjiCore: Professions (`Data/Favor.lua`). If FojjiCore is installed and knows a value this copy doesn't, it is used. The 8 Artisan crates' favor isn't known yet: they're guessed as 20 (raw goods) and 40 (made goods), following the pattern, and shown as `~20` / `~40`. Once you've turned one in, set the real value with `/waylaid favor <crate> <n>`.

## Status

v0.1.0, 2026-11-29. Passes the sandbox use cases `WaylaidWise/best-crate` (on real AH data imported from the client: the auto scan confirms Journeyman Ingots at 1s 35c per favor, ahead of Journeyman Parts at 1s 35.65c, and buys the crate and 10 ingots in 4 clicks), `price-guard` and `full-scan`. **Not tested in game yet.** Check these first:

1. Does the auto scan finish when the AH opens (`/waylaid log` shows "Crate scan done")?
2. Does Buy work for crates and ingredients (two clicks each)? If the client wants something else, `/waylaid log` shows where it stopped.
3. Are crates single-stack items on this client? Both cases are handled, but only the stackable one is tested.
