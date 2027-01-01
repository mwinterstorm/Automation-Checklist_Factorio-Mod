local production = require("production")
local navigation = {}

local L = "automation-checklist."
local LEGACY_TAG_NAME = "Automation Checklist"

local function pin_label(kind, name, quality)
  local label = "[" .. kind .. "=" .. name .. "]"
  if quality and quality ~= "normal" then
    label = label .. "[quality=" .. quality .. "]"
  end
  return label
end

local function position_pin(player, surface, position, label)
  for _, pin in ipairs(player.get_pins()) do
    if pin.surface_index == surface.index and pin.label == label then
      local point = pin.position
      if point and point.x == position.x and point.y == position.y then
        return pin, false
      end
    end
  end

  return player.add_pin{
    surface = surface,
    position = position,
    label = label,
    always_visible = true
  }, true
end

local function migrate_tag(tag)
  if not tag.valid then return end

  -- A shared force tag has no equivalent owner when several players use it.
  local players = tag.force.players
  if #players ~= 1 then return end
  local icon = tag.icon
  local label = icon and pin_label(icon.type or "item", icon.name, icon.quality) or LEGACY_TAG_NAME
  local pin = position_pin(players[1], tag.surface, tag.position, label)
  if pin and pin.valid then tag.destroy() end
end

function navigation.migrate_legacy_tags()
  local previous_pins = storage.navigation_pins
  if previous_pins then
    for _, previous in pairs(previous_pins) do
      for _, object in ipairs(previous.objects) do
        if object.valid then object.destroy() end
      end
      migrate_tag(previous.tag)
    end
    storage.navigation_pins = nil
    return
  end

  -- Versions before 0.3 stored these markers directly in the shared chart.
  for _, force in pairs(game.forces) do
    if #force.players == 1 then
      for _, surface in pairs(game.surfaces) do
        for _, tag in pairs(force.find_chart_tags(surface)) do
          if tag.text == LEGACY_TAG_NAME and tag.icon then migrate_tag(tag) end
        end
      end
    end
  end
end

local function can_view(player)
  local group = player.permission_group
  return not group or group.allows_action(defines.input_action.remote_view_entity)
end

function navigation.build(frame)
  local panel = frame.add{
    type = "flow", name = "ac_navigation", direction = "vertical", visible = false
  }
  local location = panel.add{ type = "label", name = "ac_location", style = "bold_label" }
  location.style.maximal_width = 550
  local actions = panel.add{ type = "flow", name = "ac_actions" }
  for _, definition in ipairs{
    { "back", "left_arrow" }, { "next", "right_arrow" }, { "pin", "track_button_white" }
  } do
    local action, icon = definition[1], definition[2]
    local button = actions.add{
      type = "sprite-button", name = "ac_" .. action, style = "slot_button",
      sprite = "utility/" .. icon,
      tooltip = { L .. "map-" .. action .. "-tooltip" },
      tags = { ac_action = "map_" .. action }
    }
    button.style.size = 32
  end
end

function navigation.next(player, frame, data, entry, caption)
  if not can_view(player) then
    player.print{ L .. "map-view-permission" }
    return false
  end

  local route = data.route
  local panel = frame.ac_navigation
  local total = #route.machines
  for _ = 1, total do
    route.index = route.index % total + 1
    local machine = route.machines[route.index]
    if production.can_visit(machine, player.force, entry) then
      local position = machine.position
      player.centered_on = machine
      panel.ac_location.caption = {
        L .. "map-location", caption, route.index, total, machine.surface.name,
        math.floor(position.x), math.floor(position.y)
      }
      panel.ac_actions.ac_pin.enabled = true
      return true
    end
  end
  panel.ac_location.caption = { L .. "map-no-machines", caption }
  panel.ac_actions.ac_pin.enabled = false
  return false
end

function navigation.open(player, frame, data, entry, caption)
  if not can_view(player) then
    player.print{ L .. "map-view-permission" }
    return
  end

  data.route = { key = entry.key, index = 0, machines = production.find_producers(player.force, data.surface, entry) }
  if not navigation.next(player, frame, data, entry, caption) then
    data.route = nil
    player.print{ L .. "map-no-machines", caption }
    return
  end

  data.location = frame.location
  frame.ac_content.visible = false
  frame.ac_navigation.visible = true
  frame.ac_titlebar.ac_refresh.visible = false
  frame.location = { x = math.floor(16 * player.display_scale), y = math.floor(68 * player.display_scale) }
end

function navigation.back(frame, data)
  frame.ac_navigation.visible = false
  frame.ac_titlebar.ac_refresh.visible = true
  frame.ac_content.visible = true
  frame.location = data.location
  data.route = nil
end

function navigation.pin(player, data, entry)
  local group = player.permission_group
  if group and not group.allows_action(defines.input_action.add_pin) then
    player.print{ L .. "map-pin-permission" }
    return
  end

  local machine = data.route.machines[data.route.index]
  if not production.can_visit(machine, player.force, entry) then
    player.print{ L .. "map-pin-missing" }
    return
  end

  local label = pin_label(entry.kind, entry.name, entry.quality)
  local pin, added = position_pin(player, machine.surface, machine.position, label)
  if not (pin and pin.valid) then
    player.print{ L .. "map-pin-missing" }
  elseif not added then
    player.print{ L .. "map-pin-exists" }
  else
    player.print{ L .. "map-pinned" }
  end
end

return navigation
