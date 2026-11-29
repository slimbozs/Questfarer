local addon, host = ...
host.ForeverCoreCopy = ForeverCoreLoader.Begin(addon, 1017007, "b63a5ec17465d9d5fbd09aeb7025cd590bb8665c5e69731f60dd4b65bb05630c", 38)
local offered, reason = ForeverCoreLoader.OfferStore(addon, "ShortestPathForeverDB")
assert(offered or reason == "late", reason)
