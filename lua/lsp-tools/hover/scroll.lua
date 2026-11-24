-- Observe redraws too: an unfocused hover can scroll without WinScrolled.
local api = vim.api
local ns = api.nvim_create_namespace("lsp-tools.hover.scroll")
local M = {}
local views = {}
local attached = setmetatable({}, { __mode = "v" })
local pending = false

local function hide(view)
  if view.bar and api.nvim_win_is_valid(view.bar) then
    api.nvim_win_close(view.bar, true)
  end
  view.bar = nil
end

local function update(win, view)
  if not api.nvim_win_is_valid(win) then
    hide(view)
    if view.buf and api.nvim_buf_is_valid(view.buf) then
      api.nvim_buf_delete(view.buf, { force = true })
    end
    views[win] = nil
    return
  end
  local config = api.nvim_win_get_config(win)
  local height = api.nvim_win_get_height(win)
  local total = api.nvim_win_text_height(win, {}).all
  local saved = api.nvim_win_call(win, vim.fn.winsaveview)
  local before = saved.topline > 1
      and api.nvim_win_text_height(win, { end_row = saved.topline - 2 }).all
    or 0
  -- skipcol is the number of skipped text columns within a wrapped first line.
  local width = math.max(1, api.nvim_win_get_width(win))
  before = before + math.ceil(saved.skipcol / width)
  local overflow = total > height
  local progress = math.min(1, before / math.max(1, total - height))
  local pos = api.nvim_win_get_position(win)
  local key =
    table.concat({ total, height, before, pos[1], pos[2], width, config.zindex or 50 }, ":")
  if view.key == key then
    return
  end
  view.key = key
  if config.border and config.border ~= "none" and config.border ~= "" then
    local arrows = (before > 0 and "↑" or "") .. (before + height < total and "↓" or "")
    api.nvim_win_set_config(win, {
      footer = overflow
          and {
            { " " .. arrows .. " " .. math.floor(progress * 100) .. "% ", "LspToolsHoverBorder" },
          }
        or "",
      footer_pos = "right",
    })
  end
  if not overflow then
    hide(view)
    return
  end
  if not view.buf or not api.nvim_buf_is_valid(view.buf) then
    view.buf = api.nvim_create_buf(false, true)
    vim.bo[view.buf].bufhidden = "hide"
  end
  local size = math.max(1, math.floor(height * height / total))
  local offset = math.floor((height - size) * progress)
  local lines = {}
  for row = 1, height do
    lines[row] = row > offset and row <= offset + size and "┃" or "│"
  end
  api.nvim_buf_set_lines(view.buf, 0, -1, false, lines)
  api.nvim_buf_clear_namespace(view.buf, ns, 0, -1)
  api.nvim_buf_set_extmark(view.buf, ns, offset, 0, {
    end_row = offset + size,
    hl_group = "LspToolsHoverScrollThumb",
  })
  local bar = {
    relative = "editor",
    row = pos[1] + (config.border and config.border[2] and config.border[2] ~= "" and 1 or 0),
    col = pos[2]
      + width
      + (config.border and config.border[8] and config.border[8] ~= "" and 1 or 0),
    width = 1,
    height = height,
    style = "minimal",
    border = "none",
    focusable = false,
    mouse = false,
    zindex = (config.zindex or 50) + 1,
  }
  if view.bar and api.nvim_win_is_valid(view.bar) then
    api.nvim_win_set_config(view.bar, bar)
  else
    view.bar =
      api.nvim_open_win(view.buf, false, vim.tbl_extend("force", bar, { noautocmd = true }))
    vim.wo[view.bar].winhighlight = "Normal:LspToolsHoverBorder,NormalFloat:LspToolsHoverBorder"
    vim.wo[view.bar].wrap = false
  end
end

local function attach_shared(win)
  local ok, preview = pcall(require, "base_tools.preview")
  if not ok or not preview.attach then
    return false
  end
  local view = attached[win]
  if not view or not view:valid() then
    local label = require("base_tools.label")
    view = preview.attach(win, {
      scrollbar = {
        track_highlight = "LspToolsHoverBorder",
        thumb_highlight = "LspToolsHoverScrollThumb",
      },
      border_labels = {
        bottom = {
          right = label.scroll_percent({ arrows = true, highlight = "LspToolsHoverBorder" }),
        },
      },
    })
    attached[win] = view
  else
    view:refresh()
  end
  return view
end

function M.attach(win)
  local view = not views[win] and attach_shared(win)
  if view then
    return view
  end
  views[win] = views[win] or {}
  update(win, views[win])
  api.nvim_set_decoration_provider(ns, {
    on_end = function()
      if pending then
        return
      end
      pending = true
      vim.schedule(function()
        pending = false
        for target, view in pairs(views) do
          update(target, view)
        end
      end)
    end,
  })
end

function M.close()
  for _, view in pairs(attached) do
    view:detach()
  end
  attached = setmetatable({}, { __mode = "v" })
  api.nvim_set_decoration_provider(ns, {})
  for win, view in pairs(views) do
    hide(view)
    if view.buf and api.nvim_buf_is_valid(view.buf) then
      api.nvim_buf_delete(view.buf, { force = true })
    end
    if api.nvim_win_is_valid(win) then
      api.nvim_win_set_config(win, { footer = "" })
    end
  end
  views = {}
end
return M
