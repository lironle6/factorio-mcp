-- Persistent human HUD; every control uses the same task/combat state as the CLI.
local companion = require("scripts.companion")
local tasks = require("scripts.tasks")
local items = require("scripts.items")
local equipment = require("scripts.equipment")
local auto_shoot = require("scripts.auto_shoot")
local M = {}
local PANEL, OLD_BUTTON = "factorio_mcp_panel", "factorio_mcp_panel_button"
local WIDTH, HEIGHT, MIN_WIDTH, MIN_HEIGHT, HANDLE = 460, 240, 400, 140, 18
local ROW_HEIGHT, ACTIVE_HEIGHT, SLIDE_TICKS = 38, 56, 24
local RESIZE = "factorio_mcp_resize"
local views = {}

local function allowed(player, name)
  local body = companion.get(name)
  return companion.record(name) and player.force == (body and body.force or game.forces.player)
end

local function agent_for(player)
  if allowed(player, "companion") then return "companion" end
  for _, name in ipairs(companion.names()) do if allowed(player, name) then return name end end
end

local function scoped(name, fn)
  local previous = companion.context()
  companion.set_context(name)
  local ok, result, extra = pcall(fn)
  companion.set_context(previous)
  if not ok then error(result) end
  return result, extra
end

local function preference(player)
  storage.companion_panels = storage.companion_panels or {}
  local pref = storage.companion_panels[player.index] or { gear=false }
  storage.companion_panels[player.index] = pref
  return pref
end

local function label(parent, name, caption)
  local el = parent.add({ type="label", name=name, caption=caption })
  el.style.single_line = false
  el.style.maximal_width = WIDTH - 46
  el.style.font_color = {0.94, 0.94, 0.89}
  return el
end

