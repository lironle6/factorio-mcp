-- Factorio 2.1.24 regressions: removed LuaObject members must throw, as in-game.
local here = (arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../mod/factorio-mcp/?.lua;" .. package.path
local function api(fields)
  return setmetatable(fields, { __index = function(_, key)
    if key == "category" or key == "fuel_category" or key == "fluidbox"
      or key == "neighbours" or key == "owner" then
      error("removed Factorio 2.0 API member: " .. key)
    end
  end })
end
local c = { position = { x = 0, y = 0 }, force = { recipes = {} }, reach_distance = 10 }
package.loaded["scripts.companion"] = {
  get = function() return c end, require_companion = function() return c end,
}
package.loaded["scripts.vision"] = {
  require_known = function() end,
  filter_known = function(es) return es end,
  is_known = function() return true end,
}
package.loaded["scripts.actions.approach"] = { ensure = function() return "ok" end }
package.loaded["scripts.events"] = { push = function() end }
package.loaded["scripts.chat"] = { say = function() end }
_G.game = { tick = 0 }
_G.defines = { inventory = { fuel = 1, chest = 2, crafter_input = 3, crafter_output = 4 },
  entity_status = {}, riding = { acceleration = {}, direction = {} } }

local recipe = api { name = "widget", categories = { "smelting", "crafting" },
  energy = 0.5, ingredients = {}, products = {}, enabled = true }
c.force.recipes.widget = recipe
local fuel = api { name = "fuel", stack_size = 50, fuel_value = 8000000,
  fuel_categories = { "other", "chemical" } }
_G.prototypes = { item = { fuel = fuel }, entity = { pipe = {} },
  recipe = { widget = recipe }, fluid = {} }
local spatial = require("scripts.spatial")
local described = spatial.describe_prototype { names = { "widget", "fuel", "missing" } }
assert(described.widget.recipe.category == "smelting, crafting")
assert(#described.widget.recipe.categories == 2 and described.widget.recipe.enabled)
assert(described.fuel.item.fuel_category == "other/chemical")
assert(described.fuel.item.fuel_value_mj == 8 and described.missing.unknown)

local items = require("scripts.items")
assert(items.fuel_accepted(fuel, { chemical = true }))
assert(not items.fuel_accepted(fuel, { nuclear = true }))
assert(not items.fuel_accepted(api {}, { chemical = true }))

-- A secondary matching category is enough for handcrafting diagnostics.
c.prototype = { crafting_categories = { crafting = true } }
c.get_item_count = function() return 20 end
c.get_main_inventory = function() return { get_contents = function() return { { name = "fuel", count = 20 } } end } end
c.get_craftable_count = function() return 0 end
c.begin_crafting = function() return 0 end
local craft = require("scripts.actions.craft")
local ok, err = pcall(craft.start, { recipe = "widget" })
assert(not ok and tostring(err):find("not enough ingredients for its intermediates", 1, true))
recipe.categories = { "smelting", "chemistry" }
ok, err = pcall(craft.start, { recipe = "widget" })
assert(not ok and tostring(err):find("category smelting, chemistry", 1, true))

local inserted, removed = 0, 0
c.remove_item = function(stack) removed = removed + stack.count end
local inv = { get_item_count = function() return 0 end,
  insert = function(stack) inserted = inserted + stack.count; return stack.count end }
local burner = { inventory = inv, fuel_categories = { chemical = true } }
local target = api { valid = true, name = "boiler", type = "boiler", position = { x = 0, y = 0 }, burner = burner }
local refuel = require("scripts.actions.refuel")
local task = {}
refuel.start(task)
task._rf.target = target
refuel.tick(task)
assert(inserted == 10 and removed == 10 and task._rf.topped_up == 1)
local car = api { valid = true, position = { x = 0, y = 0 }, burner = burner }
car.set_driver = function(driver) driver.vehicle = car end
task = { _drv = { phase = "board", car = car } }
assert(require("scripts.actions.drive").tick(task) == nil)
assert(task._drv.phase == "drive" and inserted == 20 and removed == 20)

-- Inspect dry storages, populated storages, connected pipes and crafter slots.
local connection = { connection_type = "normal", flow_direction = "input-output",
  position = { x = 0, y = 0 }, target_position = { x = 1, y = 0 }, target = api { name = "pipe" } }
target.fluids_count = 1
target.unit_number = 1
target.get_fluid_contents = function() return {} end
target.get_fluid = function(i) assert(i == 1); return nil end
target.get_fluid_box_pipe_connections = function(i) assert(i == 1); return { connection } end
target.get_inventory = function(i)
  if i == defines.inventory.crafter_input then
    return { is_empty = function() return false end,
      get_contents = function() return { { name = "iron-plate", count = 7 } } end }
  end
end
game.get_entity_by_unit_number = function() return target end
local inspect = require("scripts.inspect")
local result = inspect.inspect { unit_number = 1 }
assert(result.no_fluids and result.fluid_connections[1].connected_to == "pipe")
assert(result.inventories.input["iron-plate"] == 7)
target.get_fluid = function() return { name = "water", amount = 12 } end
result = inspect.inspect { unit_number = 1 }
assert(result.fluids.water == 12 and not result.no_fluids)

-- Real routing scan must still reserve foreign connection target tiles.
c.surface = { find_entities_filtered = function(filter)
  if not filter.type then return { target } end
  return {}
end }
local scan = require("scripts.route.scan")
local grid = scan.build({ surface = c.surface, force = c.force, fluid = true }, -2, -2, 4, 4)
assert(grid.fluid_src[grid.idx(1, 0)][1] == grid.idx(0, 0))

-- Resolve an unconnected fluid port through the public routing API. Stop at
-- the scan boundary to inspect the resolved coordinates without pathfinding.
connection.target = nil
package.loaded["scripts.route.scan"] = { build = function(_, x1, y1)
  assert(x1 == -1 and y1 == -2)
  error("resolved fluid port")
end }
local route = require("scripts.route.api")
ok, err = pcall(route.route, { from = { x = 0, y = 0, port = "fluid" },
  to = { x = 3, y = 0 }, margin = 2, allow_underground = false }, "pipe")
assert(not ok and tostring(err):find("resolved fluid port", 1, true))
print("Factorio 2.1 API regressions passed")
