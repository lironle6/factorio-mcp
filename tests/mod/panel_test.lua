local here=(arg and arg[0] or "."):match("^(.*)/[^/]+$") or "."
package.path=here.."/../../mod/factorio-mcp/?.lua;"..package.path
local failures=0
local function check(ok,text)
  if ok then print("ok "..text) else failures=failures+1 print("FAIL "..text) end
end
local function element(spec,parent)
  local el={name=spec.name,caption=spec.caption,tags=spec.tags or {},text=spec.text,tooltip=spec.tooltip,
    style={},children={},valid=true}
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
  function el.force_auto_center() el.centered=true end
  return el
end
local force={}
local player={index=1,force=force,gui={top=element({}),left=element({}),screen=element({})},print=function() end}
local body={force=force,get_main_inventory=function() return {} end}
_G.game={forces={player=force},connected_players={player},get_player=function() return player end}
local encoded=0
local edit_value
_G.helpers={table_to_json=function() encoded=encoded+1 return "json"..encoded end,
  json_to_table=function() return edit_value end}
package.loaded["scripts.companion"]={get=function() return body end,record=function() return {} end,
  context=function() return "companion" end,set_context=function() end,names=function() return {"companion"} end}
package.loaded["scripts.items"]={inventory_map=function() return {wood=50} end,
  parse=function(k) return k,"normal" end}
package.loaded["scripts.equipment"]={summary=function() return {gun="pistol",ammo={}} end}
local snapshot={active={id=1,type="mine",label="Mine coal",status="running",progress=0.5,progress_text="25/50"},
  queued={},recent={},paused=false}
for i=2,7 do snapshot.queued[#snapshot.queued+1]={id=i,type="craft",label="Craft furnace "..i,
  status="queued",parameters={recipe="stone-furnace",count=i}} end
local controlled={}
package.loaded["scripts.tasks"]={list=function() return snapshot end,
  control=function(p) controlled[#controlled+1]=p end}
local panel=require("scripts.panel")
panel.update() panel.update()
check(#player.gui.top.children==1,"companion button appears once")
panel.toggle({player_index=1})
local frame=player.gui.left.factorio_mcp_panel
check(frame~=nil,"button/key handler opens the inventory and queue panel")
local function find(root,predicate)
  if predicate(root) then return root end
  for _,c in ipairs(root.children) do local result=find(c,predicate) if result then return result end end
end
check(find(frame,function(e) return e.tooltip=="wood x50" end)~=nil,"inventory includes live item counts")
check(find(frame,function(e) return e.caption=="running | 25/50" end)~=nil,"active row shows progress and status")
check(find(frame,function(e) return e.caption=="#5 Craft furnace 5" end)~=nil
  and find(frame,function(e) return e.caption=="#6 Craft furnace 6" end)==nil,"panel shows first five actions")
check(find(frame,function(e) return e.caption=="+2 more pending" end)~=nil,"remaining queued actions are counted")
local edit=find(frame,function(e) return e.tags.cmp_action=="edit" and e.tags.job==2 end)
panel.on_gui_click({player_index=1,element=edit})
local editor=player.gui.screen.factorio_mcp_queue_editor
check(editor and editor.centered,"pending action editor opens")
local save=find(editor,function(e) return e.tags.cmp_action=="save_edit" end)
panel.on_gui_click({player_index=1,element=save})
check(#controlled==0 and editor.valid,"invalid editor input changes nothing")
edit_value={recipe="stone-furnace",count=10}
panel.on_gui_click({player_index=1,element=save})
check(controlled[1].action=="edit" and controlled[1].task_id==2 and controlled[1].parameters.count==10,
  "editor delegates parameter changes to Lua queue controls")
check(not editor.valid,"successful edit closes editor")
local pause=find(frame,function(e) return e.tags.cmp_action=="pause" end)
panel.on_gui_click({player_index=1,element=pause})
check(controlled[2].action=="pause","UI pause uses the shared queue control")
player.force={}
local clear=find(frame,function(e) return e.tags.cmp_action=="clear" end)
panel.on_gui_click({player_index=1,element=clear})
check(#controlled==2,"another team cannot control the companion")
player.force=force
panel.toggle({player_index=1})
check(not player.gui.left.factorio_mcp_panel,"same key/button closes the panel")
os.exit(failures==0 and 0 or 1)
