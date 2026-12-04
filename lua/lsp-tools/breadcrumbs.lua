local M = {}

local api = vim.api
local timer = require("base_tools.timer")
local document_symbols = require("lsp-tools.lsp.document_symbols")
local filters = require("lsp-tools.outline.filters")
local model = require("lsp-tools.outline.model")
local config
local documents, windows = {}, {}
local expression = "%{%v:lua.require'lsp-tools'.breadcrumbs()%}"
local namespace = api.nvim_create_namespace("lsp-tools.breadcrumbs")

local function source(win)
  if not api.nvim_win_is_valid(win) or api.nvim_win_get_config(win).relative ~= "" then
    return
  end

  local buf = api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype == "" and api.nvim_buf_is_loaded(buf) then
    return buf
  end
end

local function cancel(doc)
  local pending = doc.pending
  doc.pending = nil

  if pending then
    pending.cancel()
  end
end

local function redraw()
  vim.cmd("redrawstatus")
end

local function clear(buf, doc)
  doc.roots = nil
  if api.nvim_buf_is_loaded(buf) then
    api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  end
end

-- Keep the previous snapshot usable while a new document-symbol request is
-- debounced/in flight. Extmarks follow edits, including changes before a scope.
local function track(buf, nodes)
  for _, node in ipairs(nodes) do
    local a, b = node.range[1], node.range[2]
    node.mark = api.nvim_buf_set_extmark(buf, namespace, a[1] - 1, a[2], {
      end_row = b[1] - 1,
      end_col = b[2],
      right_gravity = true,
      end_right_gravity = false,
      invalidate = true,
      strict = false,
    })
    track(buf, node.children)
  end
end

local function ranges(buf, nodes)
  for _, node in ipairs(nodes) do
    local mark = api.nvim_buf_get_extmark_by_id(buf, namespace, node.mark, { details = true })
    local details = mark[3]
    if details and not details.invalid then
      node.range = { { mark[1] + 1, mark[2] }, { details.end_row + 1, details.end_col } }
    else
      node.range = { { 1, 0 }, { 1, 0 } }
    end
    ranges(buf, node.children)
  end
end

local function readable(buf, doc)
  return doc
    and doc.roots
    and api.nvim_buf_is_loaded(buf)
    and doc.uri == vim.uri_from_bufnr(buf)
    and document_symbols.is_attached(buf, doc.client)
end

local function refresh(buf, doc)
  if not config or documents[buf] ~= doc or not api.nvim_buf_is_loaded(buf) then
    return
  end

  cancel(doc)

  local client = document_symbols.select_client(buf, config, doc.client)
  if client ~= doc.client then
    clear(buf, doc)
  end

  doc.client = client
  redraw()

  if not client then
    return
  end

  local snapshot = document_symbols.snapshot(buf)
  local function finish(pending, response)
    if documents[buf] ~= doc or doc.pending ~= pending then
      return
    end

    doc.pending = nil

    if not config or not document_symbols.is_current(snapshot, client) then
      return
    end

    if not response.error then
      local ok, roots =
        pcall(model.normalize, response.result or {}, snapshot.lines, client.offset_encoding, snapshot.uri)
      if ok then
        clear(buf, doc)
        track(buf, roots)
        doc.roots, doc.uri, doc.range_tick = roots, snapshot.uri, snapshot.tick
      else
        clear(buf, doc)
      end
    else
      clear(buf, doc)
    end

    redraw()
  end

  document_symbols.start(snapshot, client, {
    timeout = config.request_timeout,
    on_start = function(pending)
      doc.pending = pending
    end,
  }, finish)
end

local function queue(buf, doc, invalidate)
  cancel(doc)
  if invalidate then
    clear(buf, doc)
  end

  if not document_symbols.select_client(buf, config, doc.client) then
    doc.debounce:cancel()
    clear(buf, doc)
    doc.client = nil
    redraw()
    return
  end

  redraw()

  doc.debounce:start(config.debounce, function()
    refresh(buf, doc)
  end)
end

local function restore(win)
  if api.nvim_win_is_valid(win) and vim.wo[win].winbar == expression then
    vim.wo[win].winbar = windows[win]
  end

  windows[win] = nil
end

