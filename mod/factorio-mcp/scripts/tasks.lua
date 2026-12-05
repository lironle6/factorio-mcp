-- Job queue + per-tick dispatcher. RCON calls enqueue; execution happens in
-- on_tick (always registered, early-exit when idle). Each character has its
-- own lane, so different characters' jobs run in parallel. A character can
-- only see and cancel its own jobs. Every finished job (except quiet plan
-- steps and cancellations) is also logged as a job_done/job_failed event.
local companion = require("scripts.companion")
local events = require("scripts.events")
local walk = require("scripts.actions.walk")
local follow = require("scripts.actions.follow")
local auto_shoot = require("scripts.auto_shoot")
local ghost_builder = require("scripts.ghost_builder")
local job_view = require("scripts.job_view")
local mine = require("scripts.actions.mine")
local build = require("scripts.actions.build")
local craft = require("scripts.actions.craft")
local transfer = require("scripts.actions.transfer")
local refuel = require("scripts.actions.refuel")
local drive = require("scripts.actions.drive")
local build_plan = require("scripts.actions.build_plan")
local deconstruct = require("scripts.actions.deconstruct")
local fight = require("scripts.actions.fight")

local M = {}

local function clean(err)
  return (tostring(err):gsub("^__[%w%-_]+__/[%w%-_/%.]+:%d+: ", ""))
end

local RECORD_TTL_TICKS = 5 * 60 * 60 -- keep finished-task records for 5 minutes
local PRUNE_INTERVAL_TICKS = 3600

local runners = {
  walk_to = walk,
  handoff = require("scripts.handoff"),
  follow_player = follow,
  mine = mine,
  place = build.place,
  rotate = build.rotate,
  set_recipe = build.set_recipe,
  craft = craft,
  insert = transfer.insert,
  extract = transfer.extract,
  keep_fueled = refuel,
  drive_to = drive,
  defend_area = require("scripts.actions.defend"),
  build_plan = build_plan,
  build_blueprint = require("scripts.actions.build_blueprint"),
  deconstruct = deconstruct,
  fight = fight,
  wait_until = require("scripts.actions.wait_until"),
  say = require("scripts.actions.say"),
  measure_belt = require("scripts.belts").measure,
  pick_up = require("scripts.actions.pickup"),
}

-- One lane (queue + active) per companion; tasks in different lanes run in
-- the same tick, so companions genuinely work in parallel.
local function lane(name)
  local lanes = storage.tasks.by_companion
  local l = lanes[name]
  if not l then
    l = { queue = {}, active = nil }
    lanes[name] = l
  end
  return l
end

local function stop_body()
  local c = companion.get()
  if c then
    c.walking_state = { walking = false }
    c.mining_state = { mining = false }
    pcall(function()
      c.shooting_state = { state = defines.shooting.not_shooting }
    end)
  end
end

-- finish() runs with the companion context already set to the task's owner.
local function record(task, status, detail)
  storage.tasks.records[task.id] = {
    status = status,
    detail = detail or "",
    finished_tick = game.tick,
    companion = task.companion,
    type = task.type,
    label = job_view.describe(task, task.companion).label,
  }
end

