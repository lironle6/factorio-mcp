-- Read-only inventory plus the same queue controls exposed to the agent.
local companion = require("scripts.companion")
local tasks = require("scripts.tasks")
local items = require("scripts.items")
local equipment = require("scripts.equipment")
local M = {}
local BUTTON, PANEL, EDITOR = "factorio_mcp_panel_button", "factorio_mcp_panel", "factorio_mcp_queue_editor"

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
  local ok, result = pcall(fn)
  companion.set_context(previous)
  if not ok then error(result) end
  return result
end

local function button(parent, caption, action, agent, extra)
  local tags = { cmp_action=action, cmp_agent=agent }
  for key, value in pairs(extra or {}) do tags[key] = value end
  return parent.add({ type="button", caption=caption, tags=tags })
end

local function label(parent, caption)
  local element = parent.add({ type="label", caption=caption })
  element.style.single_line = false
  element.style.maximal_width = 460
  return element
end

local function inventory(grid, contents)
  local names = {}
  for name in pairs(contents) do names[#names + 1] = name end
  table.sort(names)
  for _, key in ipairs(names) do
    local name, quality = items.parse(key)
    grid.add({ type="sprite-button", sprite="item/" .. name, number=contents[key],
      tooltip=key .. " x" .. contents[key] .. (quality ~= "normal" and " (" .. quality .. ")" or "") })
  end
  if #names == 0 then label(grid, "Empty") end
end

local function row(parent, task, agent, index, count)
  local frame = parent.add({ type="frame", direction="vertical" })
  frame.style.horizontally_stretchable = true
  label(frame, "#" .. task.id .. " " .. task.label)
  label(frame, task.status .. (task.progress_text and " | " .. task.progress_text or ""))
  if task.progress then
    local progress = frame.add({ type="progressbar", value=task.progress })
    progress.style.horizontally_stretchable = true
  end
  local controls = frame.add({ type="flow", direction="horizontal" })
  if index then
    button(controls, "Up", "move", agent, { job=task.id, position=index-1 }).enabled = index > 1
    button(controls, "Down", "move", agent, { job=task.id, position=index+1 }).enabled = index < count
    button(controls, "Edit", "edit", agent, { job=task.id })
  end
  button(controls, "Cancel", "cancel", agent, { job=task.id })
end

function M.ensure_button(player)
  if not player.gui.top[BUTTON] then
    player.gui.top.add({ type="button", name=BUTTON, caption="Companion",
      tooltip="Inventory and action queue (Ctrl+Shift+I; configurable in Controls)" })
  end
end

local function refresh(player)
  local frame = player.gui.left[PANEL]
  if not frame then return end
  local name = agent_for(player)
  if not name then
    frame.content.clear()
    label(frame.content, "No companion on your team yet.")
    return
  end
  local body = companion.get(name)
  local snapshot = scoped(name, function() return tasks.list({ limit=2 }) end)
  local contents = body and items.inventory_map(body.get_main_inventory()) or {}
  local eq = body and equipment.summary(body) or {}
  local signature = helpers.table_to_json({ name=name, contents=contents, equipment=eq, queue=snapshot,
    alive=body ~= nil })
  if frame.tags.signature == signature then return end
  frame.tags = { signature=signature }
  local content = frame.content
  content.clear()
  label(content, name .. (body and "" or " (dead / waiting to respawn)"))
  label(content, "Inventory")
  local scroll = content.add({ type="scroll-pane", horizontal_scroll_policy="never" })
  scroll.style.maximal_height = 150
  inventory(scroll.add({ type="table", column_count=8 }), contents)
  label(content, "Equipment: " .. (eq.gun or "no gun") .. "; " .. (eq.armor or "no armor"))
  local ammo = {}
  for item, count in pairs(eq.ammo or {}) do ammo[#ammo+1] = item .. " x" .. count end
  table.sort(ammo)
  label(content, "Ammo: " .. (#ammo > 0 and table.concat(ammo, ", ") or "none (melee)"))
  local state = snapshot.paused and (snapshot.active and "Pause after current action" or "Paused") or "Running"
  label(content, "Action queue | " .. state)
  local controls = content.add({ type="flow", direction="horizontal" })
  button(controls, snapshot.paused and "Resume" or "Pause after current", snapshot.paused and "resume" or "pause", name)
  button(controls, "Clear pending", "clear", name)
  button(controls, "Stop all", "stop", name)
  local shown = 0
  if snapshot.active then row(content, snapshot.active, name) shown = 1 end
  for index, task in ipairs(snapshot.queued) do
    if shown >= 5 then break end
    row(content, task, name, index, #snapshot.queued)
    shown = shown + 1
  end
  if shown == 0 then label(content, "No actions queued.") end
  local total = #snapshot.queued + (snapshot.active and 1 or 0)
  if total > shown then label(content, "+" .. (total-shown) .. " more pending") end
  for _, task in ipairs(snapshot.recent) do
    label(content, "#" .. task.id .. " " .. (task.label or task.type) .. " | " .. task.status)
  end
end

function M.toggle(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  M.ensure_button(player)
  local old = player.gui.left[PANEL]
  if old then old.destroy() return end
  local frame = player.gui.left.add({ type="frame", name=PANEL, caption="Companion", direction="vertical" })
  frame.style.width = 500
  local head = frame.add({ type="flow", direction="horizontal" })
  button(head, "Close", "close")
  local content = frame.add({ type="flow", name="content", direction="vertical" })
  content.style.horizontally_stretchable = true
  refresh(player)
end

local function edit(player, name, id)
  local snapshot = scoped(name, function() return tasks.list({}) end)
  local found
  for _, task in ipairs(snapshot.queued) do if task.id == id then found = task end end
  if not found then error("That action is already running or no longer queued.") end
  local old = player.gui.screen[EDITOR]
  if old then old.destroy() end
  local frame = player.gui.screen.add({ type="frame", name=EDITOR, caption="Edit #" .. id .. " " .. found.label,
    direction="vertical", tags={ cmp_agent=name, job=id } })
  label(frame, "Edit pending action parameters (JSON). Keep all required fields.")
  local text = frame.add({ type="text-box", name="parameters", text=helpers.table_to_json(found.parameters) })
  text.style.width, text.style.height = 450, 150
  local controls = frame.add({ type="flow", direction="horizontal" })
  button(controls, "Save", "save_edit", name, { job=id })
  button(controls, "Cancel", "close_editor")
  frame.auto_center = true
  frame.force_auto_center()
end

function M.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return end
  if element.name == BUTTON then M.toggle(event) return end
  local tags = element.tags or {}
  if not tags.cmp_action then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  if tags.cmp_action == "close" then
    local panel = player.gui.left[PANEL]
    if panel then panel.destroy() end
    return
  end
  if tags.cmp_action == "close_editor" then
    local editor = player.gui.screen[EDITOR]
    if editor then editor.destroy() end
    return
  end
  if not allowed(player, tags.cmp_agent) then return end
  local ok, err = pcall(function()
    if tags.cmp_action == "edit" then edit(player, tags.cmp_agent, tags.job) return end
    local parameters
    if tags.cmp_action == "save_edit" then
      local editor = player.gui.screen[EDITOR]
      if not editor or editor.tags.job ~= tags.job then error("Editor expired.") end
      parameters = helpers.json_to_table(editor.parameters.text)
      if type(parameters) ~= "table" then error("Invalid parameter JSON; nothing changed.") end
    end
    scoped(tags.cmp_agent, function()
      tasks.control({ action=tags.cmp_action == "save_edit" and "edit" or tags.cmp_action,
        task_id=tags.job, position=tags.position, parameters=parameters })
    end)
    if tags.cmp_action == "save_edit" then player.gui.screen[EDITOR].destroy() end
    refresh(player)
  end)
  if not ok then player.print("Companion: " .. tostring(err)) end
end

function M.update()
  for _, player in pairs(game.connected_players) do
    M.ensure_button(player)
    refresh(player)
  end
end

return M
