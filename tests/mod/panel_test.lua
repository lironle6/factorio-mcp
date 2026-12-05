local here=(arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path=here.."/../../mod/factorio-mcp/?.lua;"..package.path
local failures=0
local function check(ok,text)
  if ok then print("ok "..text) else failures=failures+1 print("FAIL "..text) end
end
local function element(spec,parent)
  local el={name=spec.name,caption=spec.caption,tags=spec.tags or {},state=spec.state,tooltip=spec.tooltip,sprite=spec.sprite,number=spec.number,
    _style={name=spec.style},children={},valid=true,visible=true}
  setmetatable(el,{__index=function(t,k) if k=="style" then return t._style end end,
    __newindex=function(t,k,v) if k=="style" then t._style={name=v} else rawset(t,k,v) end end})
  function el.add(child)
    local c=element(child,el) el.children[#el.children+1]=c
    if c.name then el[c.name]=c end
    return c
  end
  function el.clear()
    for _,c in ipairs(el.children) do c.valid=false if c.name then el[c.name]=nil end end
    el.children={}
  end
  function el.destroy()
    el.valid=false
    if parent then
      if el.name then parent[el.name]=nil end
      for i,c in ipairs(parent.children) do if c==el then table.remove(parent.children,i) break end end
    end
  end
  return el
end
local connected=true
local force={}
local player={index=1,name="Aba",force=force,display_scale=1,display_resolution={width=1920,height=1080},
  gui={top=element({}),left=element({}),screen=element({})},print=function() end}
local body={force=force,get_main_inventory=function() return {} end}
_G.storage={auto_shoot={companion={enabled=false,radius=48}}}
_G.game={tick=1,forces={player=force},connected_players={player},get_player=function() return player end}
_G.helpers={table_to_json=function() return "inventory" end}
local context="agent"
package.loaded["scripts.companion"]={is_connected=function() return connected end,get=function() return body end,record=function() return {} end,
  context=function() return context end,set_context=function(n) context=n end,names=function() return {"companion"} end}
package.loaded["scripts.items"]={inventory_map=function() return {wood=50} end,parse=function(k) return k,"normal" end}
package.loaded["scripts.equipment"]={slots=function() return {
  gun={{name="pistol",count=1},{count=0},{count=0}},
  ammo={{name="firearm-magazine",count=4},{count=0},{count=0}},
  armor={{name="light-armor",count=1}}} end}
local snapshot={active={id=1,type="craft",label="Craft automation-science-pack",status="running",
  parameters={recipe="automation-science-pack",count=50},progress=.5,progress_text="25/50"},queued={},recent={},paused=false}
for i=2,7 do snapshot.queued[#snapshot.queued+1]={id=i,type="craft",label="Craft furnace "..i,
  status="queued",parameters={recipe="stone-furnace",count=i}} end
local pref={enabled=true,player="Aba",distance=2}
local follows,shots={},{}
local builder={enabled=false,player="Aba"}
package.loaded["scripts.tasks"]={ghost_builder_state=function() assert(context=="companion","builder state must use the companion lane") return builder end,
  set_ghost_builder=function(p) builder=p end,list=function() return snapshot end,follow_state=function() return pref end,
  set_follow=function(p) follows[#follows+1]=p pref=p end}
package.loaded["scripts.auto_shoot"]={set=function(p) shots[#shots+1]=p storage.auto_shoot.companion=p end}
local panel=require("scripts.panel")
local function find(root,predicate)
  if predicate(root) then return root end
  for _,c in ipairs(root.children) do local result=find(c,predicate) if result then return result end end
end
panel.update() panel.update()
local frame=player.gui.screen.factorio_mcp_panel
check(frame and #player.gui.screen.children==2 and #player.gui.top.children==0,"overlay appears automatically without a menu button or duplicates")
check(frame.style.name=="invisible_frame","outer panel is fully transparent")
check(#frame.switches.children==3,"all three toggles share one row")
check(frame.viewport.style.name=="naked_scroll_pane","resizable body has no background frame")
check(frame.bar.children[1].drag_target==frame and frame.bar.children[2].drag_target==frame,"header drags the entire overlay")
check(frame.bar.connection.tooltip=="Controller connected" and frame.bar.connection.style.font_color[2]==0.9,"connected controller has a green dot")
connected=false panel.update()
check(frame.bar.connection.tooltip:find("disconnected") and frame.bar.connection.style.font_color[1]==1,"disconnected controller has a red dot")
connected=true panel.update()
check(not frame.switches.ghost_builder.state,"ghost building defaults off")
frame.switches.ghost_builder.state=true
panel.on_gui_checked_state_changed({element=frame.switches.ghost_builder,player_index=1})
check(builder.enabled and builder.player=="Aba","ghost builder toggle authorizes collection from the toggling player")
check(not frame.viewport.content.gear.visible,"inventory starts collapsed while the queue is visible")
check(frame.viewport.content.queue.children[1].card.style.name=="factorio_mcp_mission_working","active mission rectangle is green")
check(frame.viewport.content.queue.children[1].card.description.caption=="Craft 50 red science","mission description is short and readable")
check(frame.viewport.content.queue.children[1].card.detail.caption=="25/50","progress is visible without repeated status words")
check(#frame.viewport.content.queue.children==5 and frame.viewport.content.queue.children[2].card.detail.visible==false,"first five missions fit compact cards without queued labels")
check(frame.switches.follow.state and not frame.switches.shoot.state,"toggles reflect independent real settings")
panel.toggle({player_index=1})
check(frame.viewport.content.gear.visible and find(frame.viewport.content.gear,function(e) return e.tooltip=="wood x50" end),"gear toggle shows inventory inside the overlay")
check(frame.viewport.content.equipment.children[1].sprite=="item/pistol" and frame.viewport.content.equipment.children[1].number==1
  and frame.viewport.content.equipment.children[5].sprite=="item/firearm-magazine" and frame.viewport.content.equipment.children[5].number==4,
  "equipment uses native item icons and real stack counts")
check(frame.viewport.content.equipment.children[2].sprite=="utility/empty_gun_slot" and frame.viewport.content.equipment.children[4].sprite=="item/light-armor",
  "native gun, ammo and armor slots remain visible outside inventory")
local craft=snapshot.active
frame.switches.follow.state=false
panel.on_gui_checked_state_changed({player_index=1,element=frame.switches.follow})
check(not follows[1].enabled and follows[1].distance==2 and snapshot.active==craft,"follow switch leaves the current mission intact")
frame.switches.shoot.state=true
panel.on_gui_checked_state_changed({player_index=1,element=frame.switches.shoot})
check(shots[1].enabled and shots[1].player=="Aba" and shots[1].radius==48 and #follows==1,"shoot switch preserves follow and combat radius")
player.force={}
frame.switches.follow.state=true
panel.on_gui_checked_state_changed({player_index=1,element=frame.switches.follow})
check(#follows==1,"another team cannot change companion behavior")
player.force=force
frame.location={x=100,y=200}
panel.on_gui_location_changed({player_index=1,element=frame})
check(storage.companion_panels[1].location.x==100,"dragged location is stored in the save")
local resize=player.gui.screen.factorio_mcp_resize
check(resize.children[1].drag_target==resize,"corner grip is draggable")
resize.location={x=100+600-18,y=200+320-18}
panel.on_gui_location_changed({player_index=1,element=resize})
check(frame.style.width==600 and frame.style.height==320 and storage.companion_panels[1].size.width==600,
  "corner drag changes width and height and saves the size")
check(frame.viewport.content.queue.children[1].card.description.style.maximal_width==550,"mission text fits the resized width")
resize.location={x=100,y=200}
panel.on_gui_location_changed({player_index=1,element=resize})
check(frame.style.width==400 and frame.style.height==140,"resizing cannot hide the controls")
player.display_scale=2
resize.location={x=100+(500-18)*2,y=200+(250-18)*2}
panel.on_gui_location_changed({player_index=1,element=resize})
check(frame.style.width==500 and frame.style.height==250,"resize respects display scaling")
player.display_scale=1
snapshot.recent={{id=1,status="done"}}
snapshot.active=table.remove(snapshot.queued,1)
snapshot.active.status="running"
panel.update()
local outgoing=frame.viewport.content.queue.children[1]
game.tick=13 panel.on_tick()
check(outgoing.style.height>0 and outgoing.style.height<56,"completed card collapses over several ticks")
game.tick=25 panel.on_tick()
check(frame.viewport.content.queue.children[1].card.description.caption=="Craft 2 stone furnace" and not outgoing.valid,
  "next mission replaces the completed one when the slide finishes")
check(frame.viewport.content.queue.children[1].card.style.name=="factorio_mcp_mission_working","promoted mission turns green")
snapshot.active.blocked_reason="Path blocked; retrying"
panel.update()
check(frame.viewport.content.queue.children[1].card.style.name=="factorio_mcp_mission_blocked"
  and frame.viewport.content.queue.children[1].card.detail.caption=="Path blocked; retrying","blocked mission turns red with its actual reason")
snapshot.active=nil snapshot.queued={} snapshot.recent={}
pref.enabled=false
panel.update()
check(frame.viewport.content.queue.children[1].card.description.caption=="Waiting here"
  and frame.viewport.content.queue.children[1].card.style.name=="factorio_mcp_mission_blocked","explicit wait remains visible as a red rectangle")
pref.enabled=true
panel.update()
check(#frame.viewport.content.queue.children==0,"following never creates a mission or waiting card")
snapshot.active={id=80,type="follow_player",status="running",label="Follow Aba",parameters={player="Aba",distance=2}}
panel.update()
check(#frame.viewport.content.queue.children==0,"legacy follow jobs are hidden during migration")
snapshot.active=nil
pref.enabled=false
panel.update()
package.loaded["scripts.panel"]=nil
panel=require("scripts.panel") panel.update()
local restored=player.gui.screen.factorio_mcp_panel
check(restored~=frame and not frame.valid and restored.location.x==100 and restored.viewport.content.gear.visible,
  "reload restores position and inventory preference without duplicate windows")
check(restored.style.width==500 and restored.style.height==250,"resized dimensions survive reload")
panel.toggle({player_index=1})
check(not restored.viewport.content.gear.visible and restored.valid and #restored.viewport.content.equipment.children==7,"inventory shortcut leaves equipment icons and overlay visible")
os.exit(failures==0 and 0 or 1)
