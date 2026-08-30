-- Resolves an app name to a sketchybar-app-font ligature label (":name:").
--
-- Uses the upstream icon_map.lua (kept pristine so it can be re-downloaded from
-- the sketchybar-app-font release to update it) plus a small local overrides
-- table for app names the upstream map doesn't cover (e.g. localized names or
-- niche apps).
--
-- Returns a ":label:" string that the "sketchybar-app-font" font renders as the
-- app's brand glyph. Unknown apps resolve to ":default:".

local icon_map = require("helpers.icon_map")

-- Local additions / fixes on top of the upstream map.
local overrides = {
	["Calendario"] = ":calendar:", -- Apple Calendar (es); upstream lacks this localization
	["Penpot Desktop"] = ":inkscape:", -- no Penpot glyph upstream; inkscape is the closest paint/vector tool
}

local M = {}

function M.get(app_name)
	if not app_name or app_name == "" then
		return ":default:"
	end
	return overrides[app_name] or icon_map[app_name] or ":default:"
end

return M
