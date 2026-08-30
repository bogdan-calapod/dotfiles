local settings = require("settings")

-- The notch width sketchybar needs is in the bar's coordinate space, which
-- scales with the display resolution. At the "Default" scaled resolution the
-- notch is ~200pt wide, but on a native/unscaled resolution the whole point
-- space is larger, so a fixed 200 leaves the q/e items sliding under the notch.
--
-- Compute the notch width from the built-in display's actual frame width so it
-- self-corrects across scaling modes: notch_width = 200 * (frame_w / logical_w),
-- where logical_w is the "Default looks-like" width for the panel.
local function compute_notch_width()
	local NOTCH_AT_DEFAULT = 200 -- notch width in points at the Default scaled res
	local fallback = 350 -- sane 16" native default if detection fails

	local displays = sbar.query("displays")
	if type(displays) ~= "table" then
		return fallback
	end

	-- Find the built-in (notched) display. Heuristic: the largest-width display
	-- whose aspect ratio matches a MacBook panel (~1.54). On this machine the
	-- built-in is arrangement-id 1, but we detect by frame to stay portable.
	local builtin_w
	for _, d in ipairs(displays) do
		local f = d.frame
		if f and f.w and f.h and f.w > f.h then
			-- MacBook panels are ~16:10.4 (14"/16"); pick the one with that ratio.
			local ratio = f.w / f.h
			if ratio > 1.45 and ratio < 1.65 then
				if not builtin_w or f.w > builtin_w then
					builtin_w = f.w
				end
			end
		end
	end

	if not builtin_w then
		return fallback
	end

	-- Logical "Default" width for Apple silicon MacBook panels:
	--   14" -> 1512pt, 16" -> 1728pt. Choose by the closest match to frame width
	--   divided by plausible integer-ish scale factors.
	local candidates = { 1512, 1728 }
	local best_logical, best_err
	for _, logical in ipairs(candidates) do
		local scale = builtin_w / logical
		-- Valid scale factors are roughly between 1.0 and 2.0
		if scale >= 1.0 and scale <= 2.2 then
			-- Prefer the candidate whose scale is closest to a "clean" HiDPI value
			local err = math.abs(scale - math.floor(scale * 4 + 0.5) / 4)
			if not best_err or err < best_err then
				best_err = err
				best_logical = logical
			end
		end
	end
	best_logical = best_logical or 1728

	local scale = builtin_w / best_logical
	return math.floor(NOTCH_AT_DEFAULT * scale + 0.5)
end

local notch_width = compute_notch_width()

-- Single bar configuration that appears on all displays
-- Uses SketchyBar's built-in notch_display_height for different heights per display type
sbar.bar({
	topmost = "window",
	height = 30, -- Standard height for external monitors
	notch_display_height = 58, -- Larger height specifically for notched displays (Built-in)
	color = settings.bar.background,
	padding_right = settings.bar.padding.x,
	padding_left = settings.bar.padding.x,
	-- Notch-specific settings
	notch_offset = 2, -- Additional offset for notched screens
	notch_width = notch_width, -- Computed from display frame (see above)
	-- Show on all displays
	display = "all",
	sticky = true,
	position = "top",
	shadow = false,
	blur_radius = 5,
})
