local production = require("production")
local navigation = require("navigation")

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
  data.view = data.view or { grouped = true, show_completed = true, show_incomplete = true }
  return data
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

local COLUMNS = {
  { width = 44, key = "status", title = "status-column" },
  { width = 172, key = "name", title = "item-column" },
  { width = 77, key = "machines", title = "machine-column", tooltip = "machine-tooltip" },
  { width = 100, key = "rate", title = "rate-column" },
  { width = 120, key = "history", title = "history-column", tooltip = "history-tooltip" },
  { width = 82, key = "inventory", title = "inventory-column", tooltip = "inventory-tooltip" },
  { width = 82, key = "logistics", title = "logistics-column", tooltip = "logistics-tooltip" },
  { width = 104, key = "target", title = "target-column" },
  { width = 30 },
  { width = 30 }
}

local TABLE_WIDTH = 929

local function row_flow(parent, name)
  local row = parent.add{ type = "flow", name = name, direction = "horizontal" }
  row.style.vertical_align = "center"
  row.style.horizontal_spacing = 8
  return row
end

local function column(parent, index, name)
  local cell = parent.add{ type = "flow", name = name }
  cell.style.vertical_align = "center"
  cell.style.width = COLUMNS[index].width
  return cell
end

local function update_headers(header, view)
  for _, definition in ipairs(COLUMNS) do
    if definition.key then
      local button = header["ac_" .. definition.key].ac_sort
      local arrow = ""
      if view.sort == definition.key then
        arrow = view.descending and " ▼" or " ▲"
      end
      button.caption = { "", { L .. definition.title }, arrow }
    end
  end
end

local function sort_rows(rows, view)
  if not view.sort then return end
  table.sort(rows, function(left, right)
    local a, b = left.value, right.value
    if a == b then return left.index < right.index end
    if a == nil then return false end
    if b == nil then return true end
    if view.descending then return a > b end
    return a < b
  end)
end

local function sort_name(player, data, entry, prototype)
  data.names = data.names or {}
  data.name_requests = data.name_requests or {}
  if data.names[entry.key] == nil then
    local request = player.request_translation(entry_caption(entry, prototype))
    data.name_requests[request] = entry.key
    data.names[entry.key] = false
  end
  return string.lower(data.names[entry.key] or entry.name:gsub("-", " "))
end

