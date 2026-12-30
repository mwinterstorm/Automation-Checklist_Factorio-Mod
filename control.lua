local FRAME = "ac_main_frame"
local TOGGLE = "ac-toggle-gui"
local L = "automation-checklist."

local WINDOWS = {
  { "5s", defines.flow_precision_index.five_seconds },
  { "1m", defines.flow_precision_index.one_minute },
  { "10m", defines.flow_precision_index.ten_minutes },
  { "1h", defines.flow_precision_index.one_hour },
  { "10h", defines.flow_precision_index.ten_hours }
}

-- Flow statistics report production per minute. These factors convert between
-- that internal unit and the selected display or target unit.
local UNITS = {
  { label = "unit-second", per_minute = 60, format = "per-second" },
  { label = "unit-minute", per_minute = 1, format = "per-minute" },
  { label = "unit-hour", per_minute = 1 / 60, format = "per-hour" },
  { label = "yellow-belt", per_minute = 900, belt = true },
  { label = "red-belt", per_minute = 1800, belt = true },
  { label = "blue-belt", per_minute = 2700, belt = true },
  { label = "turbo-belt", per_minute = 3600, belt = true },
  { label = "stacked-turbo-belt", per_minute = 14400, belt = true }
}

local MODES = { "mode-machine", "mode-rate", "mode-both" }
local MACHINE_TYPES = { "assembling-machine", "furnace", "mining-drill", "offshore-pump" }
local MACHINE_CACHE_TICKS = 600
local DIRTY_CACHE_TICKS = 180

local function initialize()
  storage.players = storage.players or {}
  storage.machine_counts = {}
end

local function player_data(player)
  local data = storage.players[player.index]
  if not data then
    data = { items = {}, surface = 0, window = 2, unit = 1, mode = 1 }
    storage.players[player.index] = data
  end
  return data
end

local function entry_key(kind, name, quality)
  if kind == "fluid" then
    return "fluid:" .. name
  end
  return "item:" .. name .. ":" .. (quality or "normal")
end

local function entry_prototype(entry)
  if entry.kind == "fluid" then
    return prototypes.fluid[entry.name]
  end
  if prototypes.quality[entry.quality] then
    return prototypes.item[entry.name]
  end
end

local function entry_caption(entry, prototype)
  local name = prototype and prototype.localised_name or entry.name
  if entry.kind == "item" and entry.quality ~= "normal" then
    local quality = prototypes.quality[entry.quality]
    return { "", name, " (", quality and quality.localised_name or entry.quality, ")" }
  end
  return name
end

local function scan_machines(force, surface)
  local counts = {}
  for _, entity in pairs(surface.find_entities_filtered{ force = force, type = MACHINE_TYPES }) do
    if entity.type == "offshore-pump" then
      local fluid = entity.get_fluid_source_fluid()
      if fluid then
        local key = entry_key("fluid", fluid)
        counts[key] = (counts[key] or 0) + 1
      end
    else
      local products
      local quality = "normal"

      if entity.type == "mining-drill" then
        local target = entity.mining_target
        if target then
          products = target.prototype.mineable_properties.products
        end
      else
        local recipe, recipe_quality = entity.get_recipe()
        if recipe then
          products = recipe.products
          quality = recipe_quality and recipe_quality.name or "normal"
        elseif entity.type == "furnace" then
          local previous = entity.previous_recipe
          if previous then
            local previous_recipe = previous.name
            if type(previous_recipe) == "string" then
              previous_recipe = prototypes.recipe[previous_recipe]
            end
            products = previous_recipe and previous_recipe.products
            quality = previous.quality or "normal"
            if type(quality) ~= "string" then
              quality = quality.name
            end
          end
        end
      end

      if products then
        local seen = {}
        for _, product in pairs(products) do
          local key = entry_key(product.type, product.name, quality)
          if not seen[key] then
            counts[key] = (counts[key] or 0) + 1
            seen[key] = true
          end
        end
      end
    end
  end
  return counts
end

local function machine_counts(force, surface)
  local force_cache = storage.machine_counts[force.index]
  if not force_cache then
    force_cache = {}
    storage.machine_counts[force.index] = force_cache
  end

  local record = force_cache[surface.index]
  local lifetime = record and record.dirty and DIRTY_CACHE_TICKS or MACHINE_CACHE_TICKS
  if not record or game.tick - record.tick >= lifetime then
    record = { tick = game.tick, counts = scan_machines(force, surface) }
    force_cache[surface.index] = record
  end
  return record.counts
