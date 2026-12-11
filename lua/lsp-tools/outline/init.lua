local M = {}

local plugin_context = require("lsp-tools.context")
local footer = require("base_tools.footer")
local split = require("base_tools.split")
local timer = require("base_tools.timer")
local api = vim.api
local document_symbols = require("lsp-tools.lsp.document_symbols")
local filters = require("lsp-tools.outline.filters")
local model = require("lsp-tools.outline.model")
local preview = require("lsp-tools.outline.preview")
local panel = require("lsp-tools.ui.panel")
local window = require("lsp-tools.ui.window")
local ns = api.nvim_create_namespace("lsp-tools.outline")
local current_ns = api.nvim_create_namespace("lsp-tools.outline.current")
local current_line_priority = 90
local config
local sessions = {}
local group, watch
local window_options = window.options({
  wrap = false,
  cursorline = true,
  winbar = "%=%<Outline%=",
  winfixwidth = true,
})

local function source_options(win)
  local options = { statusline = vim.wo[win][0].statusline }
  for key in pairs(window_options) do
    options[key] = vim.wo[win][key]
  end

  return options
end

local set_options = window.set
local render, refresh, update_current, close, jump

local function valid(win)
  return win and api.nvim_win_is_valid(win)
end

local function source(win)
  if not valid(win) or api.nvim_win_get_config(win).relative ~= "" then
    return
  end

  local buf = api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype == "" then
    return buf
  end
end

local function source_filetype(s)
  return s.buf and api.nvim_buf_is_valid(s.buf) and vim.bo[s.buf].filetype or ""
end

local function alive(s)
  return not s.closed and s.split:valid() and sessions[s.tab] == s
end

local function cancel(s)
  s.debounce_timer:cancel()
  local pending = s.pending
  s.pending = nil
  if pending then
    pending.cancel()
  end
end

local function fresh(s)
  if not s.doc or not api.nvim_buf_is_valid(s.buf) then
    return false
  end
  return s.doc.tick == api.nvim_buf_get_changedtick(s.buf) and s.doc.uri == vim.uri_from_bufnr(s.buf)
end

local function current_request(s)
  local pending = s.pending
  if pending and document_symbols.is_current(pending.snapshot, pending.client) then
    return pending
  end
end

local function selected_entry(s)
  return s.rows[api.nvim_win_get_cursor(s.win)[1]]
end

local function preview_node(s)
  local entry = selected_entry(s)
  if entry and fresh(s) and api.nvim_buf_is_loaded(s.buf) then
    return entry.node
  end
end

local function update_preview(s, resize)
  if s.preview or s.preview_follow then
    preview.update(s, preview_node(s), resize)
  end
end

local function unambiguous_key(s, entry)
  if not entry then
    return
  end
  -- Duplicate names use ordinal keys, which can identify another symbol after an edit.
  local node = entry.node
  while node do
    for _, sibling in ipairs(node.parent and node.parent.children or s.doc.roots) do
      if sibling ~= node and sibling.name == node.name and sibling.kind == node.kind then
        return
      end
    end
    node = node.parent
  end
  return entry.node.key
end

local function clean(value)
  return tostring(value):gsub("[%c]", " ")
end

local function highlights()
  api.nvim_set_hl(0, "LspToolsOutlineCurrent", { default = true, link = "Visual" })
end

local function width(s)
  local total = vim.o.columns
  local requested = config.width < 1 and math.floor(total * config.width) or config.width
  requested = math.floor(requested)
  local width = math.max(1, math.min(math.max(config.min_width, requested), config.max_width, total - 12))
  api.nvim_win_resize(s.win, width, -1, { anchor = "right" })
end

update_current = function(s)
  if not alive(s) then
    return
  end
  api.nvim_buf_clear_namespace(s.out, current_ns, 0, -1)
  if not fresh(s) or not valid(s.source) or api.nvim_win_get_buf(s.source) ~= s.buf then
    return
  end
  local node = model.current(s.doc.roots, api.nvim_win_get_cursor(s.source), s.include)
  while node do
    for row, entry in ipairs(s.rows or {}) do
      if entry.node.key == node.key then
        api.nvim_buf_set_extmark(s.out, current_ns, row - 1, 0, {
          line_hl_group = "LspToolsOutlineCurrent",
          priority = current_line_priority,
        })
        if config.follow_cursor and api.nvim_get_current_win() == s.source then
          api.nvim_win_set_cursor(s.win, { row, 0 })
        end
        return
      end
    end
    node = node.parent
  end
end