local function finish(task, status, detail)
  if task._pick_note then detail = (detail or "") .. " — NOTE: " .. task._pick_note end
  -- a job that ends early undoes its engine-side work (e.g. queued crafts)
  if status ~= "done" then
    local r = runners[task.type]
    if r and r.stop then pcall(r.stop, task) end
  end
  record(task, status, detail)
  local l = lane(task.companion or companion.DEFAULT)
  if status == "failed" and not task.optional then
    l.failed = { id=task.id, label=job_view.describe(task, task.companion).label, detail=detail }
    if task.type == "follow_player" then l.follow_retry = game.tick + 60 end
  end
  if l.active and l.active.id == task.id then
    l.active = nil
  end
  stop_body()

  -- A failed step of a plan takes its dependent siblings down with it: later
  -- steps of the same chain are cancelled so the brain gets ONE failure event
  -- instead of a cascade ("insert the plates" can't work if the craft failed).
  -- The chain is also remembered as failed: a fast failure can beat the
  -- remaining enqueue RPCs to the punch, so late arrivals of the same chain
  -- are cancelled at enqueue time (see M.enqueue).
  -- An optional step (a fuel top-up, say) reports its failure but doesn't
  -- take the rest of the chain down; it is still cancelled like any other
  -- step when something before it fails.
  if status == "failed" and task.chain and not task.optional then
    storage.tasks.failed_chains = storage.tasks.failed_chains or {}
    storage.tasks.failed_chains[task.chain] = game.tick
    local l2 = lane(task.companion or companion.DEFAULT)
    local kept = {}
    for _, q in ipairs(l2.queue) do
      if q.chain == task.chain then
        record(q, "cancelled", "skipped: an earlier step of the same plan failed")
      else
        kept[#kept + 1] = q
      end
    end
    l2.queue = kept
  end

  -- Log the outcome so an agent waiting on events hears about it. `quiet`
  -- suppresses the success event (run_plan marks every step but the last
  -- quiet, so a whole plan reports once). Failures always report;
  -- cancellations stay silent.
  pcall(function()
    local who = task.companion or companion.DEFAULT
    if status == "done" and not task.quiet then
      events.push("job_done", "job #" .. task.id .. " (" .. task.type .. ") done: " .. (detail or "done"),
        { companion = who, job_id = task.id })
    elseif status == "failed" and task.optional then
      events.push("optional_job_failed", "optional job #" .. task.id .. " (" .. task.type .. ") failed, the rest "
        .. "of the queue goes on: " .. (detail or "no detail"), { companion = who, job_id = task.id })
    elseif status == "failed" then
      events.push("job_failed", "job #" .. task.id .. " (" .. task.type .. ") FAILED: " .. (detail or "no detail"),
        { companion = who, job_id = task.id })
    end
  end)
end

local function cancel_lane(name)
  local l = lane(name)
  local n = 0
  for _, q in ipairs(l.queue) do
    record(q, "cancelled", "")
    n = n + 1
  end
  l.queue = {}
  if l.active then
    companion.set_context(name)
    finish(l.active, "cancelled", "")
    n = n + 1
  end
  return n
end

function M.enqueue(params)
  local task = params.task
  if type(task) ~= "table" or not runners[task.type] then
    -- Name the running mod version: the skew class is a client that knows a
    -- task this older mod has never heard of, and "unknown task type" alone
    -- reads like a typo instead of a version gap.
    local ok, v = pcall(function() return script.active_mods["factorio-mcp"] end)
    error("unknown task type: " .. tostring(type(task) == "table" and task.type or task)
      .. " — this server runs factorio-mcp " .. (ok and v or "?")
      .. "; the task may need a newer mod (the client gates tools on this version)")
  end
  local name = companion.context()
  companion.require_companion(name)
  -- A client that lost the reply to an enqueue (dropped RCON connection) sends
  -- the same request_id again; answer with the job the first attempt made.
  local rid = params.request_id and tostring(params.request_id)
  if rid then
    storage.tasks.request_ids = storage.tasks.request_ids or {}
    local prev = storage.tasks.request_ids[rid]
    if prev then return { task_id = prev.task_id, companion = name, cancelled = prev.cancelled, duplicate = true } end
  end
  if params.replace then
    cancel_lane(name)
    companion.set_context(name)
  end
  local t = storage.tasks
  task.id = t.next_id
  t.next_id = t.next_id + 1
  task.status = "queued"
  task.companion = name
  task.enqueued_tick = game.tick
  task.background = params.background == true
  task.quiet = params.quiet == true
  task.optional = params.optional == true
  if params.chain ~= nil then task.chain = tostring(params.chain) end

  -- Late arrival of an already-failed plan: cancel silently right here (the
  -- failure that killed the chain already produced its one event).
  local fc = storage.tasks.failed_chains
  if task.chain and fc and fc[task.chain] then
    record(task, "cancelled", "skipped: an earlier step of the same plan failed")
    if rid then storage.tasks.request_ids[rid] = { task_id = task.id, cancelled = true, tick = game.tick } end
    return { task_id = task.id, companion = name, cancelled = true }
  end

  local l = lane(name)
  if task.type ~= "follow_player" then l.failed = nil end
  if task.type == "follow_player" then
    l.follow = { enabled=true, player=task.player, distance=task.distance or 2 }
  else
    -- Following is the idle job: new missions take its place without replacing other work.
    if l.active and l.active.type == "follow_player" then finish(l.active, "cancelled", "new mission") end
    for i = #l.queue, 1, -1 do
      if l.queue[i].type == "follow_player" then
        record(l.queue[i], "cancelled", "following resumes after missions")
        table.remove(l.queue, i)
      end
    end
  end
  l.queue[#l.queue + 1] = task
  if rid then storage.tasks.request_ids[rid] = { task_id = task.id, tick = game.tick } end
  return { task_id = task.id, companion = name }
end

local function not_yours(id)
  error("job #" .. id .. " doesn't belong to your character")
end

function M.get(params)
  local id = tonumber(params.task_id)
  if not id then error("get_task requires task_id") end
  local me = companion.context()
  for name, l in pairs(storage.tasks.by_companion) do
    if l.active and l.active.id == id then
      if name ~= me then not_yours(id) end
      return { status = "running", detail = "", type = l.active.type }
    end
    for _, q in ipairs(l.queue) do
      if q.id == id then
        if name ~= me then not_yours(id) end
        return { status = "queued", detail = "", type = q.type }
      end
    end
  end
  local rec = storage.tasks.records[id]
  if rec then
    if rec.companion and rec.companion ~= me then not_yours(id) end
    return { status = rec.status, detail = rec.detail, type = rec.type }
  end
  error("unknown job #" .. id .. " (finished jobs are forgotten after 5 minutes)")
end

-- Own lane only: the active job, the queue, and recently finished jobs.
function M.list(params)
  local me = companion.context()
  local l = lane(me)
  local out = { queued = {}, recent = {}, paused = l.paused == true, follow = l.follow, failed = l.failed }
  out.ghost_building = l.ghost_builder and l.ghost_builder.enabled and l.ghost_builder.work ~= nil
  if l.active then
    out.active = job_view.describe(l.active, me)
    if l.respawn_at then out.active.status = "waiting to respawn" end
  end
  for _, q in ipairs(l.queue) do out.queued[#out.queued + 1] = job_view.describe(q, me) end
  local recent = {}
  for id, rec in pairs(storage.tasks.records) do
    if rec.companion == me then
      recent[#recent + 1] = { id = id, type = rec.type, label = rec.label, status = rec.status, detail = rec.detail,
        ago_s = math.floor((game.tick - rec.finished_tick) / 60) }
    end
  end
  table.sort(recent, function(a, b) return a.id > b.id end)
  local limit = math.max(1, math.min(tonumber(params.limit) or 10, 50))
  for i = 1, math.min(#recent, limit) do out.recent[i] = recent[i] end
  return out
end

function M.cancel(params)
  local me = companion.context()
  if params.all then
    local l = lane(me)
    if l.ghost_builder then l.ghost_builder.enabled=false ghost_builder.stop(l.ghost_builder) end
    if l.follow then l.follow.enabled = false end
    if l.follower then stop_body() l.follower = nil end
    return { cancelled = cancel_lane(me) }
  end
  local id = tonumber(params.task_id)
  if not id then error("cancel requires task_id or all=true") end
  local l = lane(me)
  if l.active and l.active.id == id then
    if l.active.type == "follow_player" and l.follow then l.follow.enabled = false end
    finish(l.active, "cancelled", "")
    return { cancelled = 1 }
  end
  for i, q in ipairs(l.queue) do
    if q.id == id then
      table.remove(l.queue, i)
      if q.type == "follow_player" and l.follow then l.follow.enabled = false end
      record(q, "cancelled", "")
      return { cancelled = 1 }
    end
  end
  for name, other in pairs(storage.tasks.by_companion) do
    if name ~= me then
      if other.active and other.active.id == id then not_yours(id) end
      for _, q in ipairs(other.queue) do
        if q.id == id then not_yours(id) end
      end
    end
  end
  local rec = storage.tasks.records[id]
  if rec and rec.companion ~= me then not_yours(id) end
  return { cancelled = 0 }
end

local fields = {
  walk_to="target arrive_within", drive_to="target arrive_within", follow_player="player distance combat",
  mine="target resource count", craft="recipe count", handoff="player items direction",
  place="item target direction underground_type fast_replace", rotate="target direction",
  set_recipe="target recipe", insert="target items", extract="target items all",
  keep_fueled="center radius fuel", defend_area="center radius", fight="target radius flee_below player",
  deconstruct="target area", build_plan="steps stop_on_error auto_craft",
  build_blueprint="string label book index target direction auto_craft stop_on_error",
  wait_until="seconds item count at research timeout_s", say="text", measure_belt="target seconds",
  pick_up="target radius",
}

local function checked_parameters(task, params)
  if type(params) ~= "table" then error("parameters must be an object") end
  local allowed = {}
  for field in (fields[task.type] or ""):gmatch("%S+") do allowed[field] = true end
  for key, value in pairs(params) do
    if not allowed[key] then error("not an editable parameter: " .. tostring(key)) end
    if key == "count" and (type(value) ~= "number" or value < 1 or value % 1 ~= 0
        or (task.type == "craft" and value > 1000) or (task.type == "mine" and value > 200)) then error("count is out of range") end
    if key == "distance" and (type(value) ~= "number" or value < 0.5 or value > 10) then
      error("following distance must be 0.5..10")
    end
    if key == "target" or key == "at" or key == "center" then
      if type(value) ~= "table" or type(value.x) ~= "number" or type(value.y) ~= "number" then
        error(key .. " must contain numeric x and y")
      end
    end
    if key == "items" then
      if type(value) ~= "table" or not next(value) then error("items must contain item counts") end
      for item, count in pairs(value) do
        if type(item) ~= "string" or type(count) ~= "number" or count < 1 or count % 1 ~= 0 then
          error("items must map names to positive integer counts")
        end
      end
    end
    if key == "player" or key == "resource" or key == "recipe" or key == "item" then
      if type(value) ~= "string" or value == "" then error(key .. " must be a nonempty string") end
    end
  end
  local kind = task.type
  if kind == "mine" and ((params.resource ~= nil) == (params.target ~= nil)) then
    error("mine needs either resource or target")
  end
  if kind == "craft" and not params.recipe then error("craft requires recipe") end
  if kind == "handoff" and (not params.player or not params.items
      or (params.direction ~= "give" and params.direction ~= "take")) then
    error("handoff requires player, items and direction give/take")
  end
  local needs_target = {walk_to=true, drive_to=true, place=true, rotate=true, set_recipe=true,
    insert=true, extract=true, measure_belt=true}
  if needs_target[kind] and not params.target then error(kind .. " requires target") end
  if kind == "insert" and not params.items then error("insert requires items") end
  if kind == "extract" and not params.items and not params.all then error("extract requires items or all") end
  if kind == "place" and not params.item then error("place requires item") end
  if kind == "set_recipe" and not params.recipe then error("set_recipe requires recipe") end
  if kind == "build_plan" and (type(params.steps) ~= "table" or #params.steps == 0) then
    error("build_plan requires steps")
  end
  return params
end

function M.control(params)
  local l = lane(companion.context())
  local action = params.action
  if action == "status" then return M.list({ limit = 5 })
  elseif action == "pause" then l.paused = true
  elseif action == "resume" then l.paused = false l.failed = nil
  elseif action == "stop" then M.cancel({ all = true })
  elseif action == "cancel" then M.cancel({ task_id = params.task_id })
  elseif action == "clear" then
    for _, task in ipairs(l.queue) do record(task, "cancelled", "removed from queue") end
    l.queue = {}
  elseif action == "move" or action == "edit" then
    local index
    for i, task in ipairs(l.queue) do if task.id == params.task_id then index = i break end end
    if not index then error("only pending actions can be reordered or edited") end
    local task = l.queue[index]
    if action == "move" then
      local position = tonumber(params.position)
      if not position or position % 1 ~= 0 or position < 1 or position > #l.queue then
        error("position must be within the pending queue")
      end
      table.remove(l.queue, index)
      table.insert(l.queue, position, task)
    else
      local changed = checked_parameters(task, params.parameters)
      for key in pairs(job_view.parameters(task)) do task[key] = nil end
      for key, value in pairs(changed) do task[key] = value end
    end
  else error("action must be status, pause, resume, move, edit, cancel, clear or stop") end
  return M.list({ limit = 5 })
end

-- Serializable summary of a companion's active task for get_state.
function M.active_summary(name)
  local a = lane(name or companion.context()).active
  if not a then return nil end
  return { id = a.id, type = a.type, status = "running" }
end

function M.queue_length(name)
  return #lane(name or companion.context()).queue
end

local function prune_records()
  local t = storage.tasks
  for id, rec in pairs(t.records) do
    if game.tick - rec.finished_tick > RECORD_TTL_TICKS then
      t.records[id] = nil
    end
  end
  for rid, entry in pairs(t.request_ids or {}) do
    if game.tick - entry.tick > RECORD_TTL_TICKS then t.request_ids[rid] = nil end
  end
  for chain, tick in pairs(t.failed_chains or {}) do
    if game.tick - tick > RECORD_TTL_TICKS then
      t.failed_chains[chain] = nil
    end
  end
end

-- Defaults are attached by the human overlay, never to unattended agent lanes.
function M.follow_state(player)
  local l = lane(companion.context())
  if not l.follow then l.follow = { enabled=true, player=player, distance=2 } end
  if not l.follow.player then l.follow.player = player end
  return l.follow
end

function M.set_follow(params)
  if type(params.enabled) ~= "boolean" then error("enabled must be true or false") end
  if params.player ~= nil and type(params.player) ~= "string" then error("player must be a name") end
  local distance = tonumber(params.distance) or 2
  if distance < 0.5 or distance > 10 then error("following distance must be 0.5..10") end
  local l = lane(companion.context())
  l.follow = { enabled=params.enabled, player=params.player or (l.follow and l.follow.player), distance=distance }
  l.follow_retry = nil
  if l.follower or (l.active and l.active._craft_follow) then
    l.follower = nil
    if l.active then l.active._craft_follow = nil end
    local c = companion.get()
    if c then c.walking_state = { walking=false } end
  end
  if l.active and l.active.type == "follow_player" then finish(l.active, "cancelled", "follow preference changed") end
  for i = #l.queue, 1, -1 do
    if l.queue[i].type == "follow_player" then
      record(l.queue[i], "cancelled", "follow preference changed")
      table.remove(l.queue, i)
    end
  end
  return l.follow
end

function M.ghost_builder_state(player)
  local l = lane(companion.context())
  if not l.ghost_builder then l.ghost_builder = {enabled=false, player=player} end
  return l.ghost_builder
end

function M.set_ghost_builder(params)
  if type(params.enabled) ~= "boolean" then error("enabled must be true or false") end
  if type(params.player) ~= "string" then error("player must be a name") end
  local pref = M.ghost_builder_state(params.player)
  ghost_builder.stop(pref)
  pref.enabled, pref.player, pref.scan_at = params.enabled, params.player, nil
  return pref
end

-- Following owns movement only while idle or handcrafting; it never occupies the queue.
local function background_follow(name, l)
  local task, pref = l.active, l.follow
  local can_follow = (not task and #l.queue == 0 and not l.paused)
    or (task and (task.type == "craft" or task._waiting_for_crafts == true))
  if not can_follow or not pref or not pref.enabled then l.follower = nil return end
  local body = companion.get(name)
  local player = pref.player and game.get_player(pref.player)
  if not body or not player or not player.connected or player.force ~= body.force or player.surface ~= body.surface then
    l.follower = nil
    if body then body.walking_state = {walking=false} end
    return
  end
  local f = l.follower
  if not f or f.player ~= pref.player or f.distance ~= pref.distance then
    f = {id=0, player=pref.player, distance=pref.distance}
    l.follower = f
    follow.start(f)
  end
  local ok, result = pcall(follow.tick, f)
  if not ok or result then
    l.follower = nil
    body.walking_state = {walking=false}
  end
end

local function migrate_follow_jobs(l)
  if l.active and l.active.type == "follow_player" then
    local task = l.active
    l.follow = l.follow or {enabled=true,player=task.player,distance=task.distance or 2}
    finish(task, "done", "following is now an independent control")
  end
  for i = #l.queue, 1, -1 do
    local task = l.queue[i]
    if task.type == "follow_player" then
      l.follow = l.follow or {enabled=true,player=task.player,distance=task.distance or 2}
      record(task, "done", "following is now an independent control")
      table.remove(l.queue, i)
    end
  end
end

local function step_lane(name, l)
  local task = l.active
  if not task then
    if l.paused or #l.queue == 0 then return end
    task = table.remove(l.queue, 1)
    task.status = "running"
    task.started_tick = game.tick
    l.active = task
    local ok, err = pcall(runners[task.type].start, task)
    if not ok then
      finish(task, "failed", clean(err))
      return
    end
  end

  local ok, result = pcall(runners[task.type].tick, task)
  if not ok then
    finish(task, "failed", clean(result))
  elseif result then
    finish(task, result.status, result.detail)
  end
end

local function ready_after_death(name, l)
  local option = settings and settings.global and settings.global["factorio-mcp-auto-respawn"]
  if not (option and option.value) then l.respawn_at = nil return true end
  if companion.get(name) then l.respawn_at = nil return true end
  l.follower = nil
  ghost_builder.stop(l.ghost_builder)
  local rec = companion.record(name)
  if not rec then return true end
  if not l.respawn_at then
    if l.active and l.active.type ~= "follow_player" then
      companion.set_context(name)
      finish(l.active, "failed", "the companion character died")
    end
    local delay = prototypes.entity.character.respawn_time or 10
    l.respawn_at = game.tick + delay * 60
  end
  if game.tick < l.respawn_at then return false end
  companion.set_context(name)
  local ok = pcall(companion.spawn, {})
  if not ok then l.respawn_at = game.tick + 60 return false end
  l.respawn_at = nil
  if l.active and l.active.type == "follow_player" then
    follow.start(l.active)
  end
  return true
end

function M.on_tick()
  if game.tick % PRUNE_INTERVAL_TICKS == 0 then
    prune_records()
  end
  for name, l in pairs(storage.tasks.by_companion) do
    companion.set_context(name)
    migrate_follow_jobs(l)
    if ready_after_death(name, l) then
      local next_task = l.active or l.queue[1]
      if l.follower and ((not next_task and l.paused)
          or (next_task and next_task.type ~= "craft" and not next_task._waiting_for_crafts)) then
        local c = companion.get(name)
        if c then c.walking_state = {walking=false} end
        l.follower = nil
      end
      if l.active or #l.queue > 0 or l.paused then ghost_builder.stop(l.ghost_builder) end
      if l.active or #l.queue > 0 then
        companion.set_context(name)
        step_lane(name, l)
      end
      local building = not l.active and #l.queue == 0 and not l.paused and ghost_builder.tick(l.ghost_builder)
      if building then l.follower=nil else background_follow(name,l) end
    end
  end
  auto_shoot.on_tick()
  companion.set_context(nil)
end

return M
