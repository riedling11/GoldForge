GoldForge 0.7.3 (test build) for WoW: Forever, by Riedling
==========================================================

GoldForge ranks the ways YOUR character can make gold right now: what to craft, which
recipes are worth learning, what to sell raw, which mobs to farm, where to fish and
gather, and which vendor items resell for a profit on the auction house.
Type /gf to open it. The Guide button (or /gf guide) explains every tab.


You need
--------
- Auctionator (all prices come from its auction house scans).
- One full Auctionator scan at the auction house before the numbers mean anything.
  Re-scan every few days; Best now warns you when prices are older than 3 days.


Install
-------
1. Close the game.
2. Unzip so the folder sits at:
     World of Warcraft\_forever_\Interface\AddOns\GoldForge\GoldForge.toc
   (if you end up with GoldForge\GoldForge\..., move the inner folder up one level)
3. Start the game. Make sure GoldForge and Auctionator are ticked in the AddOns list.


First 10 minutes
----------------
1. Go to the auction house and run a full Auctionator scan.
2. Open each of your profession windows once (that's how GoldForge learns your recipes).
3. Type /gf and open "Best now". Its checklist tells you anything still missing.
4. Hover any row for the full math; click a row to set a map pin or make a shopping list.


The tabs
--------
Best now    The top picks from every other tab, side by side.
Crafting    Recipes you know, ranked by profit per craft (sale price minus materials).
Learn       Recipes you don't know yet, what they cost to learn, where, and how many
            crafts pay that back. Click to pin the closest trainer or vendor.
Sell raw?   Whether a material is worth more sold as-is than crafted.
Mobs        Gold per hour from mobs near your level. Search box: type part of a name or
            zone ("elder grey"). Right-click a row to hide a mob.
            Hostile mobs in the world also show their value per kill in their tooltip,
            with vendor and AH prices for their drops (hold Shift for all of them).
            When ForeverDB has no drop rates for a mob yet, it says so; after you've
            looted it 5 times, your own loot gives the number. The "Mob tooltips"
            button on this tab turns it off.
Fishing     Gold per hour by fishing zone at your skill.
Gathering   Herbalism and mining zones by gold per hour.
Flips       Limited-stock vendor items that sell for more on the auction house.


Settings
--------
Esc > Options > AddOns > GoldForge, or /gf options. /gf help lists the slash commands.


How to read the numbers
-----------------------
- Sale prices are conservative: the lower of today's AH price and its 14-day average.
- Farming per hour starts from an assumed 60 kills an hour and switches to YOUR measured
  rate after about 10 minutes of looting a mob.
- An orange "!" means you'd produce more per hour than the AH usually has listed;
  selling it all would push the price down.
- Coin per kill shows "est" until you've looted a mob 3 times yourself.


Testing: what I'd like to hear
------------------------------
- Anything that looks wrong: a price, a mob that's friendly to you, a pin in the
  wrong place, a recipe you can't actually learn.
- Lua errors. Turn them on with:  /console scriptErrors 1
- With any report, include: a screenshot, your level and professions, and the output
  of /gf status.


Credits and license
-------------------
Recipe, trainer, vendor, mob and gathering data: ForeverDB.net (https://foreverdb.net),
licensed GPL v3.0.
GoldForge is licensed under the GNU General Public License v3.0; see LICENSE.txt.
