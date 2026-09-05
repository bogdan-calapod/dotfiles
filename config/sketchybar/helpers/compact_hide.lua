-- Registry for widgets that should be HIDDEN on compact (low-res) displays.
--
-- On compact screens we keep only a reduced set of widgets. Any widget that
-- should disappear there registers its item name(s) here; this module sets each
-- item's `display` to the non-compact display list and re-applies it whenever
-- the monitor topology changes (monitor_change / system_woke / forced).
--
-- Usage from a widget file:
--   local compact_hide = require("helpers.compact_hide")
--   compact_hide.register("widgets.cpu", "widgets.cpu.bracket", "widgets.cpu.padding")

local M = {}

local names = {}

-- Apply the current non-compact display filter to all registered items.
--
-- Only the `display` (which monitors the item may appear on) is controlled here;
-- each widget keeps its own `drawing` logic (e.g. cpu>50%, vpn connected). An
-- item shows only where BOTH its display list includes the monitor AND its own
-- drawing is on, so restricting display is enough to hide on compact screens.
local function apply()
	local filter = get_noncompact_display_filter()
	-- "" means there are no non-compact displays; keep a valid index but the
	-- monitor simply won't match, so the items won't draw on the compact screen.
	local display = filter ~= "" and filter or "1"
	for _, name in ipairs(names) do
		sbar.set(name, { display = display })
	end
end

function M.register(...)
	for _, name in ipairs({ ... }) do
		table.insert(names, name)
	end
	-- Apply immediately so newly registered items get routed on load.
	apply()
end

-- Re-apply on topology changes. A single hidden observer item drives this for
-- all registered widgets.
local observer = sbar.add("item", "compact_hide.observer", {
	drawing = false,
	updates = true,
})
observer:subscribe({ "monitor_change", "system_woke", "forced" }, function()
	apply()
end)

return M
