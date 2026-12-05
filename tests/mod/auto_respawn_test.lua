local here = (arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../mod/factorio-mcp/?.lua;" .. package.path
local failures = 0
local function check(ok, text)
  if ok then print("ok " .. text) else failures = failures + 1 print("FAIL " .. text) end
end
local alive, context, spawns, resets, steps = false, nil, 0, 0, 0
local force, surface = {}, {}
local body = { force=force, surface=surface, walking_state = {}, shooting_state = {} }
local player = {name="Aba",force=force,surface=surface,connected=true}
package.loaded["scripts.companion"] = {
  get = function() return alive and body or nil end,
  record = function() return {} end,
  context = function() return context end,
  set_context = function(name) context = name end,
  spawn = function() check(context == "escort", "respawn uses the correct companion context") alive = true spawns = spawns + 1 end,
}
package.loaded["scripts.events"] = { push = function() end }
package.loaded["scripts.belts"] = { measure = {} }
local runner = { start = function() end, tick = function() steps = steps + 1 end }
runner.place, runner.rotate, runner.set_recipe = runner, runner, runner
runner.insert, runner.extract = runner, runner
for _, name in ipairs({ "walk", "mine", "build", "craft", "transfer", "refuel", "drive",
  "build_plan", "deconstruct", "fight", "defend", "build_blueprint", "wait_until", "say", "pickup" }) do
  package.loaded["scripts.actions." .. name] = runner
end
package.loaded["scripts.actions.follow"] = {
  start = function() resets = resets + 1 end,
  tick = function() steps = steps + 1 end,
}
_G.settings = { global = { ["factorio-mcp-auto-respawn"] = { value = true } } }
_G.prototypes = { entity = { character = { respawn_time = 10 } } }
_G.defines = { shooting = { not_shooting = 0 } }
_G.game = { tick = 1, get_player=function() return player end }
local active = { id = 1, companion="escort", type = "follow_player", player = "Aba", combat = true, distance = 0.5 }
local lane = { active = active, queue = {} }
_G.storage = { tasks = { by_companion = { escort = lane }, records = {}, failed_chains = {} } }
local tasks = require("scripts.tasks")
tasks.on_tick()
check(lane.respawn_at == 601 and spawns == 0 and steps == 0, "dead follower waits normal ten-second respawn delay")
game.tick = 600 tasks.on_tick()
check(spawns == 0 and not lane.active and lane.follow.enabled, "old follow job migrates to a preference while waiting, no early respawn")
game.tick = 601 tasks.on_tick()
check(spawns == 1 and resets == 1 and steps == 1, "normal respawn resets follow path and resumes it")
check(lane.follow.player == "Aba" and lane.follow.distance == 0.5, "follow preferences survive migration and death")
alive = false game.tick = 700
settings.global["factorio-mcp-auto-respawn"].value = false
lane.active = nil tasks.on_tick()
check(spawns == 1 and lane.respawn_at == nil, "toggle off prevents respawn")
settings.global["factorio-mcp-auto-respawn"].value = true
tasks.on_tick()
check(lane.respawn_at == 1300, "toggle on schedules a normal delayed respawn")
settings.global["factorio-mcp-auto-respawn"].value = false
game.tick = 1300 tasks.on_tick()
check(spawns == 1 and lane.respawn_at == nil, "disabling while waiting cancels automatic respawn")
check(context == nil, "tick restores companion context")
os.exit(failures == 0 and 0 or 1)
