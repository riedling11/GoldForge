GoldForge 1.2 for WoW: Forever, by Riedling
==========================================================

GoldForge ranks the ways YOUR character can make gold right now: what to craft, which
recipes are worth learning, what to sell raw, which mobs to farm, where to fish and
gather, and which vendor items resell for a profit on the auction house.
Type /goldforge to open it. The Guide button (or /goldforge guide) explains every tab.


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
3. Type /goldforge and open "Best now". Its checklist tells you anything still missing.
4. Hover any row for the full math; click a row to set a map pin or make a shopping list.


The tabs
--------
Best now    The top 5 from farming, crafting and flips, plus a getting-started
            checklist until GoldForge has everything it needs.
Crafting    Recipes you know, ranked by profit per craft (sale price minus materials).
            Click for an Auctionator shopping list of the materials. Once you've sold
            some, "You sell" shows your own sell rate from your auction mail.
Learn       Recipes you don't know yet, what they cost to learn, where, and how many
            crafts pay that back. Click to pin the nearest trainer or vendor.
            Green rows marked "Here" can be learned in the zone you're in.
Sell raw?   Whether a material in your bags is worth more sold as-is than crafted.
Mobs        Gold per hour from mobs near your level. Search box: type part of a name,
            zone or drop ("elder grey"); "Here" fills in your zone; "All levels" drops
            the level filter. Click to pin a mob; right-click to hide it.
            Labels after the name: Elite, Rare, Rare Elite, Boss (see below).
Fishing     Gold per hour by fishing zone at your skill.
Gathering   Herbalism and mining zones by gold per hour.
Flips       Limited-stock vendor items that sell for more on the auction house. Click to
            pin the nearest vendor; shift-click to search the AH. Darkmoon Faire vendors
            are hidden unless you tick "Include Darkmoon Faire vendors".
            Green rows: the vendor is in the zone you're in. "Nearby" shows how far
            each vendor is; "This zone only" hides the rest.


Mob tooltips
------------
Mouse over any hostile mob in the world to see what it's worth per kill and its best
drop, with AH and vendor prices. Hold Shift for a table of every drop.
- "drop rates not known yet": ForeverDB has seen its drops but not how often. Loot it
  5 times and GoldForge uses your own loot instead.
- "no drop data for this mob yet": nothing is known about it.
- Turn it off with the "Mob tooltips" button on the Mobs tab, the options page, or
  /goldforge tooltip off.
- /goldforge why (with a mob targeted) explains exactly what GoldForge knows about it.


Elites, rares and bosses
------------------------
Mob names are coloured by rank in the Mobs list and the target panel, with a label after
the level (also in the tooltip): Elite (orange), Rare (blue), Rare Elite (purple), Boss (red).
- Rares, rare elites and bosses come from ForeverDB. Elites are learned when you target
  or mouse over one, so an elite you haven't met yet shows as a normal mob.
- Elites are marked "slow": their gold per hour uses 33% of your kill rate, because
  they take longer to kill. Change it with "Elite kill speed" on the options page or
  /goldforge rate elite 50. Once you've farmed one for 10 minutes, your own rate is used.
- Rares, rare elites and bosses spawn once with a long respawn, so they show
  "one spawn" instead of gold per hour, sort to the bottom and stay off Best now.


Target panel
------------
Target a hostile mob and a small box shows the same information: value per kill,
best drop and prices. It stays up through the fight, and after the kill it says
"dead, loot it" until you change or clear your target.
- Click it for the full drop table; click again for the short view.
- Drag it anywhere. Right-click (or /goldforge panel reset) puts it back under your target
  frame.
- Turn it off with the "Target panel" button on the Mobs tab, the options page, or
  /goldforge panel off.


Other things
------------
- Farming session box: tick "Show farming session box" on a farming tab to see what
  you've actually looted and your real gold per hour. "Reset session" starts over.
- Minimap button: click to open GoldForge. Hide it on the options page.
- Your sales: GoldForge reads "Auction successful" and "Auction expired" mail to learn
  what actually sells for you. Best now's crafting section uses it.


Settings
--------
Esc > Options > AddOns > GoldForge, or /goldforge options. /goldforge help lists the slash
commands. /gf works as a short form, unless another addon (such as Gold Forever) also uses /gf.


How to read the numbers
-----------------------
- Sale prices are conservative: the lower of today's AH price and its 14-day average.
- Farming per hour starts from an assumed 60 kills an hour (a third of that for elites)
  and switches to YOUR measured rate after about 10 minutes of looting a mob.
- An orange "!" means you'd produce more per hour than the AH usually has listed;
  selling it all would push the price down.
- Coin per kill shows "est" until you've looted a mob 3 times yourself.
- Items are valued at the better of what a merchant pays and what the AH pays after
  the cut.


After a game patch
------------------
GoldForge's recipe, drop and vendor data is made for one game build. If the game
has been patched since, GoldForge says so once in chat and on Best now ("data from
game build ..."). Everything keeps working; some numbers may be out of date until a
GoldForge update arrives.


Found a problem?
----------------
Report it at https://github.com/riedling11/GoldForge/issues
- Anything that looks wrong: a price, a mob that's friendly to you, a pin in the
  wrong place, a recipe you can't actually learn.
- Lua errors. Turn them on with:  /console scriptErrors 1
- With any report, include: a screenshot, your level and professions, and the output
  of /goldforge status. For a mob that looks wrong, also target it and send /goldforge why.


Credits and license
-------------------
Recipe, trainer, vendor, mob and gathering data: ForeverDB.net (https://foreverdb.net),
licensed GPL v3.0.
GoldForge is licensed under the GNU General Public License v3.0; see LICENSE.txt.
