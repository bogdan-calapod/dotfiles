local icons = require("icons")
local colors = require("colors")
local settings = require("settings")

local HELPER = "/Users/bogdan/repos/misc/dotfiles/config/sketchybar/helpers/bluetooth_battery.sh"
local MAX_SLOTS = 4 -- max concurrent accessories to display

-- Color the battery label by charge level (matches the laptop battery widget)
local function level_color(level)
	if level > 40 then
		return colors.green
	elseif level > 20 then
		return colors.orange
	else
		return colors.red
	end
end

-- Pre-create a fixed pool of item slots; we show/hide them per refresh so we
-- never add/remove items at runtime.
local slots = {}
for i = 1, MAX_SLOTS do
	slots[i] = sbar.add("item", "widgets.bt_battery." .. i, {
		position = "right",
		drawing = false,
		icon = {
			font = {
				family = settings.sf_font,
				style = settings.font.style_map["Regular"],
				size = 14.0,
			},
			padding_left = 6,
			padding_right = 2,
		},
		label = {
			font = {
				family = settings.font.numbers,
				size = 14.0,
			},
			padding_right = 4,
		},
		background = {
			color = colors.transparent,
			border_color = colors.transparent,
			border_width = 1,
		},
	})
end

-- Anchor item that owns the update subscription. It stays invisible itself.
-- updates=true so it keeps receiving events/routine ticks despite drawing=false
-- (a "when_shown" hidden item would never fire its subscription).
local anchor = sbar.add("item", "widgets.bt_battery.anchor", {
	position = "right",
	drawing = false,
	updates = true,
	update_freq = 60,
})

anchor:subscribe({ "forced", "routine", "system_woke", "power_source_change" }, function()
	sbar.exec(HELPER, function(result)
		result = (result or ""):gsub("%s+$", "")

		-- Parse "type:level:charging;type:level:charging;..."
		local devices = {}
		for entry in result:gmatch("[^;]+") do
			local dtype, level, charging = entry:match("([^:]+):([^:]+):([^:]+)")
			if dtype and level then
				devices[#devices + 1] = {
					type = dtype,
					level = tonumber(level) or 0,
					charging = charging == "1",
				}
			end
		end

		for i = 1, MAX_SLOTS do
			local dev = devices[i]
			local slot = slots[i]
			if dev then
				local glyph = icons.bluetooth[dev.type] or icons.bluetooth.generic
				slot:set({
					drawing = true,
					icon = {
						string = glyph,
						color = colors.white,
					},
					label = {
						string = dev.level .. "%",
						color = level_color(dev.level),
					},
				})
			else
				slot:set({ drawing = false })
			end
		end
	end)
end)

-- Padding so the group sits cleanly next to neighboring widgets
sbar.add("item", "widgets.bt_battery.padding", {
	position = "right",
	width = settings.group_paddings,
})

-- Hidden on compact (low-res) and portrait displays. Register the real item
-- names (slots + anchor + padding); previously weather.lua tried to register a
-- non-existent "widgets.bluetooth_battery", which spammed "Item not found" on
-- every compact_hide apply() pass.
do
	local hide_names = { "widgets.bt_battery.anchor", "widgets.bt_battery.padding" }
	for i = 1, MAX_SLOTS do
		hide_names[#hide_names + 1] = "widgets.bt_battery." .. i
	end
	require("helpers.compact_hide").register(table.unpack(hide_names))
end
