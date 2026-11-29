"""Copy Shortest Path Forever into Questfarer_Nav, the load-on-demand navigation addon shipped with Questfarer.

    python vendor_nav.py "E:/World of Warcraft/_forever_/Interface/AddOns/ShortestPathForever"

Run it again for each upstream release. The engine stays as upstream wrote it apart from the folder name in
texture paths, the TOC, a notice and the small PATCHES below. Questfarer loads it only when the standalone addon
isn't enabled.
"""
import datetime
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEST = os.path.normpath(os.path.join(HERE, "..", "Questfarer_Nav"))
NAME = "Questfarer_Nav"
UPSTREAM = "https://github.com/cjber/shortest-path-forever"
OUR_SITE = "https://github.com/slimbozs/Questfarer"
# not loaded by the game; Bindings.xml would clash with the standalone addon's key bindings
SKIP = {"README.md", "CHANGELOG.md", "CLAUDE.md", "AGENTS.md", "Bindings.xml"}
PATH = re.compile(rb"(AddOns\\{1,2})ShortestPathForever(\\{1,2})")

# Questfarer's own changes to the engine, each one checked to apply exactly once
PATCHES = [
    ("UI/Route.lua", "local NO_PATHS = {}\n", """local NO_PATHS = {}
-- Questfarer: minimapFlights = false keeps flights off the minimap. One reused table, the redraw must not allocate.
local walksOnly = {}
local function Walks(paths)
	local n = 0
	for _, path in ipairs(paths) do
		if path.mode ~= "flight" then
			n = n + 1
			walksOnly[n] = path
		end
	end
	for i = n + 1, #walksOnly do
		walksOnly[i] = nil
	end
	return walksOnly
end
"""),
    ("UI/Route.lua", """	if ns.db.minimapLine == false then
		linePaths = NO_PATHS
	end
""", """	if ns.db.minimapLine == false then
		linePaths = NO_PATHS
	elseif ns.db.minimapFlights == false then
		linePaths = Walks(paths)
	end
"""),
    ("UI/Route.lua", """	local gx, gy, edge = Strokes.Minimap(journeyStrokes, linePaths, view)
	if gx then
""", """	local gx, gy, edge = Strokes.Minimap(journeyStrokes, linePaths, view)
	-- Questfarer: minimapGoal = false leaves the minimap without the goal's mark
	if gx and ns.db.minimapGoal ~= false then
"""),
    ("UI/Route.lua", """	if
		not (mapID and map:IsVisible() and ns.db.journey and goal)
		or goal.corpse
""", """	if
		not (mapID and map:IsVisible() and ns.db.journey and goal)
		or goal.corpse
		-- Questfarer: mapGoal = false leaves the world map without the goal's pin
		or ns.db.mapGoal == false
"""),
    ("UI/Map.lua", """	ns.ModifyMenu("MENU_WORLD_MAP_TRACKING", "map", AddFilters)
""", """	-- Questfarer: no map menu entries, the guide plans the routes
"""),
    ("UI/Nearby.lua", """	ns.ModifyMenu("MENU_WORLD_MAP_TRACKING", "nearby", AddTrackingEntry)
	ns.ModifyMenu("MENU_MINIMAP_TRACKING", "nearby", AddTrackingEntry)
	SLASH_SPFNEAR1 = "/spfnear"
""", """	-- Questfarer: Nearby services stay out of the menus and have no slash command
"""),
    ("UI/TownServices.lua", """	ns.ModifyMenu("MENU_WORLD_MAP_TRACKING", "townservices", AddFilter)
""", """	-- Questfarer: no town services menu
"""),
    ("UI/MinimapPins.lua", """	ns.ModifyMenu("MENU_MINIMAP_TRACKING", "minimap", AddTracking)
""", """	-- Questfarer: no minimap tracking entries
"""),
    ("Journey/JourneyInput.lua", """	WorldMapFrame:AddCanvasClickHandler(OnCanvasClick, CANVAS_CLICK_PRIORITY)
	WorldMapFrame:AddGlobalPinMouseActionHandler(OnPinClick)
	ns.Canvas.OnClick(OnOwnPinClick)
	-- The stock handler still pings the spot, which marks where the journey goes for your group too.
	Minimap:HookScript("OnMouseUp", OnMinimapClick)
	-- Our entries in the game's quest menus go through ns.ModifyMenu like every other menu this addon adds to: under
	-- the gamepad interface the game builds these menus itself and takes them into its focus in the same call, and a
	-- menu an addon added to is tainted, so the quest list's More options action on Y did nothing (#788).
	ns.ModifyMenu("MENU_QUEST_OBJECTIVE_TRACKER", "quest tracker", function(owner, root)
		---@cast owner Frame
		-- The native menu owner is the tracker container, with no quest ID/context data.
		-- Resolve the right-clicked HeaderButton's block; never reuse a previous hover's quest.
		ns.AddQuestMenuEntry(root, QuestIDFromTrackerFocus(owner))
	end)
	ns.ModifyMenu("MENU_QUEST_MAP_LOG_TITLE", "quest log", function(owner, root)
		---@cast owner SPFQuestMenuOwner
		-- Waypoint menus share this tag, but have no questID; the client also spells it questId.
		ns.AddQuestMenuEntry(root, owner.questID or owner.questId)
	end)
""", """	-- Questfarer: the guide plans the routes, so clicks on the maps and the quest menus start none
"""),
    ("UI/Settings.lua", """	Settings.RegisterAddOnCategory(category)
	SLASH_SHORTESTPATHFOREVER1 = "/path"
	SLASH_SHORTESTPATHFOREVER2 = "/shortestpath"
""", """	-- Questfarer: no settings page or slash command, Questfarer sets what it needs
"""),
]