end

local function selected_surfaces(surface_index)
  if surface_index == 0 then
    return game.surfaces
  end
  local surface = game.get_surface(surface_index)
  return surface and { surface } or game.surfaces
end

local function make_sources(force, surface_index)
  local sources = {}
  for _, surface in pairs(selected_surfaces(surface_index)) do
    sources[#sources + 1] = {
      counts = machine_counts(force, surface),
      item = force.get_item_production_statistics(surface),
      fluid = force.get_fluid_production_statistics(surface)
    }
  end
  return sources
end

local function measure(entry, sources, precision)
  local id = entry.name
  if entry.kind == "item" then
    id = { name = entry.name, quality = entry.quality }
  end

  local machines, rate = 0, 0
  for _, source in ipairs(sources) do
    machines = machines + (source.counts[entry.key] or 0)
    rate = rate + source[entry.kind].get_flow_count{
      name = id,
      category = "input",
      precision_index = precision,
      count = false
    }
  end
  return machines, rate
end

local function format_rate(rate_per_minute, unit)
  local value = string.format("%.4g", rate_per_minute / unit.per_minute)
  if unit.belt then
    return { L .. "belt-rate", value, { L .. unit.label } }
  end
  return { L .. unit.format, value }
end

local function is_checked(mode, machines, rate, target)
  -- A configured target adds a rate requirement in every mode.
  local meets_mode = (mode == 1 or rate > 0) and (mode == 2 or machines > 0)
  return meets_mode and (not target or rate >= target.per_minute)
end

