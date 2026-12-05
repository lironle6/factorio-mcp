-- fight: anchored area combat. Walks into gun range, re-sets shooting_state
-- every tick (one-shot writes, like walking_state), moves to the next enemy
-- until the radius is clear, retreats toward a player at low health.
local companion = require("scripts.companion")
local attack = require("scripts.actions.attack")
local walk = require("scripts.actions.walk")

local M = {}

local DEFAULT_RADIUS = 20
local MAX_RADIUS = 40
local DEFAULT_FLEE_BELOW = 0.3
local stop_shooting = attack.stop

local function kills_phrase(n)
  return string.format("%d kill%s", n, n == 1 and "" or "s")
end

function M.start(task)
  local c = companion.require_companion()
  task.radius = math.min(tonumber(task.radius) or DEFAULT_RADIUS, MAX_RADIUS)
  task.flee_below = tonumber(task.flee_below) or DEFAULT_FLEE_BELOW
  local anchor = (task.target and type(task.target.x) == "number") and task.target or c.position
  task._fight = {
    anchor = { x = anchor.x, y = anchor.y },
    kills = 0,
    range = attack.range(c),
    engaged = false,
  }
end

function M.tick(task)
  local c = companion.get()
  if not c then
    return { status = "failed", detail = "the companion character is gone" }
  end
  local f = task._fight

  -- Low health → break off and retreat toward a player (or the spawn point).
  local max_health = 250
  pcall(function() max_health = c.max_health end)
  if (c.health or 0) / max_health < task.flee_below then
    stop_shooting(c)
    if not f.retreat then
      local dest
      local p = game.connected_players[1]
      if p and p.character then
        dest = { x = p.position.x, y = p.position.y }
      else
        local sp = c.force.get_spawn_position(c.surface)
        dest = { x = sp.x, y = sp.y }
      end
      f.retreat = {}
      walk.begin(f.retreat, c, dest, 3)
    end
    local r = walk.step(f.retreat, c, task.id)
    if r == "arrived" or type(r) == "table" then
      return {
        status = "done",
        detail = string.format("retreated at low health after %s — patch me up before the next fight",
          kills_phrase(f.kills)),
      }
    end
    return nil
  end

  if f.target and not f.target.valid and f.engaged then
    f.kills = f.kills + 1
    f.engaged = false
  end
  local player = attack.player(c, task.player)
  local target = attack.target(c, f.anchor, task.radius, player and player.position or c.position)
  if target ~= f.target then f.walk = nil end
  f.target = target
  if not target then
    stop_shooting(c)
    return { status = "done", detail = string.format("area cleared — %s", kills_phrase(f.kills)) }
  end
  f.range = attack.range(c)

  local dx, dy = target.position.x - c.position.x, target.position.y - c.position.y
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist > math.max(f.range - 0.2, 0.5) then
    stop_shooting(c)
    -- Walk toward the target; re-plan when it has drifted from the walk goal.
    if not f.walk or not f.walk_goal
      or math.abs(f.walk_goal.x - target.position.x) + math.abs(f.walk_goal.y - target.position.y) > 3 then
      f.walk = {}
      f.walk_goal = { x = target.position.x, y = target.position.y }
      walk.begin(f.walk, c, f.walk_goal, math.max(f.range - 0.2, 0.5))
    end
    local r = walk.step(f.walk, c, task.id)
    if type(r) == "table" then
      -- Unreachable (water in between?) — drop this target and look for another.
      f.target = nil
      f.walk = nil
    elseif r == "arrived" then
      f.walk = nil
    end
    attack.fire(c, target)
    return nil
  end

  c.walking_state = { walking = false }
  f.engaged = true
  attack.fire(c, target)
  return nil
end

return M