def patch(dest):
    for rel, old, new in PATCHES:
        p = os.path.join(dest, rel)
        data = open(p, "rb").read()
        nl = b"\r\n" if b"\r\n" in data else b"\n"
        o, n = old.encode().replace(b"\n", nl), new.encode().replace(b"\n", nl)
        if data.count(o) != 1:
            sys.exit("patch for %s no longer applies, check it against the new upstream code" % rel)
        open(p, "wb").write(data.replace(o, n))


def toc(src, version):
    out = []
    for line in src.splitlines():
        key = line[3:].split(":", 1)[0] if line.startswith("## ") else None
        if key in ("X-Curse-Project-ID", "X-Donate"):
            continue
        if key == "Title":
            line = "## Title: Questfarer Navigation"
        elif key == "Notes":
            line = ("## Notes: Walking, flight and boat routes for Questfarer's arrow. "
                    "Shortest Path Forever by cjber, packaged for Questfarer.")
        elif key == "Author":
            line = "## Author: cjber (Shortest Path Forever), packaged by ORF Studio"
        elif key == "X-Website":
            line = "## X-Website: " + OUR_SITE
        elif key == "Category":
            line = "## Category: Quests"
        elif key == "IconTexture":
            line = r"## IconTexture: Interface\AddOns\Questfarer\Media\icon"
        out.append(line)
        if key == "Interface":
            out.append("## LoadOnDemand: 1")
        if key == "Version":
            out.append("## X-Upstream: %s (v%s)" % (UPSTREAM, version))
    return "\n".join(out) + "\n"


NOTICE = """# Questfarer Navigation

This folder is [Shortest Path Forever]({up}) v{version} by Cillian Berragan (cjber), licensed GPL-3.0-or-later.
Questfarer ships it so its arrow and map line can follow real walking, flight and boat routes without a second
download. If you have Shortest Path Forever installed and enabled, Questfarer uses that one and never loads this
copy.

Modified on {date} for Questfarer (Tools/vendor_nav.py in the Questfarer repository):

- the folder is renamed to `Questfarer_Nav` and its texture paths follow the new name
- the TOC loads it on demand, with a new title, notes, icon and website, and no project ID or donation link
- README, CHANGELOG and Bindings.xml are left out
- UI/Route.lua can leave flights and the goal's mark off the minimap and the goal's pin off the world map
  (`minimapFlights`, `minimapGoal`, `mapGoal`)
- no settings page, slash commands, map or minimap menu entries or map clicks: Questfarer plans the routes, and
  farming tours, journey stops and nearby services can't be opened

Everything else is upstream's code and data, unchanged. LICENSE is the GPL it ships under and THIRD_PARTY.md lists
its own sources and credits (wago.tools, CMaNGOS, InFlight, Polestar and others). Problems with routes in Questfarer
go to {ours}/issues, not to the upstream author.
"""


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else None
    if not (src and os.path.isfile(os.path.join(src, "ShortestPathForever.toc"))):
        sys.exit("usage: vendor_nav.py <path to the ShortestPathForever folder>")
    text = open(os.path.join(src, "ShortestPathForever.toc"), encoding="utf-8").read()
    version = re.search(r"^## Version: (\S+)", text, re.M).group(1)

    if os.path.isdir(DEST):
        if not os.path.isfile(os.path.join(DEST, "NOTICE.md")):
            sys.exit("%s exists and isn't ours, not touching it" % DEST)
        shutil.rmtree(DEST)
    copied = patched = 0
    for root, _, files in os.walk(src):
        rel = os.path.relpath(root, src)
        for f in files:
            if rel == "." and f in SKIP:
                continue
            if rel == "." and f == "ShortestPathForever.toc":
                continue
            to = os.path.join(DEST, rel, f)
            os.makedirs(os.path.dirname(to), exist_ok=True)
            data = open(os.path.join(root, f), "rb").read()
            if f.endswith((".lua", ".xml")) and not rel.startswith("Nav"):
                new = PATH.sub(rb"\1" + NAME.encode() + rb"\2", data)
                patched += new != data
                data = new
            open(to, "wb").write(data)
            copied += 1

    patch(DEST)
    head = re.sub(r"(AddOns\\{1,2})ShortestPathForever(\\{1,2})", r"\g<1>" + NAME + r"\g<2>", toc(text, version))
    open(os.path.join(DEST, NAME + ".toc"), "w", encoding="utf-8", newline="\n").write(head)
    open(os.path.join(DEST, "NOTICE.md"), "w", encoding="utf-8", newline="\n").write(NOTICE.format(
        up=UPSTREAM, version=version, date=datetime.date.today().isoformat(), ours=OUR_SITE))
    print("copied %d files (%d with texture paths changed) from v%s to %s" % (copied, patched, version, DEST))


if __name__ == "__main__":
    main()
