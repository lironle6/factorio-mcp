local here=(arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path=here.."/../../mod/factorio-mcp/?.lua;"..package.path
local failures=0
local function check(ok,text)
  if ok then print("ok "..text) else failures=failures+1 print("FAIL "..text) end
end
local context="companion"
local force, surface = {}, {}
local body={force=force,surface=surface,walking_state={},crafting_queue={}}
local player={name="Aba",force=force,surface=surface,connected=true}
package.loaded["scripts.companion"]={DEFAULT="companion",context=function() return context end,
  set_context=function(n) context=n end,get=function() return body end,require_companion=function() return body end}
package.loaded["scripts.events"]={push=function() end}
package.loaded["scripts.auto_shoot"]={on_tick=function() end}
local starts, ticks=0,0
local follow={start=function(t) starts=starts+1 t._follow={} end,
  tick=function() ticks=ticks+1 body.walking_state={walking=true} end}
local runner={start=function() end,tick=function(t) if t.complete then return {status="done",detail="done"} end end}
runner.place,runner.rotate,runner.set_recipe,runner.insert,runner.extract=runner,runner,runner,runner,runner
for _,n in ipairs({"walk","mine","build","craft","transfer","refuel","drive","build_plan","deconstruct","fight","defend","build_blueprint","wait_until","say","pickup"}) do
  package.loaded["scripts.actions."..n]=runner
end
package.loaded["scripts.actions.follow"]=follow
package.loaded["scripts.handoff"]=runner
package.loaded["scripts.belts"]={measure=runner}
_G.storage={tasks={next_id=1,by_companion={},records={},failed_chains={}}}
_G.game={tick=1,get_player=function() return player end}
_G.defines={shooting={not_shooting=0}}
local ghost_busy,ghost_ticks=false,0
package.loaded["scripts.ghost_builder"]={tick=function(pref)
  if not pref or not pref.enabled then return false end
  ghost_ticks=ghost_ticks+1
  if ghost_busy then pref.work={} body.walking_state={walking=true} return true end
  return false
end,stop=function(pref)
  if pref and pref.work then pref.work=nil body.walking_state={walking=false} end
end}
local tasks=require("scripts.tasks")
local function tick() game.tick=game.tick+1 tasks.on_tick() context="companion" end
local pref=tasks.follow_state("Aba")
check(pref.enabled and pref.distance==2,"human companion defaults to following at two tiles")
tick()
local lane=storage.tasks.by_companion.companion
check(not lane.active and lane.follower and body.walking_state.walking,"idle follow starts without Python")
local craft=tasks.enqueue({task={type="craft",recipe="automation-science-pack",count=20}}).task_id
local insert=tasks.enqueue({task={type="insert",target={x=1,y=2},items={["automation-science-pack"]=20}}}).task_id
check(not lane.active and #lane.queue==2,"new missions interrupt idle following without replacing each other")
tick()
check(lane.active.id==craft and lane.follower and body.walking_state.walking,"crafting and following run on the same tick")
local active=lane.active
local before=ticks
tasks.set_follow({enabled=false,player="Aba",distance=2})
tick()
check(lane.active==active and #lane.queue==1 and ticks==before and not body.walking_state.walking,
  "follow off stops only movement, preserving crafting and lab delivery")
tasks.set_follow({enabled=true,player="Aba",distance=2})
tick()
check(lane.active==active and ticks>before,"follow on resumes movement during the same craft")
active.complete=true tick() tick()
check(lane.active.id==insert and not lane.follower,"lab delivery owns movement after crafting")
lane.active.complete=true tick() tick()
check(not lane.active and lane.follower,"following resumes automatically after delivery")
tasks.cancel({all=true}) tick()
check(not lane.active and not lane.follower and not lane.follow.enabled,"explicit stop stays stopped instead of silently following again")
tasks.set_follow({enabled=true,player="Aba",distance=2})
tasks.control({action="pause"}) tick()
check(not lane.active and not lane.follower,"paused queue suppresses automatic follow")
tasks.control({action="resume"}) tick()
check(not lane.active and lane.follower,"resume restores default follow")
-- Build plans may follow only during their engine crafting phase.
local build=tasks.enqueue({task={type="build_plan",steps={{}},_waiting_for_crafts=true}}).task_id
tick()
check(lane.active.id==build and lane.follower,"building follows while its materials are handcrafting")
lane.active._waiting_for_crafts=false
tick()
check(not lane.follower,"building regains movement when placement begins")
lane.active.complete=true tick() tick()
player.connected=false
lane.active=nil tick()
check(not lane.active and not lane.follower,"offline player does not cause an endless stream of failed follow jobs")
player.connected=true
tasks.set_ghost_builder({enabled=true,player="Aba"})
ghost_busy=true
before=ticks tick()
check(lane.ghost_builder.enabled and not lane.follower and ticks==before,"ghost builder owns idle movement before follow")
local prior_ghost_ticks=ghost_ticks
local explicit=tasks.enqueue({task={type="insert",target={x=1,y=2},items={coal=1}}}).task_id
tick()
check(lane.active.id==explicit and not lane.ghost_builder.work and ghost_ticks==prior_ghost_ticks,
  "assigned work interrupts the builder before it takes or builds anything")
lane.active.complete=true tick() tick()
check(lane.ghost_builder.work and not lane.follower,"ghost building resumes after assigned work")
tasks.control({action="pause"}) tick()
check(not lane.ghost_builder.work and ghost_ticks>prior_ghost_ticks,"pause stops ghost movement")
prior_ghost_ticks=ghost_ticks tick()
check(ghost_ticks==prior_ghost_ticks,"paused builder cannot collect or build")
tasks.control({action="resume"}) tick()
tasks.cancel({all=true}) tick()
check(not lane.ghost_builder.enabled and not lane.ghost_builder.work,"stop disables automatic ghost construction")
tasks.set_follow({enabled=true,player="Aba",distance=2})
tasks.set_ghost_builder({enabled=true,player="Aba"})
ghost_busy=false tick()
check(lane.follower~=nil,"following resumes when no ghost is buildable")
os.exit(failures==0 and 0 or 1)
