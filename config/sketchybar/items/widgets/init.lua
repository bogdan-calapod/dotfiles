-- Widget layout: two balanced wings around the (notch) center gap.
--
-- LEFT wing (system/perf bank). Left-position items render left->right in the
-- order they are added, so this is the visual left-to-right order, appearing
-- just right of front_app:
--   cpu · cpu_offender · vpn · uptime · openrouter · notifications
require("items.widgets.vpn")
require("items.widgets.openrouter")

-- RIGHT wing (status + ambient bank). Right-position items render right->left
-- in the order they are added, so list rightmost-first. Visual left-to-right
-- toward the clock is:
--   volume · battery · bluetooth_battery · weather · timew
require("items.widgets.timew")
require("items.widgets.uptime")
require("items.widgets.notifications")
require("items.widgets.cpu")
require("items.widgets.cpu_offender")
require("items.widgets.weather")
require("items.widgets.bluetooth_battery")
require("items.widgets.battery")
require("items.widgets.volume")
-- require("items.widgets.wifi") -- Disabled: network_load provider uses significant energy
