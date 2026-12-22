#!/usr/bin/env python3
"""
Build GoldForge's Overlay.lua from ForeverDB profession exports.

Input : ../export/<profession>-page*.json  (written by Export-ForeverDB.ps1)
        ../export/meta.json
Output: <addon folder>/Overlay.lua  (default: the WoW Forever AddOns\\GoldForge folder)

Usage : python build_overlay.py ["<addon folder>"]

Overlay.lua layout (all keys short to keep the addon small):
  ns.OverlayMeta = { build, generated, source, professions }
  ns.OverlayNPC  = { [npcId] = { name, zone, x, y, side, mapId } }   side: "A" | "H" | "B"
  ns.OverlayGathered = { herbalism = { [itemId] = true }, fishing = { ... } }
  ns.Overlay     = { [recipeID] = {
        minSkill = n,                 learnAtSkill
        ways     = "trainer,drop",    how it can be learned
        cost     = copper,            trainer cost (if trainable)
        item     = itemID,            the recipe item (vendor/drop/AH recipes)
        trainers = { npcId, ... },    seen-in-Forever first
        vendors  = { {npcId, copper, "other cost text"}, ... },
        drops    = { npcId, ... },    up to 6, named mobs only
        quests   = { "name", ... },
        auto     = true,              learned automatically
        new      = true,              new in Forever
  } }
"""
import glob
import json
import os
import sys
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
EXPORT = os.path.join(HERE, "..", "export")
# Where the addon lives. Override with: python build_overlay.py "<addon folder>"
# or the GOLDFORGE_ADDON environment variable.
DEFAULT_ADDON = r"N:\wow-forever\World of Warcraft\_forever_\Interface\AddOns\GoldForge"
ADDON_DIR = (sys.argv[1] if len(sys.argv) > 1 else None) or os.environ.get("GOLDFORGE_ADDON") or DEFAULT_ADDON
if not os.path.isdir(ADDON_DIR):
    sys.exit("Addon folder not found: " + ADDON_DIR + "\nPass it as an argument: python build_overlay.py \"<addon folder>\"")
OUT = os.path.join(ADDON_DIR, "Overlay.lua")

MAX_TRAINERS = 6
MAX_VENDORS = 6
MAX_DROPS = 6


def load(path):
    with open(path, encoding="utf-8-sig") as f:
        return json.load(f)


def lua_str(s):
    s = str(s)
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def side_of(npc):
    f = (npc.get("faction") or "").lower()
    if f == "alliance":
        return "A"
    if f == "horde":
        return "H"
    return "B"


def npc_list(by_faction):
    """Flatten {alliance:[...], horde:[...]} into unique NPC dicts, seen-in-Forever first."""
    seen, out = set(), []
    for side in ("alliance", "horde"):
        for npc in (by_faction or {}).get(side, []) or []:
            nid = npc.get("npcId")
            if nid is None or nid in seen:
                continue
            seen.add(nid)
            out.append(npc)
    out.sort(key=lambda n: 0 if n.get("seenInForever") else 1)
    return out


