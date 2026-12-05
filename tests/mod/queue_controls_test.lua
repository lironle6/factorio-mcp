local here = (arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../mod/factorio-mcp/?.lua;" .. package.path
local failures = 0
local function check(ok, label)
  if ok then print("ok " .. label) else failures=failures+1 print("FAIL " .. label) end
end
local context = "agent"
local body = { walking_state={}, shooting_state={}, crafting_queue={} }
package.loaded["scripts.companion"] = {
  DEFAULT="agent", context=function() return context or "agent" end, set_context=function(n) context=n end,
  get=function() return body end, require_companion=function() return body end,
}
package.loaded["scripts.events"] = { push=function() end }
package.loaded["scripts.auto_shoot"] = { on_tick=function() end }
local runner = { start=function() end, tick=function(task)
  task.ticks = (task.ticks or 0)+1
  if task.ticks >= 2 then return {status="done", detail="done"} end
end }
runner.place, runner.rotate, runner.set_recipe, runner.insert, runner.extract = runner, runner, runner, runner, runner
for _, name in ipairs({"walk", "follow", "mine", "build", "craft", "transfer", "refuel", "drive",
  "build_plan", "deconstruct", "fight", "defend", "build_blueprint", "wait_until", "say", "pickup"}) do
  package.loaded["scripts.actions."..name] = runner
end
package.loaded["scripts.handoff"] = runner
package.loaded["scripts.belts"] = { measure=runner }
_G.game = { tick=1 }
_G.defines = { shooting={ not_shooting=0 } }
_G.storage = { tasks={next_id=1, by_companion={}, records={}, failed_chains={}} }
local tasks = require("scripts.tasks")
local a=tasks.enqueue({task={type="mine", resource="coal", count=50}, chain="chain"}).task_id
local b=tasks.enqueue({task={type="craft", recipe="stone-furnace", count=10}}).task_id
local c=tasks.enqueue({task={type="mine", resource="stone", count=50}}).task_id
check(#tasks.list({}).queued==3, "jobs are stored in Lua without a Python polling loop")
tasks.control({action="move", task_id=c, position=1})
check(tasks.list({}).queued[1].id==c, "pending job can be moved to the front")
tasks.control({action="edit", task_id=c, parameters={resource="stone", count=25}})
local lane=storage.tasks.by_companion.agent
check(lane.queue[1].count==25 and lane.queue[1].id==c, "edit preserves identity and changes parameters")
local ok=pcall(tasks.control, {action="edit", task_id=a, parameters={resource="coal", count=10, chain="fake"}})
check(not ok and lane.queue[2].count==50 and lane.queue[2].chain=="chain", "rejected edits are atomic and cannot replace chain metadata")
ok=pcall(tasks.control, {action="edit", task_id=a, parameters={count=10}})
check(not ok and lane.queue[2].resource=="coal", "required parameters cannot be removed")
tasks.on_tick()
check(lane.active.id==c, "first action starts automatically")
local view=tasks.list({}).active
check(view.label=="Mine stone" and view.total==25 and view.completed==0, "queue reports useful label and mining counts")
lane.active._mine={ops=12}
check(tasks.list({}).active.progress==12/25, "progress comes from actual mining operations")
ok=pcall(tasks.control, {action="edit", task_id=c, parameters={resource="stone", count=1}})
check(not ok, "running jobs cannot be edited")
tasks.control({action="pause"})
tasks.on_tick()
check(not lane.active and tasks.list({}).paused, "pause lets the active action finish")
tasks.on_tick()
check(not lane.active and #lane.queue==2, "paused queue does not start another action")
tasks.control({action="resume"})
tasks.on_tick()
check(lane.active.id==a, "resume starts the next action without Python intervention")
tasks.control({action="cancel", task_id=b})
check(#lane.queue==0 and storage.tasks.records[b].status=="cancelled", "cancel removes one pending action")
tasks.control({action="stop"})
check(not lane.active and storage.tasks.records[a].status=="cancelled", "stop cancels the running action")
local other=tasks.enqueue({task={type="mine", resource="coal", count=1}}).task_id
context="other"
ok=pcall(tasks.control, {action="move", task_id=other, position=1})
check(not ok, "queue controls cannot reorder another character's job")
os.exit(failures==0 and 0 or 1)
