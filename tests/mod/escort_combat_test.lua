local here = (arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../mod/factorio-mcp/?.lua;" .. package.path
local failures = 0
local function check(ok, label)
  if ok then print("ok " .. label) else failures = failures + 1 print("FAIL " .. label) end
end
local ammo = 10
local enemies = {}
local surface = { find_entities_filtered = function() return enemies end }
local c = { valid = true, position = { x = 0, y = 0 }, surface = surface, force = {}, health = 250,
  max_health = 250, prototype = { tool_attack_distance = 1.5 }, walking_state = { walking = false } }
local p = { connected = true, character = { valid = true }, position = { x = 3, y = 0 }, surface = surface }
_G.storage = { tasks = { by_companion = {} } }
_G.game = { tick = 1, connected_players = { p }, forces = { enemy = {} }, get_player = function() return p end }
_G.defines = { shooting = { not_shooting = 0, shooting_enemies = 1 } }
_G.prototypes = { item = { pistol = { attack_parameters = { range = 15 } } } }
_G.settings = { global = { ["factorio-mcp-shoot-while-walking"] = { value = false } } }
package.loaded["scripts.equipment"] = {
  current_gun = function() return "pistol", 1 end,
  slot_ammo = function() return ammo > 0 and "firearm-magazine" or nil, ammo end,
}
package.loaded["scripts.vision"] = { filter_visible = function(list)
  local out = {} for _, e in ipairs(list) do if not e.hidden then out[#out+1] = e end end return out
end }
package.loaded["scripts.companion"] = { context = function() return "escort" end, set_context = function() end, get = function() return c end, require_companion = function() return c end }
local last_goal
package.loaded["scripts.actions.walk"] = {
  direction_toward = function() return 2 end,
  begin = function(state, _, goal, distance) state.goal = goal last_goal = distance end,
  step = function() c.walking_state = { walking = true } end,
}
local attack = require("scripts.actions.attack")
local follow = require("scripts.actions.follow")
local auto = require("scripts.auto_shoot")
local fight = require("scripts.actions.fight")
local function enemy(x, hidden) return { valid = true, position = { x = x, y = 0 }, hidden = hidden } end
local near_me, near_player, hidden = enemy(-1), enemy(4), enemy(3.1, true)
enemies = { near_me, hidden, near_player }
check(attack.target(c, p.position, 32, p.position) == near_player, "target nearest player, excluding hidden enemies")
local task = { id = 1, player = "Aba", combat = true }
follow.start(task)
check(task.distance == 0.5, "follow defaults to close collision-safe distance")
follow.tick(task) auto.on_tick()
check(c.walking_state.walking and c.shooting_state.state == 0, "toggle off: walk without firing")
settings.global["factorio-mcp-shoot-while-walking"].value = true
follow.tick(task) auto.on_tick()
check(c.walking_state.walking and c.shooting_state.state == 1 and c.shooting_state.position.x == 4,
  "toggle on: follow movement and shooting together, aimed nearest player")
p.position.x = 0.5
settings.global["factorio-mcp-shoot-while-walking"].value = false
follow.tick(task) auto.on_tick()
check(not c.walking_state.walking and c.shooting_state.state == 1, "toggle off still shoots when stationary")
auto.set({ enabled = false })
local plain = { id = 2 }
follow.start(plain) follow.tick(plain)
check(c.shooting_state.state == 0, "disabling combat leaves following operational")
auto.set({ enabled = true, player = "Aba" })
ammo = 0
check(attack.range(c) == 1.5, "ammo exhaustion selects normal melee reach")
enemies = { enemy(1) }
follow.tick(task) auto.on_tick()
check(c.shooting_state.state == 1, "stationary melee uses engine attack state")
local movement_before = c.walking_state
local task_before = task._follow
auto.set({ enabled = false })
check(c.walking_state == movement_before and task._follow == task_before, "disabling combat does not replace or reset movement")
auto.set({ enabled = true, player = "Aba" })
auto.on_tick()
check(c.shooting_state.state == 1, "combat works without a follow tick")
enemies = {}
follow.tick(task) auto.on_tick()
check(c.shooting_state.state == 0, "no targets clears stale shooting state")
local ft = { id = 3 }
fight.start(ft)
check(ft._fight.range == 1.5, "fight starts successfully without ammunition")
enemies = { enemy(3) }
fight.tick(ft)
check(last_goal == 1.3, "melee approaches to melee range instead of gun range")
ammo = 10
fight.tick(ft)
check(not c.walking_state.walking and c.shooting_state.state == 1, "fight automatically resumes gunfire when ammunition returns")
os.exit(failures == 0 and 0 or 1)