local function scan()
  if not config then
    return
  end

  local visible = {}
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = source(win)
    if not buf and windows[win] ~= nil then
      restore(win)
    end

    if buf then
      visible[buf] = true
      -- Existing winbar providers keep ownership of their window.
      if config.winbar and windows[win] == nil and (vim.wo[win].winbar == "" or vim.wo[win].winbar == expression) then
        -- Splits inherit the source window's expression.
        windows[win] = ""
        vim.wo[win].winbar = expression
      end

      if not documents[buf] then
        local doc = { debounce = timer.new() }
        documents[buf] = doc
        refresh(buf, doc)
      end
    end
  end

  for buf, doc in pairs(documents) do
    if not visible[buf] then
      doc.debounce:close()
      cancel(doc)
      clear(buf, doc)
      documents[buf] = nil
    end
  end

  for win in pairs(windows) do
    if not api.nvim_win_is_valid(win) then
      windows[win] = nil
    end
  end
end

local function target(win)
  return win or tonumber(vim.g.statusline_winid) or api.nvim_get_current_win()
end

---Read the outer-to-inner path without requests or UI mutations.
function M.get(win)
  if not config then
    return {}
  end
  win = target(win)
  local buf = source(win)
  local doc = buf and documents[buf]
  if not buf or not readable(buf, doc) then
    return {}
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  if doc.range_tick ~= tick then
    ranges(buf, doc.roots)
    doc.range_tick = tick
  end
  local include
  if config.mode ~= "all" then
    local _, sections = filters.view({ bufnr = buf, filetype = vim.bo[buf].filetype }, "sections")
    include = sections
  end
  local node = model.current(doc.roots, api.nvim_win_get_cursor(win), include)
  local path = {}
  while node do
    if not include or include(node) then
      table.insert(path, 1, { name = node.name, kind = node.kind })
    end
    node = node.parent
  end
  return path
end

local function escape(value)
  return (value:gsub("[%c]", " "):gsub("%%", "%%%%"))
end

---Return escaped statusline text for use in %{%...%} expressions.
function M.statusline(opts)
  if not config then
    return ""
  end

  opts = opts or {}
  local parts = {}
  for _, node in ipairs(M.get(opts.winid)) do
    local kind = vim.lsp.protocol.SymbolKind[node.kind] or "Unknown"
    local glyph, hl = require("lsp-tools.symbols.icons").get(kind, config.icons)
    local text = (opts.icons == false or glyph == "") and node.name or (glyph .. " " .. node.name)
    if opts.color ~= false and type(hl) == "string" and hl:match("^[@%w_.]+$") then
      text = "%#" .. hl .. "#" .. escape(text) .. "%*"
    else
      text = escape(text)
    end
    parts[#parts + 1] = text
  end
  return table.concat(parts, escape(config.separator))
end

function M.disable()
  config = nil
  pcall(api.nvim_del_augroup_by_name, "LspToolsBreadcrumbs")

  for buf, doc in pairs(documents) do
    doc.debounce:close()
    cancel(doc)
    clear(buf, doc)
  end

  documents = {}
  for win in pairs(windows) do
    restore(win)
  end

  redraw()
end

---Apply the validated options supplied by the plugin lifecycle.
function M.setup(opts)
  M.disable()

  config = opts

  local group = api.nvim_create_augroup("LspToolsBreadcrumbs", { clear = true })
  api.nvim_create_autocmd({ "BufWinEnter", "BufWinLeave", "WinEnter", "WinClosed", "BufWipeout" }, {
    group = group,
    callback = function()
      vim.schedule(scan)
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP", "BufFilePost", "LspAttach", "LspDetach" }, {
    group = group,
    callback = function(event)
      local doc = documents[event.buf]
      if doc then
        queue(event.buf, doc, not event.event:match("^TextChanged"))
      end
    end,
  })
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ColorScheme" }, {
    group = group,
    callback = function()
      local buf = api.nvim_get_current_buf()
      local doc = documents[buf]
      if doc and document_symbols.select_client(buf, config, doc.client) ~= doc.client then
        refresh(buf, doc)
      end

      redraw()
    end,
  })

  require("lsp-tools.ui.icons").watch(group, redraw)
  scan()
end

return M
