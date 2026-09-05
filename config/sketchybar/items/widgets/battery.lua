local icons = require("icons")
local colors = require("colors")
local settings = require("settings")

local battery = sbar.add("item", "widgets.battery", {
	position = "right",
	icon = {
		font = {
			family = settings.sf_font,
			style = settings.font.style_map["Regular"],
			size = 14.0,
		},
	},
	label = {
		font = {
			family = settings.font.numbers,
			size = 14.0,
		},
	},
	update_freq = 180,
	popup = {
		align = "center",
	},
})

local remaining_time = sbar.add("item", {
	position = "popup." .. battery.name,
	icon = {
		string = "Time remaining:",
		width = 100,
		align = "left",
	},
	label = {
		string = "??:??h",
		width = 100,
		align = "right",
	},
})

battery:subscribe({ "routine", "power_source_change", "system_woke" }, function()
	sbar.exec("pmset -g batt", function(batt_info)
		local label = "?"

		local found, _, charge = batt_info:find("(%d+)%%")
		if found then
			charge = tonumber(charge)
			label = charge .. "%"
		end

		local charging, _, _ = batt_info:find("AC Power")

		-- Color the percentage by level, matching the bluetooth widget
		local color = colors.green
		if found and charge <= 20 then
			color = colors.red
		elseif found and charge <= 40 then
			color = colors.orange
		end

		-- Always show the laptop icon; charging state is shown via a plug
		-- glyph appended to the label, matching the bluetooth accessory widget
		local icon = icons.laptop

		-- Check for time remaining when on battery
		local time_remaining = ""
		if not charging then
			local time_found, _, remaining = batt_info:find(" (%d+:%d+) remaining")
			if time_found then
				time_remaining = " (" .. remaining .. ")"
			end
		end

		local lead = ""
		if found and charge < 10 then
			lead = "0"
		end

		local suffix = charging and (" " .. icons.battery.charging) or time_remaining

		battery:set({
			icon = {
				string = icon,
				color = colors.white,
			},
			label = {
				string = lead .. label .. suffix,
				color = color,
			},
		})
	end)
end)

battery:subscribe("mouse.clicked", function(env)
	local drawing = battery:query().popup.drawing
	battery:set({
		popup = {
			drawing = "toggle",
		},
	})

	if drawing == "off" then
		sbar.exec("pmset -g batt", function(batt_info)
			local found, _, remaining = batt_info:find(" (%d+:%d+) remaining")
			local label = found and remaining .. "h" or "No estimate"
			remaining_time:set({
				label = label,
			})
		end)
	end
end)

sbar.add("bracket", "widgets.battery.bracket", { battery.name }, {
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
})

sbar.add("item", "widgets.battery.padding", {
	position = "right",
	width = settings.group_paddings,
})

-- Hidden on compact (low-res) and portrait displays.
require("helpers.compact_hide").register("widgets.battery", "widgets.battery.bracket", "widgets.battery.padding")
