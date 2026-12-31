-- WezTerm profile for scripts/record-markdown.bash. The grid matches the VHS recordings.
local wezterm = require("wezterm")

return {
  -- The virtual display has no GPU.
  front_end = "Software",
  enable_wayland = false,
  font = wezterm.font("Mononoki Nerd Font Mono"),
  font_size = 15,
  -- Widen the cell from 11 to 12 pixels, the width that the browser in VHS uses.
  cell_width = 1.09,
  color_scheme = "nord",
  enable_tab_bar = false,
  window_decorations = "NONE",
  window_padding = { left = 30, right = 30, top = 23, bottom = 24 },
  initial_cols = 95,
  initial_rows = 31,
  audible_bell = "Disabled",
  check_for_updates = false,
}