local function append_section(order, header, rows, title, visible, grouped)
  header.visible = visible and grouped
  if header.visible then
    header.caption = { L .. title, #rows }
    order[#order + 1] = header
  end
  for _, item in ipairs(rows) do order[#order + 1] = item.row end
end

local function arrange_rows(list, rows, view)
  local ordered = { list.ac_no_matches }
  list.ac_no_matches.visible = #rows == 0

  if view.grouped then
    local complete, incomplete = {}, {}
    for _, item in ipairs(rows) do
      local group = item.done and complete or incomplete
      group[#group + 1] = item
    end
    sort_rows(complete, view)
    sort_rows(incomplete, view)
    if view.sort == "status" and view.descending then
      append_section(ordered, list.ac_completed, complete, "completed", view.show_completed, #rows > 0)
      append_section(ordered, list.ac_incomplete, incomplete, "incomplete", view.show_incomplete, #rows > 0)
    else
      append_section(ordered, list.ac_incomplete, incomplete, "incomplete", view.show_incomplete, #rows > 0)
      append_section(ordered, list.ac_completed, complete, "completed", view.show_completed, #rows > 0)
    end
  else
    list.ac_incomplete.visible = false
    list.ac_completed.visible = false
    sort_rows(rows, view)
    for _, item in ipairs(rows) do ordered[#ordered + 1] = item.row end
  end

  local children = list.children
  local positions = {}
  for index, child in ipairs(children) do positions[child.index] = index end
  for index, child in ipairs(ordered) do
    local old_index = positions[child.index]
    if old_index ~= index then
      list.swap_children(index, old_index)
      local displaced = children[index]
      children[index], children[old_index] = child, displaced
      positions[child.index], positions[displaced.index] = index, old_index
    end
  end
end

local function update_history(graph, entry, statistics, window, unit, series)
  local values, peak = {}, 0
  if #statistics > 0 then
    values, peak = production.history(entry, statistics, window[2])
  end
  for index, bar in ipairs(graph.children) do
    local value = values[index] or 0
    bar.opacity = value > 0 and 1 or 0
    bar.style.height = value > 0 and math.max(1, math.floor(value / peak * 28 + 0.5)) or 1
    bar.tooltip = value > 0 and { L .. "history-bar", format_rate(value, unit) } or ""
  end
  graph.tooltip = { L .. "history-peak", window[1], format_rate(peak, unit) }
  graph.tags = { tick = game.tick, series = series, active = #statistics > 0, peak = peak }
  graph.visible = true
end

local function update_rows(player)
  local frame = player.gui.screen[FRAME]
  if not (frame and frame.ac_content.visible) then return end

  local data = player_data(player)
  local list = frame.ac_content.ac_table_scroll.ac_table.ac_scroll.ac_list
  local rows, pending = {}, {}
  local view = data.view
  local completed = 0
  local window = WINDOWS[data.window]
  local unit = UNITS[data.unit]
  local sources, networks
  local character = player.character
  local inventory = character and character.get_main_inventory() or player.get_main_inventory()
  local series = player.force.index .. ":" .. data.surface .. ":" .. data.window .. ":" .. data.unit

  for index, entry in ipairs(data.items) do
    local machines, rate, statistics = 0, 0, {}
    local held, logistics
    local available = entry_prototype(entry)
    if available then
      sources = sources or production.sources(player.force, data.surface)
      machines, rate, statistics = production.measure(entry, sources, window[2])
    end

    local row = list["ac_row_" .. index]
    local done = is_checked(data.mode, machines, rate, entry.target)
    if done then completed = completed + 1 end
    row.visible = (done and view.show_completed) or (not done and view.show_incomplete)
    if row.visible then
      if available and entry.kind == "item" then
        networks = networks or production.logistic_networks(player.force, sources)
        held, logistics = production.stock(entry, inventory, networks)
      end

      local sort_values = {
        status = done and 1 or 0, machines = machines, rate = rate, inventory = held,
        logistics = logistics, target = entry.target and entry.target.per_minute
      }
      local item = { row = row, done = done, index = index, value = sort_values[view.sort] }
      if view.sort == "name" then item.value = sort_name(player, data, entry, available) end
      rows[#rows + 1] = item
      row.ac_check.ac_done.state = done
      row.ac_machines.ac_value.caption = tostring(machines)
      row.ac_inventory.ac_value.caption = held and tostring(held) or "—"
      row.ac_logistics.ac_value.caption = logistics and tostring(logistics) or "—"
      row.ac_map.ac_view.enabled = machines > 0 or rate > 0

      local live = row.ac_rate.ac_value
      local row_unit = entry.kind == "fluid" and unit.belt and UNITS[1] or unit
      live.caption = format_rate(rate, row_unit)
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
      row.ac_target.ac_goal.caption = target
        and { L .. UNITS[target.unit].format, tostring(target.amount) }
        or { L .. "set-target" }

      local graph = row.ac_history.ac_graph
      local previous = graph.tags
      if previous.series ~= series then graph.visible = false end
      if #statistics == 0 then
        if previous.series ~= series or previous.active then
          update_history(graph, entry, statistics, window, row_unit, series)
        end
      elseif previous.series ~= series or not previous.active
        or game.tick - previous.tick >= (data.window == 1 and 60 or 180) then
        pending[#pending + 1] = {
          graph = graph, entry = entry, statistics = statistics, unit = row_unit,
          tick = previous.series == series and previous.tick or -1
        }
      end
    end
  end

  -- Bound sampling work for long lists and update the oldest graphs first.
  table.sort(pending, function(left, right)
    if left.tick ~= right.tick then return left.tick < right.tick end
    return left.entry.key < right.entry.key
  end)
  local work = 0
  for _, job in ipairs(pending) do
    update_history(job.graph, job.entry, job.statistics, window, job.unit, series)
    work = work + #job.statistics
    if work >= 10 then break end
  end

  if view.sort == "history" then
    for _, item in ipairs(rows) do
      local graph = item.row.ac_history.ac_graph
      local history = graph.tags
      if history.series == series then item.value = history.peak end
    end
  end

  arrange_rows(list, rows, view)
  frame.ac_titlebar.ac_title.caption = { L .. "title", completed, #data.items }
end

local function add_value(row, index, name, tooltip)
  local label = column(row, index, name).add{ type = "label", name = "ac_value", tooltip = tooltip }
  label.style.maximal_width = COLUMNS[index].width
end

local function build_row(list, entry, index)
  local row = row_flow(list, "ac_row_" .. index)
  column(row, 1, "ac_check").add{
    type = "checkbox", name = "ac_done", state = false, ignored_by_interaction = true
  }

  local product = column(row, 2, "ac_product")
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
    if entry.quality and entry.quality ~= "normal" then icon.quality = entry.quality end
  end
  local name = product.add{
    type = "label", caption = caption,
    tooltip = prototype and caption or { L .. "missing-prototype" }
  }
  name.style.maximal_width = COLUMNS[2].width - 34

  add_value(row, 3, "ac_machines", { L .. "machine-tooltip" })
  add_value(row, 4, "ac_rate")

  local history = column(row, 5, "ac_history")
  history.style.height = 30
  local graph = history.add{ type = "flow", name = "ac_graph", direction = "horizontal" }
  graph.style.height = 28
  graph.style.vertical_align = "bottom"
  graph.style.horizontal_spacing = 1
  for _ = 1, production.history_bars do
    local bar = graph.add{
      type = "sprite", sprite = "ac_production_bar", style = "ac_production_bar", resize_to_sprite = false
    }
    bar.style.width = 5
    bar.style.height = 1
    bar.opacity = 0
  end

  add_value(row, 6, "ac_inventory", { L .. "inventory-tooltip" })
  add_value(row, 7, "ac_logistics", { L .. "logistics-tooltip" })

  local target = column(row, 8, "ac_target").add{
    type = "button", name = "ac_goal", tooltip = { L .. "target-tooltip" },
    tags = { ac_action = "edit_target", key = entry.key }
  }
  target.style.maximal_width = COLUMNS[8].width
  local map = column(row, 9, "ac_map").add{
    type = "sprite-button", style = "slot_button", name = "ac_view",
    sprite = "utility/gps_map_icon", tooltip = { L .. "map-tooltip" },
    tags = { ac_action = "map_open", key = entry.key }
  }
  map.style.size = 28
  local remove = column(row, 10).add{
    type = "sprite-button", style = "mini_tool_button_red", sprite = "utility/trash",
    tooltip = { L .. "remove" }, tags = { ac_action = "remove", key = entry.key }
  }
  remove.style.size = 24
end

local function rebuild_rows(player)
  local content = player.gui.screen[FRAME].ac_content
  local scroll = content.ac_table_scroll
  local list = scroll.ac_table.ac_scroll.ac_list
  local items = player_data(player).items
  list.clear()
  content.ac_empty.visible = #items == 0
  scroll.visible = #items > 0

  list.add{ type = "label", name = "ac_no_matches", caption = { L .. "no-status-matches" } }
  for _, section in ipairs{ "incomplete", "completed" } do
    local header = list.add{ type = "label", name = "ac_" .. section, style = "subheader_caption_label" }
    header.style.top_margin = 5
  end

  for index, entry in ipairs(items) do build_row(list, entry, index) end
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
      name = "ac_" .. action,
      style = "frame_action_button",
      sprite = "utility/" .. action,
      tooltip = { L .. action },
      tags = { ac_action = action }
    }
  end

  local content = frame.add{
    type = "frame", name = "ac_content", style = "inside_shallow_frame_with_padding", direction = "vertical"
  }

  local available_width = player.display_resolution.width / player.display_scale
  content.style.minimal_width = math.min(920, math.max(340, available_width - 100))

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

  local view_options = content.add{ type = "flow", name = "ac_view_options" }
  view_options.style.horizontal_spacing = 14
  view_options.style.bottom_margin = 8
  for _, option in ipairs{ "grouped", "show_completed", "show_incomplete" } do
    view_options.add{
      type = "checkbox", name = option, caption = { L .. option },
      state = data.view[option], tags = { ac_view_option = option }
    }
  end

  local empty = content.add{ type = "label", name = "ac_empty", caption = { L .. "empty" } }
  empty.style.bottom_margin = 6

  -- Scroll the header and body together horizontally, leaving headers above the vertical scrollbar.
  local table_scroll = content.add{
    type = "scroll-pane", name = "ac_table_scroll", vertical_scroll_policy = "never", horizontal_scroll_policy = "auto"
  }
  table_scroll.style.maximal_width = math.min(935, math.max(340, available_width - 100))
  local checklist_table = table_scroll.add{ type = "flow", name = "ac_table", direction = "vertical" }
  local header = row_flow(checklist_table, "ac_columns")
  for index, definition in ipairs(COLUMNS) do
    local cell = column(header, index, definition.key and "ac_" .. definition.key)
    if definition.key then
      cell.add{
        type = "button", name = "ac_sort", style = "ac_sort_header",
        tooltip = { L .. "sort-tooltip", { L .. (definition.tooltip or definition.title) } },
        mouse_button_filter = { "left", "right" },
        tags = { ac_action = "sort", key = definition.key }
      }.style.width = definition.width
    end
  end
  update_headers(header, data.view)

  local scroll = checklist_table.add{
    type = "scroll-pane", name = "ac_scroll", vertical_scroll_policy = "auto", horizontal_scroll_policy = "never"
  }
  local available_height = player.display_resolution.height / player.display_scale
  scroll.style.maximal_height = math.min(595, math.max(150, available_height - 291))
  scroll.style.width = TABLE_WIDTH
  local list = scroll.add{ type = "flow", name = "ac_list", direction = "vertical" }
  list.style.vertical_spacing = 4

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

  navigation.build(frame)
  rebuild_rows(player)
  player.set_shortcut_toggled(TOGGLE, true)
end

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then
    local data = player_data(player)
    if not data.route then data.location = frame.location end
    data.route = nil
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
script.on_configuration_changed(function(event)
  initialize()
  local version = event.mod_changes[script.mod_name]
  if version and (version.old_version == "0.2.0" or version.old_version == "0.3.0") then
    navigation.migrate_legacy_tags()
  end
  for _, player in pairs(game.players) do
    local data = storage.players[player.index]
    if data then
      data.names = nil
      data.name_requests = nil
    end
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
  elseif action == "sort" then
    local view = data.view
    local key = element.tags.key
    if event.button == defines.mouse_button_type.right then
      view.sort, view.descending = nil, nil
    elseif view.sort == key then
      view.descending = not view.descending
    else
      view.sort = key
      view.descending = key ~= "name"
    end
    update_headers(frame.ac_content.ac_table_scroll.ac_table.ac_columns, view)
    update_rows(player)
  elseif action == "map_open" then
    local entry = find_entry(data, element.tags.key)
    if entry and entry_prototype(entry) then
      navigation.open(player, frame, data, entry, entry_caption(entry, entry_prototype(entry)))
    end
  elseif action == "map_back" and data.route then
    navigation.back(frame, data)
    update_rows(player)
  elseif (action == "map_next" or action == "map_pin") and data.route then
    local entry = find_entry(data, data.route.key)
    if entry then
      if action == "map_next" then
        navigation.next(player, frame, data, entry, entry_caption(entry, entry_prototype(entry)))
      else
        navigation.pin(player, data, entry)
      end
    end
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

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local player, _, element = gui_context(event)
  if not player then return end

  local option = element.tags.ac_view_option
  if option then
    player_data(player).view[option] = element.state
    update_rows(player)
  end
end)

script.on_event(defines.events.on_string_translated, function(event)
  local data = storage.players[event.player_index]
  local requests = data and data.name_requests
  local key = requests and requests[event.id]
  if key then
    requests[event.id] = nil
    data.names[key] = event.translated and event.result or false
  end
end)

script.on_event(defines.events.on_player_locale_changed, function(event)
  local data = storage.players[event.player_index]
  if data then
    data.names = nil
    data.name_requests = nil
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
  local key = production.key(kind, name, quality)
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
