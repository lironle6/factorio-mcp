-- Independent combat overlay: movement jobs keep ownership of walking.
local companion = require("scripts.companion")
local attack = require("scripts.actions.attack")
local M = {}

function M.set(params)
  if type(params.enabled) ~= "boolean" then error("enabled must be true or false") end
  if params.player ~= nil and type(params.player) ~= "string" then error("player must be a name") end
  local radius = tonumber(params.radius) or 32
  if radius < 1 or radius > 128 then error("radius must be between 1 and 128") end
  local name = companion.context()
  storage.auto_shoot = storage.auto_shoot or {}
  local option = { enabled = params.enabled, player = params.player, radius = radius }
  storage.auto_shoot[name] = option
  storage.tasks.by_companion[name] = storage.tasks.by_companion[name] or { queue = {} }
  local c = companion.get()
  if not option.enabled and c then attack.stop(c) end
  return option
end

function M.on_tick()
  for name, option in pairs(storage.auto_shoot or {}) do
    if option.enabled then
      companion.set_context(name)
      local c = companion.get()
      if c then
        local p = attack.player(c, option.player)
        local target = p and attack.target(c, p.position, option.radius, p.position) or nil
        attack.fire(c, target)
      end
    end
  end
  companion.set_context(nil)
end

return M
