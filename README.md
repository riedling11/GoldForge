# GoldForge

A World of Warcraft: Forever addon that ranks the ways **your** character can make gold right now: what to craft, which recipes are worth learning, what to sell raw, which mobs to farm, where to fish and gather, and which limited-stock vendor items resell for a profit.

It combines your level, professions, known recipes and bags with auction prices from [Auctionator](https://www.curseforge.com/wow/addons/auctionator) and a game-data set from [ForeverDB.net](https://foreverdb.net).

**Status:** 1.2. Get it on [CurseForge](https://www.curseforge.com/wow/addons/goldforge-forever) or from [Releases](../../releases). See [CHANGELOG.txt](CHANGELOG.txt) for what's new.

## What it does

- **Best now:** the top 5 ways to earn from farming, crafting and flips, with a getting-started checklist.
- **Crafting / Learn / Sell raw?:** profit per craft for recipes you know, what unknown recipes would earn and cost to learn (pin the nearest trainer or vendor), and whether to craft or sell your materials.
- **Mobs, Fishing, Gathering:** gold per hour near your level and skill, switching to your own measured kill rate and loot as you farm.
- **Flips:** limited-stock vendor items worth more on the auction house, with the ones in your current zone highlighted and the distance to each vendor.
- **Mob tooltips:** value per kill and drops with AH and vendor prices on every hostile mob; hold Shift for the full table. `/goldforge why` explains any mob.
- **Target panel:** the same information for your target in a small movable box that stays up through the fight and after the kill.
- **Elites, rares and bosses:** labelled in the list, tooltip and target panel. Elites are learned as you meet them and count at a third of your kill rate (adjustable); rares and bosses show their value per kill as one-spawn mobs.
- **Honest numbers:** sale prices use the lower of today's AH price and its 14-day average; a warning when you'd farm more than the AH can absorb.
- Farming session box, your own sell-through from auction mail, map pins, Auctionator shopping lists, an options page and an in-game guide.

## Install

1. Install from [CurseForge](https://www.curseforge.com/wow/addons/goldforge-forever) (the CurseForge app or WowUp keeps it updated), or download the latest zip from [Releases](../../releases).
2. Put the addon so the path is `World of Warcraft\_forever_\Interface\AddOns\GoldForge\GoldForge.toc`.
3. Install Auctionator and run a full auction house scan.
4. In game: `/goldforge` (or `/gf` if no other addon uses it). The **Guide** button explains every tab.

See [README.txt](README.txt) for the full player guide and how to report problems.

## Repository layout

| Path | What |
|---|---|
| `*.lua`, `GoldForge.toc` | The addon. Load order is in the `.toc`. |
| `Overlay.lua`, `FarmData.lua`, `VendorData.lua` | **Generated** data. Don't edit by hand; rebuild with the tools. |
| `tools/Export-ForeverDB.ps1` | Downloads raw data from the ForeverDB API into `export/` (git-ignored). |
| `tools/build_overlay.py`, `build_farm.py`, `build_vendors.py` | Turn the export into the three generated `.lua` files. |
| `tools/Rebuild-GoldForge.ps1` | Runs the export and all three converters in one step. |

## Rebuilding the data

Needs a ForeverDB API key (subscription) and Python 3 on Windows.

```powershell
cd tools
powershell -ExecutionPolicy Bypass -File .\Rebuild-GoldForge.ps1 -AddonPath "<your AddOns\GoldForge folder>"
```

The key is asked for at a hidden prompt (or read from `$env:FOREVERDB_KEY`) and never written to disk. **Never commit the `export/` folder:** the raw files carry identifiers for the key that downloaded them.

## License and credits

GoldForge by Riedling is licensed under the [GNU General Public License v3.0](LICENSE.txt).

Recipe, trainer, vendor, mob, fishing and gathering data from [ForeverDB.net](https://foreverdb.net), licensed GPL v3.0. Prices from Auctionator.
