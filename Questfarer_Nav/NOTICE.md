# Questfarer Navigation

This folder is [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) v1.50.1 by Cillian Berragan (cjber), licensed GPL-3.0-or-later.
Questfarer ships it so its arrow and map line can follow real walking, flight and boat routes without a second
download. If you have Shortest Path Forever installed and enabled, Questfarer uses that one and never loads this
copy.

Modified on 2026-11-29 for Questfarer (Tools/vendor_nav.py in the Questfarer repository):

- the folder is renamed to `Questfarer_Nav` and its texture paths follow the new name
- the TOC loads it on demand, with a new title, notes, icon and website, and no project ID or donation link
- README, CHANGELOG and Bindings.xml are left out
- UI/Route.lua can leave flights and the goal's mark off the minimap and the goal's pin off the world map
  (`minimapFlights`, `minimapGoal`, `mapGoal`)
- no settings page, slash commands, map or minimap menu entries or map clicks: Questfarer plans the routes, and
  farming tours, journey stops and nearby services can't be opened

Everything else is upstream's code and data, unchanged. LICENSE is the GPL it ships under and THIRD_PARTY.md lists
its own sources and credits (wago.tools, CMaNGOS, InFlight, Polestar and others). Problems with routes in Questfarer
go to https://github.com/slimbozs/Questfarer/issues, not to the upstream author.
