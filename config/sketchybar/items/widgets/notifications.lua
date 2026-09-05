local colors = require("colors")
local settings = require("settings")
local app_icon_map = require("helpers.app_icon_map")

-- Apps whose notifications should be ignored by this widget (case-insensitive).
local IGNORED_APPS = {
	discord = true,
}

-- Create a single widget that displays both total count and app icons.
-- Like the spaces widget, app icons use the sketchybar-app-font (:name:
-- ligatures) so the icon slot must use that font (Regular only).
local notifications = sbar.add("item", "widgets.notifications", {
	position = "right",
	drawing = false, -- hidden when there are no notifications
	updates = true, -- keep updating while hidden so it can reveal itself
	icon = {
		font = {
			family = settings.app_font,
			style = "Regular",
			size = 14.0,
		},
		string = "",
		color = colors.white,
	},
	label = {
		font = {
			family = settings.font.numbers,
			size = 14.0,
		},
		padding_left = 15,
		string = "",
		color = colors.white,
	},
	update_freq = 60, -- Update every 60 seconds (reduced from 30s to save energy)
})

-- Resolve an app name to a sketchybar-app-font ligature (same as spaces widget).
local function get_app_icon(app_name)
	return app_icon_map.get(app_name)
end

-- Function to update the notification display
local function update_notifications()
	sbar.exec("./helpers/notifications.sh", function(result)
		-- Parse the result: format is "total_count|app1:count1,app2:count2,..."
		local total_count = 0
		local apps_data = {}

		if result and result ~= "" then
			local parts = {}
			for part in string.gmatch(result, "[^|]+") do
				table.insert(parts, part)
			end

			if parts[2] then
				-- Parse app data, skipping ignored apps and summing the total
				-- from the kept apps only.
				for app_info in string.gmatch(parts[2], "[^,]+") do
					local app_parts = {}
					for part in string.gmatch(app_info, "[^:]+") do
						table.insert(app_parts, part)
					end
					if #app_parts == 2 then
						local app_name = app_parts[1]
						local app_count = tonumber(app_parts[2]) or 0
						if not IGNORED_APPS[app_name:lower()] then
							total_count = total_count + app_count
							table.insert(apps_data, { name = app_name, count = app_count })
						end
					end
				end
			end
		end

		-- No (non-ignored) notifications -> hide the widget entirely.
		if total_count <= 0 then
			notifications:set({ drawing = false })
			return
		end

		-- Build app-font glyph strip for the notifying apps.
		local glyphs = {}
		for _, app_data in ipairs(apps_data) do
			table.insert(glyphs, get_app_icon(app_data.name))
		end
		local icon_string = #glyphs > 0 and table.concat(glyphs, " ") or app_icon_map.get("")

		local label_string
		if total_count > 99 then
			label_string = "99+"
		else
			label_string = tostring(total_count)
		end

		notifications:set({
			drawing = true,
			icon = {
				string = icon_string,
				color = colors.white,
			},
			label = {
				string = label_string,
			},
		})
	end)
end

-- Subscribe to events
notifications:subscribe({ "routine", "system_woke", "forced" }, update_notifications)

-- Initial update
update_notifications()

-- Add bracket styling
sbar.add("bracket", "widgets.notifications.bracket", { notifications.name }, {
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
})

-- Add padding
sbar.add("item", "widgets.notifications.padding", {
	position = "left",
	width = settings.group_paddings,
})