local function update_rows(player)
  local frame = player.gui.screen[FRAME]
  if not frame then return end

  local data = player_data(player)
  local rows = frame.ac_content.ac_scroll.ac_rows
  local checked = 0
  local sources
  local precision = WINDOWS[data.window][2]
  local unit = UNITS[data.unit]

  for index, entry in ipairs(data.items) do
    local machines, rate = 0, 0
    if entry_prototype(entry) then
      sources = sources or make_sources(player.force, data.surface)
      machines, rate = measure(entry, sources, precision)
    end

    local done = is_checked(data.mode, machines, rate, entry.target)
    if done then checked = checked + 1 end
    rows["ac_done_" .. index].state = done
    rows["ac_machines_" .. index].caption = tostring(machines)

    local live = rows["ac_rate_" .. index]
    live.caption = format_rate(rate, entry.kind == "fluid" and unit.belt and UNITS[1] or unit)
    live.tooltip = {
      L .. "rate-tooltip",
      string.format("%.6g", rate / 60),
      string.format("%.6g", rate),
      string.format("%.6g", rate * 60)
    }
    if rate > 0 and entry.target and rate < entry.target.per_minute then
      live.style.font_color = { 1, 0.76, 0.36 }
    elseif rate > 0 then
      live.style.font_color = { 0.65, 0.95, 0.55 }
    else
      live.style.font_color = { 0.72, 0.72, 0.72 }
    end

    local target = entry.target
    rows["ac_goal_" .. index].caption = target
      and { L .. UNITS[target.unit].format, tostring(target.amount) }
      or { L .. "set-target" }
  end

  frame.ac_titlebar.ac_title.caption = { L .. "title", checked, #data.items }
end

local function rebuild_rows(player)
  local content = player.gui.screen[FRAME].ac_content
  local rows = content.ac_scroll.ac_rows
  local items = player_data(player).items
  rows.clear()
  content.ac_empty.visible = #items == 0
  content.ac_scroll.visible = #items > 0

  if #items > 0 then
    rows.add{ type = "empty-widget" }
    for _, column in ipairs{ "item-column", "machine-column", "rate-column", "target-column" } do
      rows.add{ type = "label", caption = { L .. column }, style = "bold_label" }
    end
    rows.add{ type = "empty-widget" }
  end

  for index, entry in ipairs(items) do
    rows.add{ type = "checkbox", name = "ac_done_" .. index, state = false, ignored_by_interaction = true }

    local product = rows.add{ type = "flow", direction = "horizontal" }
    product.style.vertical_align = "center"
    local prototype = entry_prototype(entry)
    local caption = entry_caption(entry, prototype)
    if prototype then
      local icon = product.add{
        type = "sprite-button",
        style = "slot_button",
        sprite = entry.kind .. "/" .. entry.name,
        elem_tooltip = {
          type = entry.kind == "item" and "item-with-quality" or "fluid",
          name = entry.name,
          quality = entry.quality
        }
      }
      icon.style.size = 28
      if entry.quality and entry.quality ~= "normal" then
        icon.quality = entry.quality
      end
    end
    local name = product.add{
      type = "label",
      caption = caption,
      tooltip = prototype and caption or { L .. "missing-prototype" }
    }
    name.style.maximal_width = 185

    local machines = rows.add{
      type = "label", name = "ac_machines_" .. index, tooltip = { L .. "machine-tooltip" }
    }
    machines.style.horizontal_align = "right"

    local rate = rows.add{ type = "label", name = "ac_rate_" .. index }
    rate.style.minimal_width = 82
    rate.style.horizontal_align = "right"

    rows.add{
      type = "button",
      name = "ac_goal_" .. index,
      tooltip = { L .. "target-tooltip" },
      tags = { ac_action = "edit_target", key = entry.key }
    }

    rows.add{
      type = "sprite-button",
      style = "mini_tool_button_red",
      sprite = "utility/trash",
      tooltip = { L .. "remove" },
      tags = { ac_action = "remove", key = entry.key }
    }
  end

  update_rows(player)
end

local function update_surface_choices(player)
  local data = player_data(player)
  local dropdown = player.gui.screen[FRAME].ac_content.ac_controls.ac_surface
  local labels = { { L .. "all-surfaces" } }
  local indices = { 0 }
  local selected = 1
  for _, surface in pairs(game.surfaces) do
    indices[#indices + 1] = surface.index
    labels[#labels + 1] = surface.name
    if surface.index == data.surface then
      selected = #labels
    end
  end
  dropdown.items = labels
  dropdown.selected_index = selected
  dropdown.tags = { surfaces = indices }
  data.surface = indices[selected]
end

local function build_gui(player)
  local data = player_data(player)
  local frame = player.gui.screen.add{ type = "frame", name = FRAME, direction = "vertical" }
  if data.location then
    frame.location = data.location
  else
    frame.auto_center = true
  end

  local titlebar = frame.add{ type = "flow", name = "ac_titlebar" }
  titlebar.drag_target = frame
  titlebar.add{ type = "label", name = "ac_title", style = "frame_title", ignored_by_interaction = true }
  local dragger = titlebar.add{
    type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true
  }
  dragger.style.horizontally_stretchable = true
  dragger.style.height = 24

  for _, action in ipairs{ "refresh", "close" } do
    titlebar.add{
      type = "sprite-button",
      style = "frame_action_button",
      sprite = "utility/" .. action,
      tooltip = { L .. action },
      tags = { ac_action = action }
    }
  end

  local content = frame.add{
    type = "frame", name = "ac_content", style = "inside_shallow_frame_with_padding", direction = "vertical"
  }

  local controls = content.add{ type = "flow", name = "ac_controls" }
  controls.style.bottom_margin = 8
  local surfaces = controls.add{
    type = "drop-down", name = "ac_surface", tooltip = { L .. "surface-tooltip" }
  }
  surfaces.style.maximal_width = 160
  update_surface_choices(player)

  local windows, units, modes = {}, {}, {}
  for i, window in ipairs(WINDOWS) do windows[i] = window[1] end
  for i, unit in ipairs(UNITS) do units[i] = { L .. unit.label } end
  for i, mode in ipairs(MODES) do modes[i] = { L .. mode } end

  controls.add{
    type = "drop-down", name = "ac_window", items = windows,
    selected_index = data.window, tooltip = { L .. "window-tooltip" }
  }
  controls.add{
    type = "drop-down", name = "ac_unit", items = units,
    selected_index = data.unit, tooltip = { L .. "units-tooltip" }
  }
  controls.add{
    type = "drop-down", name = "ac_mode", items = modes,
    selected_index = data.mode, tooltip = { L .. "mode-tooltip" }
  }

  local empty = content.add{ type = "label", name = "ac_empty", caption = { L .. "empty" } }
  empty.style.bottom_margin = 6

  local scroll = content.add{
    type = "scroll-pane", name = "ac_scroll", vertical_scroll_policy = "auto", horizontal_scroll_policy = "auto"
  }
  scroll.style.maximal_height = 360
  scroll.style.maximal_width = 650
  local rows = scroll.add{ type = "table", name = "ac_rows", column_count = 6 }
  rows.style.horizontal_spacing = 9
  rows.style.vertical_spacing = 4

  local editor = content.add{ type = "flow", name = "ac_target_editor", direction = "vertical", visible = false }
  editor.style.top_margin = 8
  editor.add{ type = "label", name = "ac_edit_title", style = "bold_label" }
  local fields = editor.add{ type = "flow", name = "ac_fields" }
  fields.style.vertical_align = "center"
  local value = fields.add{
    type = "textfield", name = "ac_amount", numeric = true, allow_decimal = true,
    tooltip = { L .. "target-help" }
  }
  value.style.width = 95
  fields.add{ type = "drop-down", name = "ac_target_unit", items = { units[1], units[2], units[3] } }
  for _, action in ipairs{ "save", "clear", "cancel" } do
    fields.add{
      type = "button", caption = { L .. action .. "-target" },
      tags = { ac_action = action .. "_target" }
    }
  end
  local error_label = editor.add{ type = "label", caption = { L .. "invalid-target" }, name = "ac_error", visible = false }
  error_label.style.font_color = { 1, 0.55, 0.42 }

  local footer = content.add{ type = "flow" }
  footer.style.vertical_align = "center"
  footer.style.top_margin = 8
  for _, kind in ipairs{ "item", "fluid" } do
    local elem_type = kind
    if kind == "item" and script.feature_flags.quality then
      elem_type = "item-with-quality"
    end
    footer.add{ type = "label", caption = { L .. "add-" .. kind } }
    footer.add{
      type = "choose-elem-button", name = "ac_add_" .. kind, elem_type = elem_type,
      tooltip = { L .. "add-" .. kind .. "-tooltip" }
    }
  end

  rebuild_rows(player)
  player.set_shortcut_toggled(TOGGLE, true)
end

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then
    player_data(player).location = frame.location
    frame.destroy()
    player.set_shortcut_toggled(TOGGLE, false)
  end
end

local function toggle_gui(event)
  local player = game.get_player(event.player_index)
  if not player then return end

  if player.gui.screen[FRAME] then
    close_gui(player)
  else
    build_gui(player)
  end
end

local function find_entry(data, key)
  for index, entry in ipairs(data.items) do
    if entry.key == key then return entry, index end
  end
end

local function open_target_editor(frame, entry, unit)
  local editor = frame.ac_content.ac_target_editor
  local target = entry.target
  local fields = editor.ac_fields
  editor.tags = { key = entry.key }
  editor.ac_edit_title.caption = { L .. "edit-target", entry_caption(entry, entry_prototype(entry)) }
  editor.ac_error.visible = false
  fields.ac_amount.text = target and tostring(target.amount) or ""
  fields.ac_target_unit.selected_index = target and target.unit or (unit <= 3 and unit or 2)
  editor.visible = true
  fields.ac_amount.focus()
  fields.ac_amount.select_all()
end

local function apply_target(player, frame, clear)
  local editor = frame.ac_content.ac_target_editor
  if not editor.visible then return end

  local entry = find_entry(player_data(player), editor.tags.key)
  if entry then
    local fields = editor.ac_fields
    local unit = fields.ac_target_unit.selected_index
    if clear then
      entry.target = nil
    else
      local amount = tonumber(fields.ac_amount.text)
      local rate = amount and amount * UNITS[unit].per_minute
      if not rate or rate <= 0 or rate >= math.huge or rate ~= rate then
        editor.ac_error.visible = true
        return
      end
      entry.target = { amount = amount, unit = unit, per_minute = rate }
    end
  end

  editor.visible = false
  update_rows(player)
end

-- GUI dispatch is restricted to elements owned by this window.
local function gui_context(event)
  local element = event.element
  if not (element and element.valid) then return end
  local player = game.get_player(event.player_index)
  local frame = player and player.gui.screen[FRAME]
  if not frame then return end

  local parent = element.parent
  while parent do
    if parent == frame then return player, frame, element end
    parent = parent.parent
  end
end

script.on_init(initialize)
script.on_configuration_changed(function()
  initialize()
  for _, player in pairs(game.players) do
    if player.gui.screen[FRAME] then
      close_gui(player)
      build_gui(player)
    end
  end
end)

script.on_event(TOGGLE, toggle_gui)
script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name == TOGGLE then toggle_gui(event) end
end)

script.on_event(defines.events.on_gui_click, function(event)
  local clicked = event.element
  if not (clicked and clicked.valid and clicked.tags.ac_action) then return end
  local player, frame, element = gui_context(event)
  if not player then return end

  local action = element.tags.ac_action
  local data = player_data(player)
  local editor = frame.ac_content.ac_target_editor
  if action == "close" then
    close_gui(player)
  elseif action == "refresh" then
    storage.machine_counts[player.force.index] = nil
    update_rows(player)
  elseif action == "edit_target" then
    local entry = find_entry(data, element.tags.key)
    if entry then open_target_editor(frame, entry, data.unit) end
  elseif action == "save_target" or action == "clear_target" then
    apply_target(player, frame, action == "clear_target")
  elseif action == "cancel_target" then
    editor.visible = false
  elseif action == "remove" then
    local _, index = find_entry(data, element.tags.key)
    if index then
      if editor.tags.key == element.tags.key then editor.visible = false end
      table.remove(data.items, index)
      rebuild_rows(player)
    end
  end
end)

script.on_event(defines.events.on_gui_confirmed, function(event)
  local player, frame, element = gui_context(event)
  if player and element.name == "ac_amount" then
    apply_target(player, frame, false)
  end
end)

script.on_event(defines.events.on_gui_elem_changed, function(event)
  local player, _, element = gui_context(event)
  if not player then return end

  local kind
  if element.name == "ac_add_item" then
    kind = "item"
  elseif element.name == "ac_add_fluid" then
    kind = "fluid"
  else
    return
  end

  local value = element.elem_value
  if not value then return end
  element.elem_value = nil

  local name = type(value) == "table" and value.name or value
  local quality
  if kind == "item" then
    quality = (type(value) == "table" and value.quality) or "normal"
  end
  local data = player_data(player)
  local key = entry_key(kind, name, quality)
  if find_entry(data, key) then return end

  data.items[#data.items + 1] = { key = key, kind = kind, name = name, quality = quality }
  rebuild_rows(player)
end)

script.on_event(defines.events.on_gui_selection_state_changed, function(event)
  local player, _, element = gui_context(event)
  if not player or element.selected_index == 0 then return end

  local data = player_data(player)
  local selected = element.selected_index
  if element.name == "ac_surface" then
    data.surface = element.tags.surfaces[selected]
  elseif element.name == "ac_window" then
    data.window = selected
  elseif element.name == "ac_unit" then
    data.unit = selected
  elseif element.name == "ac_mode" then
    data.mode = selected
  else
    return
  end
  update_rows(player)
end)

script.on_event(defines.events.on_player_removed, function(event)
  storage.players[event.player_index] = nil
end)

local machine_filters = {}
local machine_types = {}
for _, kind in ipairs(MACHINE_TYPES) do
  machine_filters[#machine_filters + 1] = { filter = "type", type = kind }
  machine_types[kind] = true
end

local function mark_machine_change(event)
  local entity = event.entity or event.destination
  if not (entity and entity.valid and machine_types[entity.type]) then return end

  local force_cache = storage.machine_counts[entity.force.index]
  local record = force_cache and force_cache[entity.surface.index]
  if record then record.dirty = true end
end

for _, event in ipairs{
  defines.events.on_built_entity,
  defines.events.on_robot_built_entity,
  defines.events.on_space_platform_built_entity,
  defines.events.on_player_mined_entity,
  defines.events.on_robot_mined_entity,
  defines.events.on_space_platform_mined_entity,
  defines.events.on_entity_died,
  defines.events.script_raised_built,
  defines.events.script_raised_revive,
  defines.events.script_raised_destroy
} do
  script.on_event(event, mark_machine_change, machine_filters)
end

script.on_event({
  defines.events.on_gui_closed,
  defines.events.on_entity_settings_pasted
}, mark_machine_change)

script.on_event({
  defines.events.on_surface_created,
  defines.events.on_surface_deleted,
  defines.events.on_surface_renamed
}, function()
  storage.machine_counts = {}
  for _, player in pairs(game.players) do
    if player.gui.screen[FRAME] then
      update_surface_choices(player)
    end
  end
end)

script.on_event(defines.events.on_forces_merged, function()
  storage.machine_counts = {}
end)

script.on_nth_tick(60, function()
  for _, player in pairs(game.connected_players) do
    if player.gui.screen[FRAME] then update_rows(player) end
  end
end)
