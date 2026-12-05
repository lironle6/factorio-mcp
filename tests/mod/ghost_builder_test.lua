local here=(arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path=here.."/../../mod/factorio-mcp/?.lua;"..package.path
local failures=0
local function check(ok,text)
  if ok then print("ok "..text) else failures=failures+1 print("FAIL "..text) end
end
local quality={name="rare"}
local force={}
local surface={}
local source,inventory={},{}
local function stack(n,health)
  local s={valid_for_read=n>0,name="assembling-machine-1",quality=quality,count=n,health=health or 1}
  s.transfer_stack=function(other,amount)
    local n=math.min(amount,other.count)
    if s.count==0 then s.health=other.health s.quality=other.quality end
    s.count=s.count+n s.valid_for_read=s.count>0
    other.count=other.count-n other.valid_for_read=other.count>0
  end
  return s
end
local body={force=force,surface=surface,position={x=0,y=0},reach_distance=2,build_distance=3,
  get_main_inventory=function() return inventory end}
local player={valid=true,connected=true,name="Aba",character={valid=true},force=force,surface=surface,
  position={x=0,y=0},get_main_inventory=function() return source end}
local ghost,revives,built,raised,blocked,known,loose
local range_calls=0
package.loaded["scripts.companion"]={get=function() return body end,require_companion=function() return body end}
package.loaded["scripts.vision"]={filter_known=function(g) return known and g or {} end}
package.loaded["scripts.placement"]={footprint=function() return {} end}
package.loaded["scripts.actions.approach"]={ensure=function(task,c,pos,reach)
  range_calls=range_calls+1
  if (pos.x-c.position.x)^2+(pos.y-c.position.y)^2 <= reach^2 then return "ok" end
  c.walking_state={walking=true} return nil
end,step_aside=function() return "ok" end}
_G.game={tick=1,get_player=function() return player end}
_G.defines={build_check_type={manual=1}}
_G.prototypes={item={["assembling-machine-1"]={type="item"}},quality={rare={}}}
_G.script={raise_script_revive=function(p) raised=p end}
surface.find_entities_filtered=function(p)
  if p.type=="item-entity" then return loose and {{}} or {} end
  return ghost.valid and {ghost} or {}
end
surface.can_place_entity=function(p)
  check(p.build_check_type==1 and p.quality=="rare","placement uses manual checks and exact ghost quality")
  return not blocked
end
local builder=require("scripts.ghost_builder")
local function reset(own,other)
  inventory={stack(own,.5)} source={stack(other,.6)}
  ghost={valid=true,force=force,surface=surface,position={x=1,y=0},direction=0,quality=quality,
    ghost_name="assembling-machine-1",ghost_prototype={items_to_place_this={{name="assembling-machine-1",count=1}}},
    bounding_box={},tags={name="blueprint-settings"}}
  revives=0 built=nil raised=nil blocked=false known=true loose=false
  body.position={x=0,y=0} player.position={x=0,y=0} player.connected=true
  ghost.revive=function()
    revives=revives+1 ghost.valid=false
    built={name="assembling-machine-1",health=300,max_health=300,recipe="blueprint-recipe"}
    return {},built
  end
  game.tick=game.tick+1000
  return {enabled=true,player="Aba"}
end
local pref=reset(2,5)
builder.tick(pref)
check(revives==1 and inventory[1].count==1 and source[1].count==5,"build consumes exactly one owned item without taking from Aba")
check(built.health==150 and built.recipe=="blueprint-recipe" and raised.tags==ghost.tags,"revival preserves settings, quality and item damage")
pref=reset(0,5)
builder.tick(pref)
check(revives==0 and source[1].count==4 and inventory[1].count==1,"collects exactly one missing building item")
builder.tick(pref)
check(revives==1 and inventory[1].count==0 and source[1].count==4 and built.health==180,"collected item builds without duplicating or repairing it")
pref=reset(0,5) player.position={x=10,y=0}
builder.tick(pref)
check(source[1].count==5 and revives==0 and body.walking_state.walking,"distant player inventory is untouched while approaching")
player.position={x=20,y=0} builder.tick(pref)
check(source[1].count==5,"handoff rechecks a moving player")
builder.stop(pref)
check(not pref.work and not body.walking_state.walking,"interrupting ghost work stops movement")
pref=reset(0,0) builder.tick(pref)
check(revives==0 and not pref.work and source[1].count==0,"unavailable materials are skipped without crafting")
pref=reset(1,0) ghost.position={x=8,y=0} builder.tick(pref)
check(revives==0 and inventory[1].count==1,"building requires normal reach")
pref=reset(1,0) blocked=true builder.tick(pref)
check(revives==0 and inventory[1].count==1,"blocked ghosts never consume an item")
pref=reset(1,0) known=false builder.tick(pref)
check(revives==0 and inventory[1].count==1,"unexplored ghosts are ignored")
pref=reset(1,0) player.connected=false builder.tick(pref)
check(revives==0,"offline owner suspends automatic construction")
pref=reset(1,0) loose=true builder.tick(pref)
check(revives==0,"loose items are not destroyed by script revival")
pref=reset(1,0) pref.enabled=false builder.tick(pref)
check(revives==0,"disabled builder does nothing")
pref=reset(1,0) ghost.position={x=40,y=0}
-- The engine radius filter is normally responsible for this; selected work is also rechecked.
pref.work={id=0,ghost=ghost,item="assembling-machine-1",quality="rare",count=1}
builder.tick(pref)
check(revives==0 and not pref.work,"moving away from the player cancels distant work")
os.exit(failures==0 and 0 or 1)
