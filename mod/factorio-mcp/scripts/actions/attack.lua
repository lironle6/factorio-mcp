-- Shared combat uses engine attacks, including its normal melee fallback.
local equipment = require("scripts.equipment")
local vision = require("scripts.vision")
local M = {}

function M.stop(c)
  c.shooting_state = { state = defines.shooting.not_shooting }
end

function M.while_walking()
  local s = settings and settings.global and settings.global["factorio-mcp-shoot-while-walking"]
  return s ~= nil and s.value == true
end

function M.range(c)
  local gun, slot = equipment.current_gun(c)
  local _, ammo = equipment.slot_ammo(c, slot)
  if gun and ammo > 0 then
    c.selected_gun_index = slot
    return prototypes.item[gun].attack_parameters.range
  end
  return c.prototype.tool_attack_distance or 1.5
end

function M.player(c, name)
  local p
  if name then p = game.get_player(name) else p = game.connected_players[1] end
  if p and p.connected and p.character and p.character.valid and p.surface == c.surface then return p end
end

function M.target(c, center, radius, priority)
  local best, best_d
  for _, e in ipairs(vision.filter_visible(c.surface.find_entities_filtered({
    type = { "unit", "unit-spawner", "turret" }, force = game.forces.enemy,
    position = center, radius = radius,
  }), c.surface, c.force)) do
    if e.valid then
      local dx, dy = e.position.x - priority.x, e.position.y - priority.y
      local d = dx * dx + dy * dy
      if not best or d < best_d then best, best_d = e, d end
    end
  end
  return best
end

function M.fire(c, target)
  M.stop(c)
  if not (target and target.valid) then return false end
  if c.walking_state.walking and not M.while_walking() then return false end
  local dx, dy = target.position.x - c.position.x, target.position.y - c.position.y
  local range = M.range(c)
  if dx * dx + dy * dy > range * range then return false end
  c.shooting_state = { state = defines.shooting.shooting_enemies,
    position = { x = target.position.x, y = target.position.y } }
  return true
end

return M
