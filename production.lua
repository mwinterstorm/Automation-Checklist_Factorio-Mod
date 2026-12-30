local production = {}

local MACHINE_TYPES = { "assembling-machine", "furnace", "mining-drill", "offshore-pump" }
local MACHINE_CACHE_TICKS = 600
local DIRTY_CACHE_TICKS = 180

function production.key(kind, name, quality)
  if kind == "fluid" then
    return "fluid:" .. name
  end
  return "item:" .. name .. ":" .. (quality or "normal")
end

local function item_or_fluid_id(entry)
  if entry.kind == "fluid" then return entry.name end
  return { name = entry.name, quality = entry.quality }
end

local function machine_products(entity)
  if entity.type == "offshore-pump" then
    local fluid = entity.get_fluid_source_fluid()
    if fluid then return { { type = "fluid", name = fluid } } end
  elseif entity.type == "mining-drill" then
    local target = entity.mining_target
    if target then return target.prototype.mineable_properties.products end
  else
    local recipe, quality = entity.get_recipe()
    if recipe then return recipe.products, quality and quality.name end

    if entity.type == "furnace" then
      local previous = entity.previous_recipe
      if previous then
        recipe = previous.name
        if type(recipe) == "string" then recipe = prototypes.recipe[recipe] end
        quality = previous.quality
        if quality and type(quality) ~= "string" then quality = quality.name end
        return recipe and recipe.products, quality
      end
    end
  end
end

local function find_machines(force, surface)
  return surface.find_entities_filtered{ force = force, type = MACHINE_TYPES }
end

local function scan_machines(force, surface)
  local counts = {}
  for _, entity in pairs(find_machines(force, surface)) do
    local products, quality = machine_products(entity)
    if products then
      local seen = {}
      for _, product in pairs(products) do
        local key = production.key(product.type, product.name, quality)
        if not seen[key] then
          counts[key] = (counts[key] or 0) + 1
          seen[key] = true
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

function production.sources(force, surface_index)
  local sources = {}
  for _, surface in pairs(selected_surfaces(surface_index)) do
    sources[#sources + 1] = {
      counts = machine_counts(force, surface),
      surface = surface.name,
      item = force.get_item_production_statistics(surface),
      fluid = force.get_fluid_production_statistics(surface)
    }
  end
  return sources
end

function production.measure(entry, sources, precision)
  local id = item_or_fluid_id(entry)
  local machines, rate = 0, 0
  local active_statistics = {}
  for _, source in ipairs(sources) do
    machines = machines + (source.counts[entry.key] or 0)
    local statistics = source[entry.kind]
    local surface_rate = statistics.get_flow_count{
      name = id,
      category = "input",
      precision_index = precision,
      count = false
    }
    rate = rate + surface_rate
    if surface_rate > 0 then active_statistics[#active_statistics + 1] = statistics end
  end
  return machines, rate, active_statistics
end

local function matches(entity, entry)
  local products, quality = machine_products(entity)
  if not products then return false end
  for _, product in pairs(products) do
    if production.key(product.type, product.name, quality) == entry.key then return true end
  end
  return false
end

local function is_charted(force, entity)
  local position = entity.position
  local chunk = { x = math.floor(position.x / 32), y = math.floor(position.y / 32) }
  return force.is_chunk_charted(entity.surface, chunk)
end

function production.can_visit(entity, force, entry)
  return entity and entity.valid and entity.force == force
    and not force.get_surface_hidden(entity.surface)
    and is_charted(force, entity) and matches(entity, entry)
end

function production.find_producers(force, surface_index, entry)
  local producers = {}
  for _, surface in pairs(selected_surfaces(surface_index)) do
    if not force.get_surface_hidden(surface) then
      for _, entity in pairs(find_machines(force, surface)) do
        if matches(entity, entry) and is_charted(force, entity) then
          producers[#producers + 1] = entity
        end
      end
    end
  end
  table.sort(producers, function(left, right)
    return (left.unit_number or 0) < (right.unit_number or 0)
  end)
  return producers
end

function production.logistic_networks(force, sources)
  local networks = {}
  local by_surface = force.logistic_networks
  for _, source in ipairs(sources) do
    for _, network in pairs(by_surface[source.surface] or {}) do
      if network.valid then
        for _, cell in ipairs(network.cells) do
          if not cell.mobile then
            networks[#networks + 1] = network
            break
          end
        end
      end
    end
  end
  return networks
end

function production.stock(entry, inventory, networks)
  local id = item_or_fluid_id(entry)
  local logistics = 0
  for _, network in ipairs(networks) do
    logistics = logistics + network.get_item_count(id)
  end
  return inventory and inventory.get_item_count(id), logistics
end

production.history_bars = 20

function production.history(entry, statistics, precision)
  local buckets, peak = {}, 0
  local samples_per_bar = 300 / production.history_bars
  local query = {
    name = item_or_fluid_id(entry), category = "input", precision_index = precision, count = false
  }
  -- Factorio orders samples newest first. Fill the chart from oldest to newest.
  for bucket = 1, production.history_bars do
    local total = 0
    local first = (production.history_bars - bucket) * samples_per_bar + 1
    for _, source in ipairs(statistics) do
      for sample = first, first + samples_per_bar - 1 do
        query.sample_index = sample
        total = total + source.get_flow_count(query)
      end
    end
    local rate = total / samples_per_bar
    buckets[bucket] = rate
    peak = math.max(peak, rate)
  end
  return buckets, peak
end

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

return production
