-- Public queue details shared by the in-game panel and agent controls.
local companion = require("scripts.companion")
local M = {}
local private = { id=true, type=true, status=true, companion=true, enqueued_tick=true,
  started_tick=true, background=true, quiet=true, optional=true, chain=true }

function M.parameters(task)
  local out = {}
  for key, value in pairs(task) do
    if type(key) == "string" and key:sub(1, 1) ~= "_" and not private[key] then out[key] = value end
  end
  return out
end

function M.describe(task, name)
  local title = task.type:gsub("_", " ")
  local done, total
  if task.type == "mine" then
    title = "Mine " .. tostring(task.resource or "at position")
    if task.resource then done, total = (task._mine and task._mine.ops) or 0, task.count or 1 end
  elseif task.type == "craft" then
    title = "Craft " .. tostring(task.recipe)
    total = task.count or 1
    local c = companion.get(name)
    if task._craft and c then
      local remaining = 0
      for _, q in pairs(c.crafting_queue or {}) do
        local recipe = type(q.recipe) == "string" and q.recipe or q.recipe.name
        if recipe == task.recipe then remaining = remaining + q.count end
      end
      done = math.max(0, task._craft.started - remaining)
    else done = 0 end
  elseif task.type == "build_plan" then
    title = "Build plan"
    done, total = math.max((task._index or 1) - 1, 0), #(task.steps or {})
  elseif task.type == "handoff" then
    title = (task.direction == "give" and "Give to " or "Take from ") .. tostring(task.player)
  elseif task.type == "follow_player" then
    title = "Follow " .. tostring(task.player or "player") .. " at " .. tostring(task.distance or 0.5) .. " tiles"
  elseif task.type == "place" then title = "Place " .. tostring(task.item)
  elseif task.type == "wait_until" and task.seconds then
    title = "Wait " .. task.seconds .. " seconds"
    total = task.seconds
    done = task.started_tick and math.min(total, (game.tick - task.started_tick) / 60) or 0
  end
  local out = { id=task.id, type=task.type, label=title, status=task.status or "queued",
    parameters=M.parameters(task) }
  if task.started_tick then out.running_s = math.floor((game.tick - task.started_tick) / 60) end
  if done and total and total > 0 then
    out.completed, out.total = done, total
    out.progress = math.max(0, math.min(1, done / total))
    out.progress_text = string.format("%g/%g", done, total)
  elseif out.running_s then out.progress_text = out.running_s .. "s elapsed" end
  local f = task._follow
  local walker = (task._approach and task._approach.walk) or (f and f.walk) or task._walk
  if (f and f.retry_at and game.tick < f.retry_at) or (walker and walker.phase == "retry_wait") then
    out.blocked_reason = "Path blocked; retrying"
  end
  return out
end

return M