def main():
    meta = load(os.path.join(EXPORT, "meta.json"))["data"]
    # profession recipe pages only: not gathering, vendor or creature exports
    files = sorted(f for f in glob.glob(os.path.join(EXPORT, "*-page*.json"))
                   if not os.path.basename(f).startswith(("gathering-", "vendors-", "creatures-")))
    gather_files = sorted(glob.glob(os.path.join(EXPORT, "gathering-*-page*.json")))
    if not files:
        sys.exit("No export files found in " + EXPORT)

    npcs = {}
    recipes = {}
    professions = set()

    def remember(npc):
        nid = npc["npcId"]
        if nid not in npcs:
            npcs[nid] = (npc.get("name") or f"NPC {nid}", npc.get("zone") or "",
                         npc.get("x"), npc.get("y"), side_of(npc), npc.get("mapId"))

    for path in files:
        data = load(path)["data"]
        professions.add(data.get("name") or data.get("slug"))
        for r in data.get("recipes", []):
            rid = r.get("spellId")
            if rid is None:
                continue
            lf = r.get("learnedFrom") or {}
            src = lf.get("sources") or {}
            entry = {}

            skill = src.get("learnAtSkill")
            if skill is None:
                skill = (r.get("skill") or {}).get("orange")
            if skill is not None:
                entry["minSkill"] = int(skill)

            ways = [w for w in (src.get("ways") or []) if w]
            if lf.get("automatic"):
                entry["auto"] = True
                ways = ways or ["auto"]
            if ways:
                entry["ways"] = ",".join(ways)

            cost = src.get("trainerCost")
            if cost is None and lf.get("trainer"):
                cost = lf["trainer"].get("cost")
            if cost is not None:
                entry["cost"] = int(cost)

            ri = src.get("recipeItem") or {}
            if ri.get("itemId"):
                entry["item"] = int(ri["itemId"])

            trainers = npc_list(src.get("trainers"))[:MAX_TRAINERS]
            if trainers:
                for t in trainers:
                    remember(t)
                entry["trainers"] = [t["npcId"] for t in trainers]

            vendors = npc_list(src.get("vendors"))[:MAX_VENDORS]
            if vendors:
                vlist = []
                for v in vendors:
                    remember(v)
                    other = ", ".join(
                        f'{c.get("amount", 1)} x {c.get("name", "?")}' for c in (v.get("costs") or []))
                    vlist.append((v["npcId"], int(v.get("price") or 0), other))
                entry["vendors"] = vlist

            drops = []
            for d in src.get("drops") or []:
                nid = d.get("npcId")
                if nid and d.get("from") and not str(d["from"]).startswith("NPC "):
                    if nid not in npcs:
                        npcs[nid] = (d["from"], "", None, None, "B", None)
                    drops.append(nid)
                if len(drops) >= MAX_DROPS:
                    break
            if drops:
                entry["drops"] = drops

            quests = [q.get("name") for q in (src.get("quests") or []) if q.get("name")]
            if quests:
                entry["quests"] = quests[:4]

            if r.get("newInForever"):
                entry["new"] = True
            recipes[rid] = entry

    # ---- gathering: what each gathering profession really yields -------------
    # herbalism: every node's herb + its alsoGives items
    # fishing  : zone loot with chance >= 2% or caught >= 5 times by players
    #            (drops the rare potions/rum/junk that fishing tables also list)
    FISH_MIN_CHANCE = 2.0
    FISH_MIN_CAUGHT = 5
    gathered = {}
    for path in gather_files:
        slug = os.path.basename(path)[len("gathering-"):].split("-page")[0]
        acc = gathered.setdefault(slug, set())
        data = load(path).get("data") or {}
        for node in data.get("nodes") or []:
            it = node.get("item") or {}
            if isinstance(it.get("itemId"), int):
                acc.add(it["itemId"])
            for extra in node.get("alsoGives") or []:
                iid = extra.get("itemId") if isinstance(extra, dict) else None
                if isinstance(iid, int):
                    acc.add(iid)
        if slug == "fishing":
            for zone in data.get("zones") or []:
                for loot in zone.get("loot") or []:
                    if isinstance(loot.get("itemId"), int) and (loot.get("chance") or 0) >= FISH_MIN_CHANCE:
                        acc.add(loot["itemId"])
                for c in zone.get("caughtInForever") or []:
                    if isinstance(c.get("itemId"), int) and (c.get("count") or 0) >= FISH_MIN_CAUGHT:
                        acc.add(c["itemId"])

    # ---- write Lua --------------------------------------------------------
    gen = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    out = []
    out.append("-- GoldForge: Overlay  (GENERATED by tools/build_overlay.py — do not edit by hand)")
    out.append("-- Learn data for recipes the game won't describe: skill to learn, how, cost, where.")
    out.append("-- Data from ForeverDB.net (https://foreverdb.net), GPL v3.0. Live game data wins over this.")
    out.append("")
    out.append("local ADDON, ns = ...")
    out.append("")
    out.append("ns.OverlayMeta = { build = %s, generated = %s, source = \"ForeverDB.net\", professions = { %s } }" % (
        lua_str(meta.get("build", "?")), lua_str(gen),
        ", ".join(lua_str(p) for p in sorted(professions))))
    out.append("")
    out.append("ns.OverlayGathered = {")
    for slug in sorted(gathered):
        ids = sorted(gathered[slug])
        out.append(f"  [{lua_str(slug)}] = {{")
        for i in range(0, len(ids), 12):
            out.append("    " + " ".join(f"[{x}] = true," for x in ids[i:i + 12]))
        out.append("  },")
    out.append("}")
    out.append("")
    out.append("ns.OverlayNPC = {")
    for nid in sorted(npcs):
        name, zone, x, y, side, mapid = npcs[nid]
        xs = "nil" if x is None else f"{x}"
        ys = "nil" if y is None else f"{y}"
        ms = "nil" if mapid is None else f"{mapid}"
        out.append(f"  [{nid}] = {{ {lua_str(name)}, {lua_str(zone)}, {xs}, {ys}, \"{side}\", {ms} }},")
    out.append("}")
    out.append("")
    out.append("ns.Overlay = {")
    for rid in sorted(recipes):
        e = recipes[rid]
        parts = []
        for k in ("minSkill", "cost", "item"):
            if k in e:
                parts.append(f"{k} = {e[k]}")
        if "ways" in e:
            parts.append(f"ways = {lua_str(e['ways'])}")
        if "trainers" in e:
            parts.append("trainers = { " + ", ".join(str(n) for n in e["trainers"]) + " }")
        if "vendors" in e:
            parts.append("vendors = { " + ", ".join(
                "{ %d, %d, %s }" % (n, p, lua_str(o)) for n, p, o in e["vendors"]) + " }")
        if "drops" in e:
            parts.append("drops = { " + ", ".join(str(n) for n in e["drops"]) + " }")
        if "quests" in e:
            parts.append("quests = { " + ", ".join(lua_str(q) for q in e["quests"]) + " }")
        if e.get("auto"):
            parts.append("auto = true")
        if e.get("new"):
            parts.append("new = true")
        out.append(f"  [{rid}] = {{ " + ", ".join(parts) + " },")
    out.append("}")
    out.append("")

    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out))
    print(f"Wrote {OUT}: {len(recipes)} recipes, {len(npcs)} NPCs, "
          + ", ".join(f"{k} {len(v)} items" for k, v in sorted(gathered.items()))
          + f", build {meta.get('build')}")


if __name__ == "__main__":
    main()
