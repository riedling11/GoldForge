#!/usr/bin/env python3
"""
Build GoldForge's FarmData.lua from ForeverDB exports.

Input : ../export/creatures/<id>.json           (Export-ForeverDB.ps1 -Creatures)
        ../export/gathering-fishing-page*.json   (Export-ForeverDB.ps1)
        ../export/gathering-herbalism-page*.json
        ../export/meta.json
Output: <addon folder>/FarmData.lua  (default: the WoW Forever AddOns\\GoldForge folder)

Usage : python build_farm.py ["<addon folder>"]

FarmData.lua layout:
  ns.FarmMeta  = { build, generated, mobs, fishZones, herbZones }
  ns.FarmMobs  = { [npcId] = { name, minLevel, maxLevel, mapId, zone, x, y,
                               { {itemId, chance%}, ... },   common drops (>= RARE_CUTOFF)
                               { {itemId, chance%}, ... },   rare drops (top MAX_RARE)
                               verified,                     true if seen in Forever (spawn or drop)
                               type,                         "Beast", "Humanoid", ... or nil (often unknown)
                               { itemId, ... },              drops seen in Forever with no known rate (top MAX_SEEN)
                               rank }                        "rare", "rareelite", "boss" or nil (ForeverDB has no plain elite flag)
  ns.FarmFish  = { { mapId, zone, side, skill, noEscapeSkill, { {itemId, %}, ... }, src, catches }, ... }
                 distribution sums to 100%; src "seen" = Forever catches, "classic" = rescaled Classic table
  ns.FarmItemNames = { [itemId] = name }   names of kept mob drops, for search
  ns.FarmGather = { herbalism = { nodes = { [nodeName] = { skill, itemId } },
                                  zones = { { mapId, zone, side, { {nodeName, spawnPoints}, ... } }, ... } },
                    mining = { same } }
"""
import glob
import json
import os
import sys
from collections import Counter
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
EXPORT = os.path.join(HERE, "..", "export")
# Where the addon lives. Override with: python build_farm.py "<addon folder>"
# or the GOLDFORGE_ADDON environment variable.
DEFAULT_ADDON = r"N:\wow-forever\World of Warcraft\_forever_\Interface\AddOns\GoldForge"
ADDON_DIR = (sys.argv[1] if len(sys.argv) > 1 else None) or os.environ.get("GOLDFORGE_ADDON") or DEFAULT_ADDON
if not os.path.isdir(ADDON_DIR):
    sys.exit("Addon folder not found: " + ADDON_DIR + "\nPass it as an argument: python build_farm.py \"<addon folder>\"")
OUT = os.path.join(ADDON_DIR, "FarmData.lua")

RARE_CUTOFF = 2.0   # % : below this a drop is "rare" (listed, not averaged)
MAX_COMMON = 15
MAX_RARE = 5
MAX_SEEN = 12     # drops with no known rate kept per mob (shown, not averaged)
MIN_CAUGHT = 50   # real Forever catches needed to trust them over Classic
GATHER_SLUGS = ("herbalism", "mining")   # node-based gathering professions


def load(path):
    with open(path, encoding="utf-8-sig") as f:
        return json.load(f)


def lua_str(s):
    s = "" if s is None else str(s)
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def num(v):
    if v is None:
        return "nil"
    if isinstance(v, float):
        return ("%.2f" % v).rstrip("0").rstrip(".")
    return str(v)


def main_zone(locations):
    """Most common zone among a mob's spawn points, and the average position there."""
    locs = [l for l in locations or [] if l.get("uiMapId")]
    if not locs:
        return None
    top = Counter(l["uiMapId"] for l in locs).most_common(1)[0][0]
    pts = [l for l in locs if l["uiMapId"] == top]
    xs = [l["x"] for l in pts if l.get("x") is not None]
    ys = [l["y"] for l in pts if l.get("y") is not None]
    x = round(sum(xs) / len(xs), 1) if xs else None
    y = round(sum(ys) / len(ys), 1) if ys else None
    return top, pts[0].get("zone") or "", x, y


