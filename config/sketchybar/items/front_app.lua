local colors = require("colors")
local settings = require("settings")
local app_icon_map = require("helpers.app_icon_map")

local front_app = sbar.add("item", "front_app", {
    display = "active",
    icon = {
        drawing = true,
        -- App brand glyph via sketchybar-app-font (:name: ligatures). This font
        -- only ships a "Regular" style, so set it explicitly.
        font = {
            family = settings.app_font,
            style = "Regular",
            size = 14.0
        },
        padding_right = 6
    },
    label = {
        font = {
            style = settings.font.style_map["Bold"],
            size = 13.0
        }
    },
    updates = true
})

front_app:subscribe("front_app_switched", function(env)
    front_app:set({
        icon = {
            string = app_icon_map.get(env.INFO)
        },
        label = {
            string = env.INFO
        }
    })
end)

front_app:subscribe("mouse.clicked", function(env)
    sbar.trigger("swap_menus_and_spaces")
end)
