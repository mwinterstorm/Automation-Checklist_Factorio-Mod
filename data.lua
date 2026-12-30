local icon = "__base__/graphics/icons/assembling-machine-3.png"

data:extend({
  {
    type = "custom-input",
    name = "ac-toggle-gui",
    key_sequence = "CONTROL + SHIFT + A",
    consuming = "none"
  },
  {
    type = "shortcut",
    name = "ac-toggle-gui",
    order = "a[automation-checklist]",
    action = "lua",
    toggleable = true,
    associated_control_input = "ac-toggle-gui",
    icon = icon,
    icon_size = 64,
    small_icon = icon,
    small_icon_size = 64
  }
})