ITEM_NAMES = {}   # itemId -> name, for every drop we keep (powers the Mobs search)


def build_mobs():
    mobs = {}
    for path in glob.glob(os.path.join(EXPORT, "creatures", "*.json")):
        try:
            d = load(path)["data"]
        except Exception as e:  # a half-written file from an interrupted run
            print("skipping", os.path.basename(path), e)
            continue
        # rares, rare elites and bosses are kept (shown as one-spawn mobs); other dungeon mobs are not
        rank = "boss" if d.get("boss") else "rareelite" if d.get("rareElite") else "rare" if d.get("rare") else None
        if not rank and d.get("instanceMapId"):
            continue
        # no spawn location yet: kept for tooltips and search, not ranked or pinned
        z = main_zone(d.get("locations")) or (None, "", None, None)
        common, rare, seen = [], [], []
        for dr in d.get("drops") or []:
            iid, ch = dr.get("itemId"), dr.get("chancePercent")
            if not isinstance(iid, int):
                continue
            if ch is None or ch <= 0:
                # seen dropping, rate unknown: listed in the tooltip, never averaged
                if len(seen) < MAX_SEEN:
                    seen.append(iid)
                    if dr.get("name"):
                        ITEM_NAMES[iid] = dr["name"]
                continue
            (common if ch >= RARE_CUTOFF else rare).append((iid, float(ch)))
            if dr.get("name"):
                ITEM_NAMES[iid] = dr["name"]
        if not common and not rare and not seen:
            continue
        common.sort(key=lambda t: -t[1])
        rare.sort(key=lambda t: -t[1])
        lo = d.get("minLevel")
        hi = d.get("maxLevel") if d.get("maxLevel") is not None else lo
        # seen in Forever: a spawn point or a drop that ForeverDB players saw in Forever
        verified = any(l.get("seenInForever") for l in d.get("locations") or []) or any(
            str(dr.get("chanceSource") or "").startswith("seen") for dr in d.get("drops") or [])
        ctype = d.get("type") if d.get("type") not in (None, "", "Not specified") else None
        mobs[d["id"]] = (d.get("name") or "?", lo, hi, z, common[:MAX_COMMON], rare[:MAX_RARE], verified, ctype, seen, rank)
    return mobs


def build_fish():
    """Per zone, a catch distribution that sums to 100%.
    Prefer what ForeverDB players actually caught in Forever (>= MIN_CAUGHT catches);
    otherwise rescale Classic's loot table to 100% (its raw percentages don't add up)."""
    zones = []
    for path in sorted(glob.glob(os.path.join(EXPORT, "gathering-fishing-page*.json"))):
        for z in (load(path).get("data") or {}).get("zones") or []:
            caught = [(c["itemId"], c.get("count") or 0) for c in z.get("caughtInForever") or []
                      if isinstance(c.get("itemId"), int) and (c.get("count") or 0) > 0]
            total = sum(n for _, n in caught)
            if total >= MIN_CAUGHT:
                dist = [(i, 100.0 * n / total) for i, n in caught]
                src = "seen"
            else:
                loot = [(l["itemId"], float(l.get("chance") or 0)) for l in z.get("loot") or []
                        if isinstance(l.get("itemId"), int) and (l.get("chance") or 0) > 0]
                s_ = sum(c for _, c in loot)
                if s_ <= 0:
                    continue
                dist = [(i, 100.0 * c / s_) for i, c in loot]
                src = "classic"
            if z.get("skill") is None:
                continue
            dist.sort(key=lambda t: -t[1])
            zones.append((z.get("mapId"), z.get("name") or "", z.get("side") or "contested",
                          z.get("skill"), z.get("noEscapeSkill"), dist, src, total))
    return zones


