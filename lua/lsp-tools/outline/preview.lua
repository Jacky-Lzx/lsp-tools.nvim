local M = {}
local api = vim.api
local context = require("lsp-tools.context")
local preview = require("base_tools.preview")
local label = require("base_tools.label")
local window_options = require("lsp-tools.ui.window").options({ wrap = false })
local ns = api.nvim_create_namespace("lsp-tools.outline.preview")

local function layout(win)
  local columns = vim.o.columns
  local lines = math.max(3, vim.o.lines - vim.o.cmdheight - 2)
  local left = api.nvim_win_get_position(win)[2]
  local right = left + api.nvim_win_get_width(win) + 1
  local start, available = right, columns - right
  if left > available then
    start, available = 0, left
  end
  if available < 16 then
    start, available = 0, columns
  end
  local width = math.max(1, math.min(100, available - 4))
  local height = math.max(1, math.min(40, math.floor(lines * 0.85) - 2))
  return {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    focusable = false,
    width = width,
    height = height,
    row = math.max(0, math.floor((lines - height - 2) / 2)),
    col = start + math.max(0, math.floor((available - width - 2) / 2)),
  }
end

local function hide(s)
  local active = s.preview
  if active then
    s.preview = nil
    active.view:close()
  end
end

function M.close(s)
  local active = s.preview ~= nil or s.preview_follow == true
  s.preview_follow = nil
  hide(s)
  return active
end

local function show(s, node, resize)
  local active = s.preview
  if active and not active.view:valid() then
    hide(s)
    active = nil
  end
  if active and active.buf == s.buf and active.node == node and not resize then
    return
  end

  local geometry = layout(s.win)
  local view
  if active then
    view = active.view
    if resize then
      view:update(geometry)
    end
  else
    view = preview.open({
      context = context,
      config = geometry,
      win_options = window_options,
      buf_options = { undolevels = -1 },
    })
  end
  s.preview = { view = view, buf = s.buf, node = node }

  local row, col = unpack(node.position)
  local count = api.nvim_buf_line_count(s.buf)
  local first = math.max(1, math.min(row - math.floor(geometry.height / 2), count - geometry.height + 1))
  local last = math.min(count, first + geometry.height - 1)
  local ft = vim.bo[s.buf].filetype
  local name = api.nvim_buf_get_name(s.buf)
  vim.bo[view.buf].modifiable = true
  view:set_content({
    lines = api.nvim_buf_get_lines(s.buf, first - 1, last, false),
    language = ft ~= "" and ft or false,
    border_labels = { top = { center = label.filename(name ~= "" and name or "[No Name]") } },
  })
  vim.bo[view.buf].syntax = vim.treesitter.highlighter.active[view.buf] and "" or ft
  api.nvim_buf_clear_namespace(view.buf, ns, 0, -1)
  api.nvim_buf_set_extmark(view.buf, ns, row - first, 0, { line_hl_group = "LspToolsOutlineCurrent" })
  api.nvim_win_set_cursor(view.win, { row - first + 1, col })
  vim.bo[view.buf].modifiable = false
end

function M.update(s, node, resize)
  local active = s.preview
  if not node or (active and not s.preview_follow and (active.buf ~= s.buf or active.node.key ~= node.key)) then
    hide(s)
  elseif active or s.preview_follow then
    show(s, node, resize)
  end
end

function M.open(s, node, follow)
  if not node then
    return false
  end
  s.preview_follow = follow
  show(s, node)
  return true
end

return M