local function caption(task)
  local names = { ["automation-science-pack"]="red science", ["small-electric-pole"]="small electric poles" }
  local function pretty(name) return names[name] or tostring(name or "items"):gsub("-", " ") end
  local p = task.parameters or {}
  if task.type == "craft" then return "Craft " .. (p.count or 1) .. " " .. pretty(p.recipe) end
  if task.type == "insert" then
    local list = {}
    for name in pairs(p.items or {}) do list[#list+1] = pretty(name) end
    table.sort(list)
    return "Deliver " .. table.concat(list, ", ")
  end
  if task.type == "follow_player" then return "Follow " .. (p.player or "player") .. " · " .. (p.distance or 2) .. " tiles" end
  return task.label:gsub("-", " ")
end

local function inventory(grid, contents)
  local names = {}
  for name in pairs(contents) do names[#names+1] = name end
  table.sort(names)
  for _, key in ipairs(names) do
    local name, quality = items.parse(key)
    grid.add({ type="sprite-button", sprite="item/" .. name, number=contents[key],
      tooltip=key .. " x" .. contents[key] .. (quality ~= "normal" and " (" .. quality .. ")" or "") })
  end
  if #names == 0 then label(grid, nil, "Empty") end
end

local function rebuild_equipment(view, body)
  local slots = equipment.slots(body)
  local signature = helpers.table_to_json(slots)
  if signature == view.equipment_signature then return end
  view.equipment_signature = signature
  local grid = view.content.equipment
  grid.clear()
  local function slot(kind, index)
    local item = slots[kind][index]
    grid.add({type="sprite-button", style="slot_button",
      sprite=item.name and "item/" .. item.name or "utility/empty_" .. kind .. "_slot",
      number=item.count, tooltip=item.name and (item.name .. " x" .. item.count) or ("Empty " .. kind .. " slot")})
  end
  for i=1,3 do slot("gun", i) end
  slot("armor", 1)
  for i=1,3 do slot("ammo", i) end
end

local function rebuild_inventory(view, body)
  local contents = body and items.inventory_map(body.get_main_inventory()) or {}
  local signature = helpers.table_to_json(contents)
  if signature == view.inventory_signature then return end
  view.inventory_signature = signature
  local gear = view.content.gear
  gear.clear()
  local scroll = gear.add({ type="scroll-pane", horizontal_scroll_policy="never" })
  scroll.style.maximal_height = 160
  inventory(scroll.add({ type="table", column_count=6 }), contents)
end

local function fit_rows(view)
  for _, row in ipairs(view.rows) do
    if row.slot.valid then
      row.slot.card.description.style.maximal_width = view.width - 50
      row.slot.card.detail.style.maximal_width = view.width - 50
    end
  end
end

local function position_handle(view, player)
  local scale = player.display_scale or 1
  local pos = view.frame.location
  local location = {x=math.floor(pos.x + (view.width-HANDLE)*scale),
    y=math.floor(pos.y + (view.height-HANDLE)*scale)}
  local old = view.resize.location
  if not old or old.x ~= location.x or old.y ~= location.y then view.resize.location=location end
end

local function create(player, name)
  local old = player.gui.left[PANEL]
  if old then old.destroy() end
  if player.gui.top[OLD_BUTTON] then player.gui.top[OLD_BUTTON].destroy() end
  old = player.gui.screen[PANEL]
  if old then old.destroy() end
  if player.gui.screen[RESIZE] then player.gui.screen[RESIZE].destroy() end
  local pref = preference(player)
  local width = math.max(MIN_WIDTH, (pref.size and pref.size.width) or WIDTH)
  local height = math.max(MIN_HEIGHT, (pref.size and pref.size.height) or HEIGHT)
  local frame = player.gui.screen.add({ type="frame", name=PANEL, direction="vertical", style="invisible_frame" })
  frame.style.padding = 8
  frame.style.width, frame.style.height = width, height
  local bar = frame.add({ type="flow", name="bar", direction="horizontal" })
  local title = bar.add({ type="label", caption="COMPANION", style="frame_title" })
  title.drag_target = frame
  local drag = bar.add({ type="empty-widget", style="draggable_space_header" })
  drag.style.horizontally_stretchable, drag.style.height = true, 24
  drag.drag_target = frame
  local connection = bar.add({ type="label", name="connection", caption="●" })
  connection.style.font = "default-large-bold"
  local gear = bar.add({ type="button", caption="Inventory", tags={cmp_action="gear"} })
  gear.style.minimal_width = 52
  local switches = frame.add({ type="flow", name="switches", direction="horizontal" })
  switches.add({ type="checkbox", name="follow", caption="Follow me", state=true,
    tags={cmp_action="follow", cmp_agent=name}, tooltip="Follow at 2 tiles while idle and handcrafting" })
  switches.add({ type="checkbox", name="shoot", caption="Auto shoot", state=false,
    tags={cmp_action="shoot", cmp_agent=name}, tooltip="Attack visible nearby enemies independently of movement" })
  switches.add({type="checkbox", name="ghost_builder", caption="Ghost builder", state=false,
    tags={cmp_action="ghost_builder", cmp_agent=name},
    tooltip="Build nearby ghosts while idle; collect missing building items from your inventory"})
  switches.style.horizontal_spacing = 12
  local viewport = frame.add({type="scroll-pane", name="viewport", style="naked_scroll_pane",
    horizontal_scroll_policy="never", vertical_scroll_policy="auto"})
  viewport.style.horizontally_stretchable, viewport.style.vertically_stretchable = true, true
  viewport.style.minimal_height = 0
  local content = viewport.add({type="flow", name="content", direction="vertical"})
  content.style.horizontally_stretchable = true
  content.add({type="table", name="equipment", column_count=4})
  local queue = content.add({ type="flow", name="queue", direction="vertical" })
  queue.style.horizontally_stretchable, queue.style.vertical_spacing = true, 5
  local inventory_panel = content.add({ type="flow", name="gear", direction="vertical" })
  inventory_panel.visible = pref.gear
  local scale = player.display_scale or 1
  local res = player.display_resolution or {width=1920,height=1080}
  frame.location = pref.location or { x=math.max(0, res.width - (width + 18) * scale), y=160 * scale }
  local resize = player.gui.screen.add({type="frame", name=RESIZE, style="invisible_frame"})
  resize.style.width, resize.style.height = HANDLE, HANDLE
  local grip = resize.add({type="label", caption="◢", tooltip="Drag to resize"})
  grip.drag_target = resize
  local view = {frame=frame, content=content, resize=resize, agent=name, rows={}, width=width, height=height}
  position_handle(view,player)
  views[player.index] = view
  return view
end

local function card(queue, task, color, detail, height)
  local slot = queue.add({ type="scroll-pane", horizontal_scroll_policy="never", vertical_scroll_policy="never" })
  slot.style.padding, slot.style.margin = 0, 0
  slot.style.horizontally_stretchable, slot.style.vertically_squashable = true, true
  slot.style.minimal_height, slot.style.maximal_height, slot.style.height = 0, height, height
  local frame = slot.add({ type="frame", name="card", direction="vertical", style="factorio_mcp_mission_" .. color })
  frame.style.horizontally_stretchable = true
  local title = label(frame, "description", caption(task))
  title.tooltip = task.label
  local info = label(frame, "detail", detail)
  info.style.font = "default-small"
  info.visible = detail ~= ""
  return { id=task.id, slot=slot, color=color, height=height }
end

local function update_card(row, task, color, detail)
  local frame = row.slot.card
  if row.color ~= color then frame.style = "factorio_mcp_mission_" .. color row.color = color end
  frame.description.caption, frame.description.tooltip = caption(task), task.label
  frame.detail.caption, frame.detail.visible = detail, detail ~= ""
end

local function descriptors(snapshot, pref, body)
  local list = {}
  if snapshot.failed then
    list[#list+1] = { task={id="failed_" .. snapshot.failed.id, label=snapshot.failed.label},
      color="blocked", detail=snapshot.failed.detail or "", height=ACTIVE_HEIGHT }
  end
  if snapshot.active and snapshot.active.type ~= "follow_player" then
    local a = snapshot.active
    local blocked = a.status ~= "running" or a.blocked_reason ~= nil or a.type == "wait_until"
    list[#list+1] = {task=a, color=blocked and "blocked" or "working",
      detail=a.blocked_reason or (a.status ~= "running" and a.status) or a.progress_text or "", height=ACTIVE_HEIGHT}
  end
  for _, task in ipairs(snapshot.queued) do
    if #list >= 5 then break end
    if task.type ~= "follow_player" then
    local stopped = snapshot.paused and not snapshot.active
    list[#list+1] = {task=task, color=stopped and "blocked" or "queued", detail=stopped and "Paused" or "", height=ROW_HEIGHT}
    end
  end
  if #list == 0 and ((not pref.enabled and not snapshot.ghost_building) or snapshot.paused) then
    list[1] = {task={id="idle", label="Waiting here"}, color="blocked", detail="", height=ROW_HEIGHT}
  end
  return list
end

local function render_rows(view, list)
  local key = {}
  for _, d in ipairs(list) do key[#key+1] = tostring(d.task.id) end
  key = table.concat(key, ",")
  if view.slide then view.pending = list return end
  if view.key ~= key then
    local first = view.rows[1]
    if first and first.id == view.last_done and #view.rows > 1 and list[1] and tostring(view.rows[2].id) == tostring(list[1].task.id) then
      local next_row, next_card = view.rows[2], list[1]
      view.slide = {start=game.tick, row=first, from=first.height,
        next_row=next_row, next_from=next_row.height, next_to=next_card.height}
      update_card(next_row, next_card.task, next_card.color, next_card.detail)
      view.pending = list
      first.slot.card.detail.caption = "Done"
      first.slot.card.detail.visible = true
      return
    end
    view.content.queue.clear()
    view.rows = {}
    for _, d in ipairs(list) do view.rows[#view.rows+1] = card(view.content.queue, d.task, d.color, d.detail, d.height) end
    view.key = key
  else
    for i, d in ipairs(list) do update_card(view.rows[i], d.task, d.color, d.detail) end
  end
end

local function refresh(player)
  local name = agent_for(player)
  if not name then
    local frame = player.gui.screen[PANEL]
    if frame then frame.destroy() end
    if player.gui.screen[RESIZE] then player.gui.screen[RESIZE].destroy() end
    views[player.index] = nil
    return
  end
  local view = views[player.index]
  if not view or not view.frame.valid or view.agent ~= name then view = create(player, name) end
  local pref, snapshot = scoped(name, function()
    return tasks.follow_state(player.name), tasks.list({limit=1})
  end)
  local body = companion.get(name)
  local connected = companion.is_connected(name)
  local indicator = view.frame.bar.connection
  indicator.style.font_color = connected and {0.25, 0.9, 0.3} or {1, 0.2, 0.2}
  indicator.tooltip = connected and "Controller connected" or "Controller disconnected (no heartbeat for 30 seconds)"
  local shooting = (storage.auto_shoot or {})[name]
  view.frame.switches.ghost_builder.state = scoped(name, function() return tasks.ghost_builder_state(player.name).enabled end)
  view.frame.switches.follow.state = pref.enabled
  view.frame.switches.shoot.state = shooting and shooting.enabled or false
  view.content.gear.visible = preference(player).gear
  rebuild_equipment(view, body)
  if view.content.gear.visible then rebuild_inventory(view, body) end
  local latest = snapshot.recent[1]
  view.last_done = latest and latest.status == "done" and latest.id or nil
  render_rows(view, descriptors(snapshot, pref, body))
  fit_rows(view)
  position_handle(view,player)
end

function M.toggle(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  local pref = preference(player)
  pref.gear = not pref.gear
  refresh(player)
end

function M.on_gui_click(event)
  local el = event.element
  if el and el.valid and (el.tags or {}).cmp_action == "gear" then M.toggle(event) end
end

function M.on_gui_checked_state_changed(event)
  local el = event.element
  if not (el and el.valid) then return end
  local tags = el.tags or {}
  if tags.cmp_action ~= "follow" and tags.cmp_action ~= "shoot" and tags.cmp_action ~= "ghost_builder" then return end
  local player = game.get_player(event.player_index)
  if not player or not allowed(player, tags.cmp_agent) then return end
  scoped(tags.cmp_agent, function()
    if tags.cmp_action == "follow" then
      tasks.set_follow({enabled=el.state, player=player.name, distance=2})
    elseif tags.cmp_action == "ghost_builder" then
      tasks.set_ghost_builder({enabled=el.state,player=player.name})
    else
      local old = (storage.auto_shoot or {})[tags.cmp_agent] or {}
      auto_shoot.set({enabled=el.state, player=player.name, radius=old.radius or 32})
    end
  end)
  refresh(player)
end

function M.on_gui_location_changed(event)
  local el = event.element
  local player = game.get_player(event.player_index)
  if not (player and el and el.valid) then return end
  local view = views[player.index]
  if not view or not view.frame.valid then return end
  if el.name == PANEL then
    preference(player).location = el.location
    position_handle(view,player)
  elseif el.name == RESIZE then
    local scale = player.display_scale or 1
    local pos, cursor = view.frame.location, el.location
    local width = math.max(MIN_WIDTH, math.floor((cursor.x-pos.x)/scale+HANDLE))
    local height = math.max(MIN_HEIGHT, math.floor((cursor.y-pos.y)/scale+HANDLE))
    local res = player.display_resolution or {width=1920,height=1080}
    width = math.min(width, math.max(MIN_WIDTH, math.floor((res.width-pos.x)/scale)))
    height = math.min(height, math.max(MIN_HEIGHT, math.floor((res.height-pos.y)/scale)))
    if width ~= view.width or height ~= view.height then
      view.width, view.height = width, height
      view.frame.style.width, view.frame.style.height = width, height
      preference(player).size = {width=width,height=height}
      fit_rows(view)
    end
    position_handle(view,player)
  end
end

function M.on_tick()
  for _, view in pairs(views) do
    local slide = view.slide
    if slide and view.frame.valid and slide.row.slot.valid then
      local t = math.min(1, (game.tick - slide.start) / SLIDE_TICKS)
      local eased = t * t * (3 - 2 * t)
      local height = math.floor(slide.from * (1 - eased))
      slide.row.slot.style.maximal_height, slide.row.slot.style.height = height, height
      local next_height = math.floor(slide.next_from + (slide.next_to - slide.next_from) * eased)
      slide.next_row.slot.style.maximal_height, slide.next_row.slot.style.height = next_height, next_height
      if t == 1 then
        local next_list = view.pending
        view.slide, view.pending, view.key = nil, nil, nil
        view.content.queue.clear()
        view.rows = {}
        render_rows(view, next_list)
        fit_rows(view)
      end
    end
  end
end

function M.update()
  for _, player in pairs(game.connected_players) do refresh(player) end
end

return M
