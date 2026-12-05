-- follow_player: persistent task — runs until cancelled or replaced, never
-- returns done. Walks toward the player when too far, stands still when close.
local companion = require("scripts.companion")
local walk = require("scripts.actions.walk")

local auto_shoot = require("scripts.auto_shoot")

local M = {}

local SLACK = 0.1 -- start walking when further than distance + SLACK
local RETARGET_DIST_SQ = 25 -- avoid restarting long path requests while the player moves
local RETRY_DELAY_TICKS = 60 -- pause after a failed walk attempt, then try again

local function dist_sq(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

function M.start(task)
  companion.require_companion()
  if task.player ~= nil and type(task.player) ~= "string" then
    error("follow_player: player must be a player name string")
  end
  task.distance = math.max(tonumber(task.distance) or 0.5, 0.5)
  task._follow = {}
end

local function move(task)
  local c = companion.get()
  if not c then
    return { status = "failed", detail = "the companion character is gone" }
  end

  local p
  if task.player then
    p = game.get_player(task.player)
    if not p or not p.connected then
      return { status = "failed", detail = "player " .. task.player .. " isn't online — can't follow them" }
    end
  else
    p = game.connected_players[1]
    if not p then
      return { status = "failed", detail = "no players are online to follow" }
    end
  end
  if p.surface ~= c.surface then
    return { status = "failed", detail = p.name .. " is on a different surface — I can't follow them there" }
  end

  local f = task._follow
  local ppos = p.position
  local near = task.distance + SLACK

  if dist_sq(c.position, ppos) <= near * near then
    f.walk = nil
    c.walking_state = { walking = false }
    return nil
  end

  -- Direct steps keep up nearby; use the pathfinder if a wall blocks them.
  if dist_sq(c.position, ppos) <= 16 and not f.direct_blocked then
    if not f.direct_pos then
      f.direct_pos, f.direct_tick = { x = c.position.x, y = c.position.y }, game.tick
    elseif game.tick - f.direct_tick >= 30 then
      f.direct_blocked = dist_sq(c.position, f.direct_pos) < 0.01
      f.direct_pos, f.direct_tick = { x = c.position.x, y = c.position.y }, game.tick
    end
    if not f.direct_blocked then
      f.walk = nil
      c.walking_state = { walking = true, direction = walk.direction_toward(c.position, ppos) }
      return nil
    end
  end

  if f.retry_at then
    if game.tick < f.retry_at then
      c.walking_state = { walking = false }
      return nil
    end
    f.retry_at = nil
  end

  if not f.walk or dist_sq(ppos, f.walk_target) > RETARGET_DIST_SQ then
    f.walk = {}
    f.walk_target = { x = ppos.x, y = ppos.y }
    walk.begin(f.walk, c, f.walk_target, task.distance)
  end

  local r = walk.step(f.walk, c, task.id)
  if r == "arrived" then
    f.walk = nil
    f.direct_blocked, f.direct_pos = nil, nil
  elseif type(r) == "table" then
    -- blocked for now — a persistent task waits and retries instead of failing
    f.walk = nil
    f.retry_at = game.tick + RETRY_DELAY_TICKS
  end
  return nil
end

function M.tick(task)
  -- Migrate active jobs saved before shooting became an independent control.
  if task.combat ~= nil then
    auto_shoot.set({ enabled = task.combat, player = task.player })
    task.combat = nil
  end
  return move(task)
end

return M
