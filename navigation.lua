local production = require("production")
local navigation = {}

local L = "automation-checklist."
local TAG_NAME = "Automation Checklist"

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
  for _, action in ipairs{ "next", "pin", "back" } do
    actions.add{
      type = "button", name = "ac_" .. action, caption = { L .. "map-" .. action },
      tooltip = { L .. "map-" .. action .. "-tooltip" },
      tags = { ac_action = "map_" .. action }
    }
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
  if group and not group.allows_action(defines.input_action.edit_custom_tag) then
    player.print{ L .. "map-pin-permission" }
    return
  end

  local machine = data.route.machines[data.route.index]
  if not production.can_visit(machine, player.force, entry) then
    player.print{ L .. "map-pin-missing" }
    return
  end

  local force, surface, position = player.force, machine.surface, machine.position
  local area = {
    { position.x - 0.1, position.y - 0.1 },
    { position.x + 0.1, position.y + 0.1 }
  }
  for _, tag in pairs(force.find_chart_tags(surface, area)) do
    local icon = tag.icon
    if tag.text == TAG_NAME and icon and (icon.type or "item") == entry.kind and icon.name == entry.name
      and (icon.quality or "normal") == (entry.quality or "normal") then
      player.print{ L .. "map-pin-exists" }
      return
    end
  end

  local tag = force.add_chart_tag(surface, {
    position = position,
    icon = { type = entry.kind, name = entry.name, quality = entry.quality },
    text = TAG_NAME,
    last_user = player
  })
  player.print{ L .. (tag and "map-pinned" or "map-pin-missing") }
end

return navigation
