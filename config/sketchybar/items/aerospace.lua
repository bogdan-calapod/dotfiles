function dump(o)
    if type(o) == 'table' then
        local s = '{ '
        for k, v in pairs(o) do
            if type(k) ~= 'number' then
                k = '"' .. k .. '"'
            end
            s = s .. '[' .. k .. '] = ' .. dump(v) .. ','
        end
        return s .. '} '
    else
        return tostring(o)
    end
end

function explode(div, str)
    if (div == '') then
        return false
    end
    local pos, arr = 0, {}
    for st, sp in function()
        return string.find(str, div, pos, true)
    end do
        table.insert(arr, string.sub(str, pos, st - 1))
        pos = sp + 1
    end
    table.insert(arr, string.sub(str, pos))
    return arr
end

function parse_string_to_table(s)
    local result = {}
    for line in s:gmatch("([^\n]+)") do
        table.insert(result, line)
    end
    return result
end

function get_workspaces()
    local file = io.popen("aerospace list-workspaces --all")
    local result = file:read("*a")
    file:close()

    return parse_string_to_table(result)
end

function get_current_workspace()
    local file = io.popen("aerospace list-workspaces --focused")
    local result = file:read("*a")
    file:close()

    return parse_string_to_table(result)[1]
end

function get_monitors()
    local file = io.popen("aerospace list-monitors | awk '{print $1}'")
    local result = file:read("*a")
    file:close()

    return parse_string_to_table(result)
end

function get_workspaces_on_monitor(monitor)
    local file = io.popen("aerospace list-workspaces --monitor " .. monitor)
    local result = file:read("*a")
    file:close()

    return parse_string_to_table(result, "\n")
end

function get_visible_workspace_on_monitor(monitor)
    local file = io.popen("aerospace list-workspaces --monitor " .. monitor .. " --visible")
    local result = file:read("*a")
    file:close()

    return parse_string_to_table(result)[1]
end

-- Returns a comma-separated display index string of monitors to show the spaces
-- widget on. Excludes:
--   * monitor named "VG27WQ"
--   * any monitor whose macOS rotation is 90 or 270 (vertical)
-- Falls back to "active" if everything is excluded so we don't accidentally
-- hide the widget on every display.
function get_spaces_display_filter()
	-- Map of monitor name -> true if it should be excluded
	local excluded_names = {}

	local sp = io.popen("system_profiler SPDisplaysDataType 2>/dev/null")
	if sp then
		local out = sp:read("*a") or ""
		sp:close()

		-- Walk the displays in order. Each display block starts at an indented
		-- "<name>:" header and properties are deeper-indented lines underneath.
		local current_name = nil
		for line in out:gmatch("[^\n]+") do
			local maybe_name = line:match("^%s%s%s%s%s%s%s%s([^%s].-):%s*$")
			if maybe_name then
				current_name = maybe_name
			elseif current_name then
				if line:match("Rotation:%s*90") or line:match("Rotation:%s*270") then
					excluded_names[current_name] = true
				end
			end
		end
	end

	-- Always exclude VG27WQ explicitly (covers the case where it isn't rotated).
	excluded_names["VG27WQ"] = true

	-- Aerospace's index ordering tracks macOS's CGDirectDisplayID ordering, so
	-- we can reuse those indices for sketchybar's `display=` property.
	local monitors_file = io.popen("aerospace list-monitors")
	if not monitors_file then return "active" end
	local monitors_output = monitors_file:read("*a") or ""
	monitors_file:close()

	local allowed = {}
	for line in monitors_output:gmatch("[^\n]+") do
		local idx, name = line:match("^%s*(%d+)%s*|%s*(.-)%s*$")
		if idx and name then
			-- Aerospace calls the built-in panel "Built-in Display" while
			-- system_profiler calls it "Color LCD"; neither matches the
			-- VG27WQ filter so this is safe.
			if not excluded_names[name] then
				table.insert(allowed, idx)
			end
		end
	end

	if #allowed == 0 then
		return "active"
	end
	return table.concat(allowed, ",")
end

function is_workspace_selected(workspace)
    local available_monitors = get_monitors()
    -- print("Checking: " .. workspace .. " Available monitors: " .. dump(available_monitors))
    for _, monitor in ipairs(available_monitors) do
        local visible_workspace = get_visible_workspace_on_monitor(monitor)
        -- print('types' .. type(visible_workspace) .. ' - ' .. type(workspace))
        -- print("Checking: " .. workspace .. " On Monitor: " .. monitor .. " Result: " .. visible_workspace .. ' - ', (visible_workspace == workspace))
        if visible_workspace == workspace then
            return true
        end
    end

    return false
end
