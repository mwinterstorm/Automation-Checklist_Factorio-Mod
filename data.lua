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

data:extend({
  {
    type = "sprite",
    name = "ac_production_bar",
    filename = "__core__/graphics/white-square.png",
    width = 10,
    height = 10,
    tint = { 0.48, 0.78, 0.48 }
  }
})

data.raw["gui-style"].default.ac_production_bar = {
  type = "image_style",
  stretch_image_to_widget_size = true
}

data.raw["gui-style"].default.ac_sort_header = {
  type = "button_style",
  parent = "button",
  height = 25,
  top_padding = 0,
  bottom_padding = 0,
  left_padding = 2,
  right_padding = 2,
  minimal_width = 0,
  horizontal_align = "left"
}
