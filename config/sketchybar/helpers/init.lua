-- Add the sketchybar module to the package cpath
package.cpath = package.cpath .. ";/Users/" .. os.getenv("USER") .. "/.local/share/sketchybar_lua/?.so"

-- Build the C helpers (event providers + menus). On a normal reload the
-- binaries already exist, so `make` is a no-op — but running it synchronously
-- still forks make + times out the whole bar on startup. Only block when a
-- binary is actually missing (first install); otherwise rebuild in the
-- background so a reload isn't stalled waiting on make.
local config_dir = os.getenv("HOME") .. "/.config/sketchybar"
local required_bins = {
	config_dir .. "/helpers/event_providers/cpu_load/bin/cpu_load",
	config_dir .. "/helpers/event_providers/network_load/bin/network_load",
	config_dir .. "/helpers/menus/bin/menus",
}

local function bin_missing()
	for _, path in ipairs(required_bins) do
		local f = io.open(path, "r")
		if f then
			f:close()
		else
			return true
		end
	end
	return false
end

if bin_missing() then
	-- First run / clean checkout: build synchronously so widgets that exec
	-- these binaries don't race a not-yet-built file.
	os.execute("(cd helpers && make) >/dev/null 2>&1")
else
	-- Binaries present: pick up any source changes without blocking startup.
	os.execute("(cd helpers && make) >/dev/null 2>&1 &")
end