def build_gathering(slug):
    """Node types (skill, main item) and zones (node spawn counts) for a node-based
    gathering profession: herbalism or mining."""
    nodes, zones = {}, []
    for path in sorted(glob.glob(os.path.join(EXPORT, "gathering-%s-page*.json" % slug))):
        data = load(path).get("data") or {}
        for n in data.get("nodes") or []:
            it = n.get("item") or {}
            if n.get("name") and isinstance(it.get("itemId"), int):
                nodes[n["name"]] = (n.get("skill") or 0, it["itemId"])
        for z in data.get("zones") or []:
            zn = [(n["name"], n.get("spawnPoints") or 0) for n in z.get("nodes") or []
                  if n.get("name") and (n.get("spawnPoints") or 0) > 0]
            if zn:
                zones.append((z.get("mapId"), z.get("name") or "", z.get("side") or "contested", zn))
    return nodes, zones


def drops_lua(lst):
    return "{ " + ", ".join("{%d,%s}" % (i, num(c)) for i, c in lst) + " }"


def main():
    meta = load(os.path.join(EXPORT, "meta.json"))["data"]
    mobs = build_mobs()
    fish = build_fish()
    gathering = {slug: build_gathering(slug) for slug in GATHER_SLUGS}
    gen = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")

    out = [
        "-- GoldForge: FarmData  (GENERATED by tools/build_farm.py — do not edit by hand)",
        "-- Mob drop tables, fishing zones and herb zones for the Farm tabs.",
        "-- Data from ForeverDB.net (https://foreverdb.net), GPL v3.0 (Classic data from CMaNGOS, GPL v3.0).",
        "",
        "local ADDON, ns = ...",
        "",
        "ns.FarmMeta = { build = %s, generated = %s, mobs = %d, fishZones = %d, rareCutoff = %s }" % (
            lua_str(meta.get("build", "?")), lua_str(gen), len(mobs), len(fish), num(RARE_CUTOFF)),
        "",
        "ns.FarmMobs = {",
    ]
    for nid in sorted(mobs):
        name, lo, hi, (mapid, zone, x, y), common, rare, verified, ctype, seen, rank = mobs[nid]
        out.append("  [%d] = { %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, { %s }%s }," % (
            nid, lua_str(name), num(lo), num(hi), num(mapid), lua_str(zone), num(x), num(y),
            drops_lua(common), drops_lua(rare), "true" if verified else "false",
            lua_str(ctype) if ctype else "nil", ", ".join(str(i) for i in seen),
            (", " + lua_str(rank)) if rank else ""))
    out.append("}")
    out.append("")
    kept = set()
    for _, _, _, _, common, rare, _, _, seen, _ in mobs.values():
        kept.update(i for i, _ in common)
        kept.update(i for i, _ in rare)
        kept.update(seen)
    out.append("ns.FarmItemNames = {")
    for iid in sorted(kept):
        if iid in ITEM_NAMES:
            out.append("  [%d] = %s," % (iid, lua_str(ITEM_NAMES[iid])))
    out.append("}")
    out.append("")
    out.append("ns.FarmFish = {")
    for mapid, zone, side, skill, noesc, loot, src, total in fish:
        out.append("  { %s, %s, %s, %s, %s, %s, %s, %d }," % (
            num(mapid), lua_str(zone), lua_str(side), num(skill), num(noesc), drops_lua(loot),
            lua_str(src), total))
    out.append("}")
    out.append("")
    out.append("ns.FarmGather = {")
    for slug in GATHER_SLUGS:
        nodes, zones = gathering[slug]
        out.append("  %s = {" % slug)
        out.append("    nodes = {")
        for name in sorted(nodes):
            skill, iid = nodes[name]
            out.append("      [%s] = { %s, %d }," % (lua_str(name), num(skill), iid))
        out.append("    },")
        out.append("    zones = {")
        for mapid, zone, side, zn in zones:
            out.append("      { %s, %s, %s, { %s } }," % (
                num(mapid), lua_str(zone), lua_str(side),
                ", ".join("{%s,%d}" % (lua_str(n), sp) for n, sp in zn)))
        out.append("    },")
        out.append("  },")
    out.append("}")
    out.append("")

    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out))
    print(f"Wrote {OUT}: {len(mobs)} mobs, {len(fish)} fishing zones, "
          + ", ".join(f"{k} {len(v[1])} zones/{len(v[0])} nodes" for k, v in gathering.items())
          + f", build {meta.get('build')}")


if __name__ == "__main__":
    main()
