-- Idle construction uses real inventory stacks and the normal approach walker.
local companion = require("scripts.companion")
local handoff = require("scripts.handoff")
local approach = require("scripts.actions.approach")
local placement = require("scripts.placement")
local vision = require("scripts.vision")
local items = require("scripts.items")
local M = {}
local RADIUS, RETRY_TICKS = 32, 300

local function distance(a, b)
  return (a.x - b.x)^2 + (a.y - b.y)^2
end

local function key(ghost)
  return ghost.position.x .. ":" .. ghost.position.y .. ":" .. ghost.ghost_name
end

local function matching(inv, name, quality, needed)
  local selected, count, health = {}, 0, 1
  for i=1,#inv do
    local stack = inv[i]
    if stack.valid_for_read and stack.name == name and stack.quality.name == quality then
      local n = math.min(needed-count, stack.count)
      selected[#selected+1] = {stack=stack, count=n}
      count = count+n
      health = math.min(health, stack.health)
      if count == needed then break end
    end
  end
  return selected, count, health
end

local function requirement(ghost)
  for _, item in ipairs(ghost.ghost_prototype.items_to_place_this or {}) do
    local proto = prototypes.item[item.name]
    -- Data-bearing items need a native player build to restore their contents.
    if proto and proto.type ~= "item-with-entity-data" and proto.type ~= "item-with-tags" and proto.type ~= "item-with-inventory" then
      return item.name, ghost.quality.name, item.count
    end
  end
end

function M.stop(pref)
  if pref and pref.work then
    local c = companion.get()
    if c then c.walking_state = {walking=false} end
    pref.work = nil
  end
end

local function abandon(pref, ghost, message)
  if ghost and ghost.valid then pref.skipped[key(ghost)] = game.tick + RETRY_TICKS end
  pref.detail = message
  M.stop(pref)
end

local function step(pref, c, player)
  pref.skipped = pref.skipped or {}
  if not pref.work then
    if game.tick < (pref.scan_at or 0) then return false end
    pref.scan_at = game.tick + 60
    for k, until_tick in pairs(pref.skipped) do
      if until_tick <= game.tick then pref.skipped[k] = nil end
    end
    local ghosts = vision.filter_known(c.surface.find_entities_filtered({
      position=player.position, radius=RADIUS, type="entity-ghost", force=c.force}), c.surface, c.force)
    table.sort(ghosts, function(a,b)
      local da, db = distance(c.position,a.position), distance(c.position,b.position)
      if da ~= db then return da < db end
      return key(a) < key(b)
    end)
    for _, ghost in ipairs(ghosts) do
      if not pref.skipped[key(ghost)] then
        local name, quality, count = requirement(ghost)
        if name then
          c.walking_state = {walking=false}
          pref.work = {id=0, ghost=ghost, item=name, quality=quality, count=count}
          break
        end
      end
    end
    if not pref.work then pref.detail = "No buildable ghosts nearby" return false end
  end
  local work = pref.work
  local ghost = work.ghost
  if not ghost.valid or ghost.surface ~= c.surface or ghost.force ~= c.force
      or distance(player.position, ghost.position) > RADIUS^2 then
    M.stop(pref) return false
  end
  local inv = c.get_main_inventory()
  local selected, count, health = matching(inv, work.item, work.quality, work.count)
  if count < work.count then
    -- Handoff rechecks the moving player and touches their inventory only in reach.
    if not work.handoff then
      work.handoff = {id=0, player=player.name, direction="take",
        items={[items.key(work.item, work.quality)]=work.count-count}}
      handoff.start(work.handoff)
    end
    pref.detail = "Collecting " .. work.item .. " from " .. player.name
    local result = handoff.tick(work.handoff)
    if result then
      work.handoff = nil
      work._approach = nil
      local _, available = matching(inv,work.item,work.quality,work.count)
      if available < work.count then abandon(pref,ghost,"Missing " .. work.item) return false end
    end
    return true
  end
  if work.handoff then work.handoff=nil c.walking_state={walking=false} end
  pref.detail = "Building " .. ghost.ghost_name
  local reached = approach.ensure(work,c,ghost.position,c.build_distance)
  if type(reached)=="table" then abandon(pref,ghost,reached.detail) return false end
  if reached ~= "ok" then return true end
  local aside = approach.step_aside(work,c,placement.footprint(ghost.ghost_prototype,ghost.position,ghost.direction))
  if type(aside)=="table" then abandon(pref,ghost,aside.detail) return false end
  if aside ~= "ok" then return true end
  -- Revival preserves blueprint settings; manual checks prevent script-only placement.
  if not c.surface.can_place_entity({name=ghost.ghost_name, position=ghost.position,
      direction=ghost.direction, quality=work.quality, force=c.force,
      build_check_type=defines.build_check_type.manual}) then
    abandon(pref,ghost,"Placement blocked") return false
  end
  local area = ghost.bounding_box
  if #c.surface.find_entities_filtered({area=area,type="item-entity"}) > 0 then
    abandon(pref,ghost,"Loose items in footprint") return false
  end
  local tags = ghost.tags
  local _, built = ghost.revive({overflow=inv})
  if not built then abandon(pref,ghost,"Placement blocked") return false end
  for _, entry in ipairs(selected) do entry.stack.count=entry.stack.count-entry.count end
  if built.health then built.health=math.min(built.health,built.max_health*health) end
  script.raise_script_revive({entity=built,tags=tags})
  pref.detail = "Built " .. built.name
  M.stop(pref)
  pref.scan_at = game.tick + 1
  return true
end

function M.tick(pref)
  if not pref or not pref.enabled then return false end
  local c = companion.get()
  local player = pref.player and game.get_player(pref.player)
  if not c or not player or not player.connected or not player.character or not player.character.valid
      or player.force ~= c.force or player.surface ~= c.surface then
    M.stop(pref) return false
  end
  local ok, busy = pcall(step,pref,c,player)
  if not ok then
    pref.skipped = pref.skipped or {}
    abandon(pref,pref.work and pref.work.ghost,tostring(busy))
    return false
  end
  return busy
end

return M
