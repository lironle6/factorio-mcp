local companion = require("scripts.companion")
local approach = require("scripts.actions.approach")
local items = require("scripts.items")
local M = {}

local function target(name, c)
  if type(name) ~= "string" then error("a player name string is required") end
  local p = game.get_player(name)
  if not (p and p.valid and p.character and p.character.valid) then
    error("player " .. name .. " has no live character")
  end
  if p.force ~= c.force then error("player is on a different force") end
  if p.surface ~= c.surface then error("player is on a different surface") end
  return p
end

function M.inspect(params)
  local c = companion.require_companion()
  local p = target(params.player, c)
  local dx, dy = p.position.x - c.position.x, p.position.y - c.position.y
  if dx * dx + dy * dy > c.reach_distance ^ 2 then error("player is out of reach") end
  return { player = p.name, position = p.position, items = items.inventory_map(p.get_main_inventory()) }
end

function M.start(task)
  local c = companion.require_companion()
  target(task.player, c)
  if type(task.items) ~= "table" or next(task.items) == nil then error("specify item counts") end
  if task.direction ~= "give" and task.direction ~= "take" then error("direction must be give or take") end
  for key, count in pairs(task.items) do
    if type(key) ~= "string" or type(count) ~= "number" or count < 1 or count % 1 ~= 0 then
      error("items must map item names to positive integer counts")
    end
    local name, quality = items.parse(key)
    if not prototypes.item[name] or not prototypes.quality[quality] then error("unknown item or quality: " .. key) end
  end
end

function M.tick(task)
  local c = companion.require_companion()
  local p = target(task.player, c)
  local reached = approach.ensure(task, c, p.position, c.reach_distance)
  if reached ~= "ok" then return reached end
  local source, destination = c.get_main_inventory(), p.get_main_inventory()
  if task.direction == "take" then source, destination = destination, source end
  if not source or not destination then error("a main inventory is unavailable") end
  local keys, details, total = {}, {}, 0
  for key in pairs(task.items) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local requested = task.items[key]
    local name, quality = items.parse(key)
    local moved = 0
    -- Engine stack transfers preserve ammo, durability, tags and equipment.
    for i = 1, #source do
      local stack = source[i]
      if stack.valid_for_read and stack.name == name and stack.quality.name == quality then
        for j = 1, #destination do
          if moved >= requested or not stack.valid_for_read then break end
          local before = stack.count
          destination[j].transfer_stack(stack, math.min(requested - moved, before))
          moved = moved + before - (stack.valid_for_read and stack.count or 0)
        end
      end
      if moved >= requested then break end
    end
    total = total + moved
    details[#details + 1] = moved .. "/" .. requested .. " " .. key
  end
  return { status = total > 0 and "done" or "failed",
    detail = task.direction .. " " .. p.name .. ": " .. table.concat(details, ", ") }
end

return M
