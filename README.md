# GoldForge

A World of Warcraft: Forever addon that ranks the ways **your** character can make gold right now: what to craft, which recipes are worth learning, what to sell raw, which mobs to farm, where to fish and gather, and which limited-stock vendor items resell for a profit.

It combines your level, professions, known recipes and bags with auction prices from [Auctionator](https://www.curseforge.com/wow/addons/auctionator) and a game-data set from [ForeverDB.net](https://foreverdb.net).

**Status:** 0.7.x test builds. Not yet on CurseForge.

## Install

1. Download the latest zip from [Releases](../../releases) (or this repository as a zip).
2. Put the addon so the path is `World of Warcraft\_forever_\Interface\AddOns\GoldForge\GoldForge.toc`.
3. Install Auctionator and run a full auction house scan.
4. In game: `/gf`. The **Guide** button explains every tab.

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