render = function(s)
  if not alive(s) then
    return
  end
  local entry = selected_entry(s)
  local selected = entry and entry.node.key
  local context = { bufnr = s.buf, filetype = source_filetype(s) }
  local initial_mode = config.mode_by_filetype[context.filetype] or config.mode
  local mode, include, label = filters.view(context, initial_mode, s.doc and s.doc.mode)
  s.rows = s.doc and model.rows(s.doc.roots, s.doc.folds, include) or {}
  s.mode, s.include = mode, include
  local lines, marks = {}, {}
  for _, entry in ipairs(s.rows) do
    local node = entry.node
    local kind = vim.lsp.protocol.SymbolKind[node.kind] or "Unknown"
    local glyph, hl = require("lsp-tools.symbols.icons").get(kind, config.icons)
    local prefix = string.rep(" ", config.indent * entry.depth)
    local text = prefix .. (glyph ~= "" and (glyph .. " ") or "") .. clean(node.name)
    local detail = mode ~= "compact" and node.detail ~= "" and "  " .. clean(node.detail) or ""
    lines[#lines + 1] = text .. detail
    marks[#marks + 1] = { #prefix, #text, hl }
  end
  if #lines == 0 and not s.status then
    local message = "No symbols"
    if s.doc and #s.doc.roots > 0 and mode ~= "all" then
      local key = (s.bindings.actions.mode or {})[1]
      message = key and "No matches · " .. require("lsp-tools.ui.keymaps").label(key) .. " next" or "No matches"
    end
    lines = { message }
  end
  panel.write(s, lines)
  api.nvim_buf_clear_namespace(s.out, ns, 0, -1)
  local restored
  for row, mark in ipairs(marks) do
    api.nvim_buf_set_extmark(s.out, ns, row - 1, mark[1], { end_col = mark[2], hl_group = mark[3] })
    if #lines[row] > mark[2] then
      api.nvim_buf_set_extmark(s.out, ns, row - 1, mark[2], { end_col = #lines[row], hl_group = "Comment" })
    end
    if s.rows[row].node.key == selected then
      restored = s.rows[row]
      api.nvim_win_set_cursor(s.win, { row, 0 })
    end
  end
  local name = s.buf and vim.fn.fnamemodify(api.nvim_buf_get_name(s.buf), ":t") or ""
  s.footer:update({ left = s.status or label, right = name })
  update_current(s)
  update_preview(s)
  return restored
end

refresh = function(s, jump_key)
  if not alive(s) or not s.buf or not api.nvim_buf_is_loaded(s.buf) then
    return
  end
  cancel(s)
  local client = document_symbols.select_client(s.buf, config, s.doc and s.doc.client_id)
  if not client then
    s.doc = nil
    s.status = "No symbol provider"
    render(s)
    return
  end
  local buf = s.buf
  local snapshot = document_symbols.snapshot(buf)
  local pending = { snapshot = snapshot, client = client, jump_key = jump_key }
  s.status = "Loading"
  render(s)
  local function finish(_, response)
    if s.pending ~= pending then
      return
    end
    s.pending = nil
    if not alive(s) or s.buf ~= buf or not document_symbols.is_current(snapshot, client) then
      return
    end
    local err = response.error
    if err then
      s.doc = nil
      local message = type(err) == "table" and err.message or err
      if response.failure == "timeout" then
        message = message .. " (r: retry)"
      elseif response.failure == "send" then
        message = "Request failed"
      end
      s.status = clean(message)
    else
      local old = s.doc or s.docs[buf]
      local ok, roots =
        pcall(model.normalize, response.result or {}, snapshot.lines, client.offset_encoding, snapshot.uri)
      s.doc = {
        roots = ok and roots or {},
        tick = snapshot.tick,
        uri = snapshot.uri,
        client_id = client.id,
        folds = old and old.folds or {},
        mode = old and old.mode,
      }
      s.docs[buf] = s.doc
      s.status = nil
      if not ok then
        s.status = "Invalid symbol response"
      end
    end
    local entry = render(s)
    if
      entry
      and pending.jump_key
      and api.nvim_get_current_win() == s.win
      and fresh(s)
      and unambiguous_key(s, entry) == pending.jump_key
    then
      jump(s, entry.node.position)
    end
  end
  document_symbols.start(snapshot, client, {
    timeout = config.request_timeout,
    on_start = function(token)
      pending.cancel = token.cancel
      s.pending = pending
    end,
  }, finish)
end

local function queue(s)
  cancel(s)
  update_preview(s)
  s.debounce_timer:start(config.debounce, function()
    refresh(s)
  end)
end

local function track(s, win)
  local buf = source(win)
  if not buf then
    return
  end
  s.source = win
  s.source_options = source_options(win)
  if s.buf ~= buf then
    cancel(s)
    s.buf, s.doc, s.status = buf, s.docs[buf], nil
    render(s)
    refresh(s)
  elseif not fresh(s) and not s.pending then
    queue(s)
  else
    update_current(s)
  end
end

close = function(s, native_close)
  if not s or s.closed then
    return
  end
  s.closed = true
  preview.close(s)
  if s.bindings then
    s.bindings:close_help()
  end
  if s.footer then
    s.footer:close()
  end
  sessions[s.tab] = nil
  if not next(sessions) and group then
    api.nvim_del_augroup_by_id(group)
    group = nil
  end
  cancel(s)
  s.debounce_timer:close()
  local focused = api.nvim_get_current_win() == s.win
  if not native_close then
    s.split:close()
  end
  if focused and valid(s.source) then
    api.nvim_set_current_win(s.source)
  end
end

jump = function(s, position)
  if not valid(s.source) or api.nvim_win_get_buf(s.source) ~= s.buf then
    s.source = nil
    for _, win in ipairs(api.nvim_tabpage_list_wins(s.tab)) do
      if win ~= s.win and api.nvim_win_get_buf(win) == s.buf then
        s.source = win
        break
      end
    end
    if not s.source then
      s.source = api.nvim_open_win(s.buf, false, { split = "left", win = s.win })
      set_options(s.source, s.source_options)
    end
  end
  api.nvim_set_current_win(s.source)
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(s.source, position)
  vim.cmd("normal! zv")
  update_current(s)
end

local function navigate(s)
  local entry = selected_entry(s)
  if fresh(s) then
    if entry then
      jump(s, entry.node.position)
    end
    return
  end
  local key = unambiguous_key(s, entry)
  local pending = current_request(s)
  if pending then
    pending.jump_key = key
  else
    refresh(s, key)
  end
end

local function fold(s, action)
  if not s.doc then
    return
  end
  local row = api.nvim_win_get_cursor(s.win)[1]
  local entry = s.rows[row]
  if not entry then
    return
  end
  local key = entry.node.key
  if action == "toggle" then
    if not entry.children then
      return
    end
    s.doc.folds[key] = not s.doc.folds[key]
  elseif action == "close" then
    if entry.children and not s.doc.folds[key] then
      s.doc.folds[key] = true
    elseif entry.parent then
      for index, item in ipairs(s.rows) do
        if item.node == entry.parent then
          api.nvim_win_set_cursor(s.win, { index, 0 })
          break
        end
      end
    end
  elseif action == "open" then
    if entry.children and s.doc.folds[key] then
      s.doc.folds[key] = nil
    elseif entry.children then
      api.nvim_win_set_cursor(s.win, { math.min(row + 1, #s.rows), 0 })
    end
  end
  render(s)
end

local function fold_all(s, folded)
  if not s.doc then
    return
  end

  local function walk(nodes)
    for _, node in ipairs(nodes) do
      s.doc.folds[node.key] = folded
      walk(node.children)
    end
  end

  walk(s.doc.roots)
  render(s)
end

function M.open(opts)
  if not config then
    return
  end
  opts = opts or {}
  local tab = api.nvim_get_current_tabpage()
  local s = sessions[tab]
  if s and alive(s) then
    if opts.focus ~= false then
      api.nvim_set_current_win(s.win)
    end
    return s.win
  end
  local original = api.nvim_get_current_win()
  local buf = source(original)
  if not buf then
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      if source(win) then
        original, buf = win, source(win)
        break
      end
    end
  end
  if not buf then
    plugin_context:notify("Open a source file first", vim.log.levels.INFO, { title = "LSP Outline" })
    return
  end
  watch()
  s = {
    tab = tab,
    source = original,
    buf = buf,
    docs = {},
    rows = {},
    debounce_timer = timer.new(),
    source_options = source_options(original),
  }
  s.split = split.open({
    context = plugin_context,
    config = { split = "right", win = -1, width = 30 },
    buf_options = { swapfile = false, filetype = "lsp-tools-outline" },
    win_options = window_options,
    fallback = function()
      return s.buf, s.source_options
    end,
    on_close = function()
      close(s, true)
    end,
  })
  local win, out = s.split.win, s.split.buf
  s.win, s.out = win, out
  width(s)
  s.footer = footer.attach(win, { context = plugin_context })
  sessions[tab] = s
  s.bindings = require("lsp-tools.ui.keymaps").new(out, vim.tbl_extend("force", {}, config, opts))
  s.bindings:map("help", "<LocalLeader>?", function()
    s.bindings:show_help(s.win)
  end, "Show key bindings")
  s.bindings:map("jump", "<CR>", function()
    navigate(s)
  end, "Jump to symbol")
  s.bindings:map("preview", "<Tab>", function()
    return preview.open(s, preview_node(s))
  end, "Preview selected symbol once")
  s.bindings:map("toggle_preview", "P", function()
    if s.preview_follow then
      return preview.close(s)
    end
    return preview.open(s, preview_node(s), true)
  end, "Toggle persistent symbol preview")
  s.bindings:map("toggle_fold", { "l", "za" }, function()
    fold(s, "toggle")
  end, "Toggle symbol fold")
  s.bindings:map("collapse", { "h", "zc", "<LocalLeader>h" }, function()
    fold(s, "close")
  end, "Collapse symbol or select parent")
  s.bindings:map("expand", { "zo", "<LocalLeader>l" }, function()
    fold(s, "open")
  end, "Expand symbol or select first child")
  s.bindings:map("collapse_all", "zM", function()
    fold_all(s, true)
  end, "Collapse all symbols")
  s.bindings:map("expand_all", "zR", function()
    fold_all(s, nil)
  end, "Expand all symbols")
  s.bindings:map("refresh", "<LocalLeader>r", function()
    refresh(s)
  end, "Refresh symbols")
  s.bindings:map("mode", "m", function()
    if s.doc then
      s.doc.mode = filters.next_mode(source_filetype(s), s.mode)
      render(s)
    end
  end, "Cycle outline modes")
  s.bindings:map("close_preview", "<Esc>", function()
    if not preview.close(s) then
      close(s)
    end
  end, "Close preview or outline")
  s.bindings:map("close", "<LocalLeader>q", function()
    close(s)
  end, "Close outline")
  s.bindings:apply()
  refresh(s)
  if opts.focus == true or opts.focus == nil and config.focus_on_open then
    api.nvim_set_current_win(win)
  end
  return win
end

function M.close()
  close(sessions[api.nvim_get_current_tabpage()])
end
function M.toggle()
  local s = sessions[api.nvim_get_current_tabpage()]
  if s and alive(s) then
    close(s)
  else
    return M.open()
  end
end

function M.disable()
  config = nil
  local active = vim.tbl_values(sessions)
  for _, s in ipairs(active) do
    close(s)
  end
  if group then
    api.nvim_del_augroup_by_id(group)
    group = nil
  end
end

function M.setup(opts)
  local next_config = require("lsp-tools.config").tool("outline", opts or {})
  M.disable()
  if next_config.enabled == false then
    return
  end
  config = next_config
  highlights()
end

watch = function()
  if group then
    return
  end
  highlights()
  group = api.nvim_create_augroup("LspToolsOutline", { clear = true })
  api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      local s = sessions[api.nvim_get_current_tabpage()]
      if s and alive(s) then
        track(s, api.nvim_get_current_win())
      end
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      local s = sessions[api.nvim_get_current_tabpage()]
      if s and api.nvim_get_current_win() == s.win then
        preview.close(s)
        if s.pending then
          s.pending.jump_key = nil
        end
      end
    end,
  })
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = group,
    callback = function()
      local s = sessions[api.nvim_get_current_tabpage()]
      if not s or not alive(s) then
        return
      end
      local win = api.nvim_get_current_win()
      if win == s.source then
        update_current(s)
      elseif win == s.win then
        update_preview(s)
      end
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP", "BufFilePost", "LspAttach", "LspDetach" }, {
    group = group,
    callback = function(event)
      local provider_changed = event.event == "LspAttach" or event.event == "LspDetach"
      for _, s in pairs(sessions) do
        if s.buf == event.buf and (provider_changed or not current_request(s)) then
          queue(s)
        end
      end
    end,
  })
  api.nvim_create_autocmd({ "WinClosed", "BufWipeout", "TabClosed" }, {
    group = group,
    callback = function()
      vim.schedule(function()
        for _, s in pairs(sessions) do
          if not alive(s) or not api.nvim_tabpage_is_valid(s.tab) or not api.nvim_buf_is_valid(s.out) then
            close(s)
          elseif s.preview and not s.preview.view:valid() then
            preview.close(s)
          elseif s.buf and not api.nvim_buf_is_valid(s.buf) then
            cancel(s)
            s.buf, s.doc, s.status = nil, nil, "Source closed"
            render(s)
          end
        end
      end)
    end,
  })
  api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      for _, s in pairs(sessions) do
        if alive(s) then
          width(s)
          update_preview(s, true)
        end
      end
    end,
  })
  api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
  require("lsp-tools.ui.icons").watch(group, function()
    for _, s in pairs(sessions) do
      render(s)
    end
  end)
end

return M
