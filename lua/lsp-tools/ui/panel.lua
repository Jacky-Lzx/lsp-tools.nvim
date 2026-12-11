-- Owned scratch windows. Opening a tool never reuses another tool's window.
local M = {}

local sessions = {}
local window = require("lsp-tools.ui.window")
local window_options = window.options({ winfixwidth = true })

function M.alive(s)
  return s
    and not s.closed
    and vim.api.nvim_win_is_valid(s.win)
    and vim.api.nvim_buf_is_valid(s.out)
    and vim.api.nvim_win_get_buf(s.win) == s.out
end

function M.get(name)
  local s = sessions[name .. ":" .. vim.api.nvim_get_current_tabpage()]
  return M.alive(s) and s or nil
end

function M.source(s, restore)
  local ctx = s.ctx
  if not vim.api.nvim_win_is_valid(ctx.win) or not vim.api.nvim_buf_is_valid(ctx.buf) then
    return false
  end
  if vim.api.nvim_win_get_buf(ctx.win) ~= ctx.buf then
    if not restore or vim.wo[ctx.win].winfixbuf then
      return false
    end
    vim.api.nvim_win_set_buf(ctx.win, ctx.buf)
  end
  vim.api.nvim_set_current_win(ctx.win)
  if restore then
    local line = math.min(ctx.pos[1], vim.api.nvim_buf_line_count(ctx.buf))
    vim.api.nvim_win_set_cursor(ctx.win, { line, ctx.pos[2] })
  end
  return true
end

function M.close(s, native_close)
  if not s or s.closed then
    return
  end
  s.closed = true
  sessions[s.key] = nil
  if s.on_close then
    s.on_close()
  end
  if s.bindings then
    s.bindings:close_help()
  end
  if s.group then
    vim.api.nvim_del_augroup_by_id(s.group)
  end
  if not native_close then
    local view = s.float or s.split
    view:close()
  end
end

function M.close_all(prefix)
  prefix = prefix or ""
  local list = {}
  for key, s in pairs(sessions) do
    if key:sub(1, #prefix) == prefix then
      list[#list + 1] = s
    end
  end
  for _, s in ipairs(list) do
    M.close(s)
  end
end

function M.write(s, lines)
  if not M.alive(s) then
    return
  end
  vim.bo[s.out].modifiable = true
  vim.api.nvim_buf_set_lines(s.out, 0, -1, false, lines)
  vim.bo[s.out].modifiable = false
end

local function split_layout(ctx, opts)
  local bottom = opts.position == "bottom"
  local size = bottom and (opts.height or 0.3) or (opts.width or 0.35)
  local available = bottom and math.max(1, vim.o.lines - 4) or math.max(1, vim.o.columns - 2)
  size = math.max(1, math.min(available, math.floor(size <= 1 and available * size or size)))
  local layout = {
    split = bottom and "below" or "right",
    win = bottom and -1 or (vim.api.nvim_win_is_valid(ctx.win) and ctx.win or -1),
  }
  layout[bottom and "height" or "width"] = size
  return layout
end

local function open_split(s, opts, original, filetype)
  local source_options = {}
  for _, name in ipairs({
    "foldexpr",
    "foldtext",
    "foldlevel",
    "foldminlines",
    "foldnestmax",
  }) do
    source_options[name] = vim.wo[original][name]
  end
  for name in pairs(window_options) do
    source_options[name] = vim.wo[original][name]
  end
  s.source_options = source_options
  return require("base_tools.split").open({
    config = split_layout(s.ctx, opts),
    enter = opts.focus ~= false,
    buf_options = { filetype = filetype },
    win_options = window_options,
    fallback = function()
      return s.ctx.buf, source_options
    end,
    on_close = function()
      if s.key then
        M.close(s, true)
      end
    end,
  })
end

function M.open(name, ctx, opts)
  opts = opts or {}
  local existing = M.get(name)
  if existing then
    M.close(existing)
  end
  local original = vim.api.nvim_get_current_win()
  local filetype = opts.filetype or ("lsp-tools-" .. name)
  local s = { ctx = ctx }
  if opts.float then
    s.float = require("base_tools.float").open({
      config = opts.float,
      enter = opts.focus ~= false,
      buf_options = { filetype = filetype },
      win_options = window.options(opts.win_options),
    })
    s.win, s.out = s.float.win, s.float.buf
  else
    s.split = open_split(s, opts, original, filetype)
    s.win, s.out = s.split.win, s.split.buf
  end
  local win, out = s.win, s.out
  s.key = name .. ":" .. vim.api.nvim_get_current_tabpage()
  sessions[s.key] = s
  local function close()
    if vim.api.nvim_get_current_win() == win and vim.api.nvim_win_is_valid(ctx.win) then
      vim.api.nvim_set_current_win(ctx.win)
    end
    M.close(s)
  end
  s.bindings = require("lsp-tools.ui.keymaps").new(out, opts)
  s.bindings:map("close", opts.close_keys or { "<Esc>", "<LocalLeader>q" }, close, "Close tool")
  s.bindings:map("help", "<LocalLeader>?", function()
    s.bindings:show_help(win)
  end, "Show key bindings")
  s.group = vim.api.nvim_create_augroup("LspToolsPanel" .. out, { clear = true })
  if s.float then
    vim.api.nvim_create_autocmd("WinClosed", {
      group = s.group,
      pattern = tostring(win),
      callback = function()
        M.close(s, true)
      end,
    })
  end
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = s.group,
    callback = function(ev)
      if s.float and ev.buf == s.out then
        M.close(s, true)
      elseif not opts.persistent and ev.buf == s.ctx.buf then
        M.close(s)
      end
    end,
  })
  if opts.focus == false and vim.api.nvim_win_is_valid(original) then
    vim.api.nvim_set_current_win(original)
  end
  return s
end

return M
