data:extend({
  { type="custom-input", name="factorio-mcp-toggle-panel", key_sequence="CONTROL + SHIFT + I" },
})

local styles = data.raw["gui-style"].default
for state, source in pairs({ queued="button", working="green_button", blocked="red_button" }) do
  styles["factorio_mcp_mission_" .. state] = {
    type="frame_style", parent="frame", padding=8,
    graphical_set=table.deepcopy(styles[source].default_graphical_set),
    horizontally_stretchable="on", vertically_squashable="on",
  }
end
