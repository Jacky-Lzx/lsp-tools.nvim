local M = {}
local clip = require("base_tools.text").clip
local panel = require("lsp-tools.panel")
local request = require("lsp-tools.request")
local keymaps = require("lsp-tools.keymaps")
local recorder = require("lsp-tools.inspect.recorder")
local views = require("lsp-tools.inspect.views")
local server_status = require("lsp-tools.servers.status")
local ns = vim.api.nvim_create_namespace("LspToolsInspect")
local enabled = false
local config = { width = 0.7, height = 0.65, wrap = true }
local sessions = {}

local function float_layout()
  local function size(value, available)
    return math.max(1, math.min(available, math.floor(value <= 1 and available * value or value)))
  end
  local width = size(config.width, vim.o.columns - 2)
  local height = size(config.height, vim.o.lines - vim.o.cmdheight - 2)
  return {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " LSP Inspect ",
    title_pos = "center",
  }
end

local function snapshot_clients(buf, view)
  local capabilities = not view or view == "providers"
  local workspaces = not view or view == "servers"
  local requests = not view or view == "requests"
  local clients = vim.lsp.get_clients({ bufnr = buf, _uninitialized = view ~= nil and not capabilities })
  table.sort(clients, function(a, b)
    return a.id < b.id
  end)
  local result = {}
  for _, client in ipairs(clients) do
    local info = {
      id = client.id,
      name = client.name,
      root = client.root_dir or (client.config or {}).root_dir,
      encoding = client.offset_encoding,
      initialized = client.initialized,
      workspaces = {},
      methods = {},
      pending = {},
    }
    if type(info.root) ~= "string" then
      info.root = nil
    end
    if workspaces then
      for _, folder in ipairs(client.workspace_folders or {}) do
        info.workspaces[#info.workspaces + 1] = folder.uri
      end
    end
    if capabilities then
      for _, method in ipairs(views.methods) do
        info.methods[method[2]] = client:supports_method(method[2], buf)
      end
    end
    if requests then
      for id, pending in pairs(client.requests or {}) do
        if pending.bufnr == buf then
          info.pending[#info.pending + 1] = { id = id, method = pending.method, status = pending.type }
        end
      end
      table.sort(info.pending, function(a, b)
        return a.id < b.id
      end)
    end
    result[#result + 1] = info
  end
  return result
end

function M.snapshot(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local servers = server_status.snapshot(buf)
  return {
    buf = buf,
    servers = servers,
    clients = snapshot_clients(buf),
    outcomes = request.history(buf),
    lifecycle = recorder.history(buf),
  }
end

local function hint_chunks(hints, mode)
  local chunks, width = {}, 0
  for _, hint in ipairs(hints) do
    local label = hint.key
    if not label or mode == "full" or (mode == "active" and hint.active) then
      label = label and (label .. " " .. hint.label) or hint.label
    end
    local spacing = #chunks == 0 and " " or "  "
    chunks[#chunks + 1] = { spacing }
    chunks[#chunks + 1] = { label, hint.active and "Visual" or nil }
    width = width + #spacing + vim.fn.strdisplaywidth(label)
  end
  if #chunks == 0 then
    return false, 0
  end
  chunks[#chunks + 1] = { " " }
  return chunks, width + 1
end

local function render_footer(s, width, expanded)
  local pages, actions = {}, {}
  for _, page in ipairs(views.pages) do
    local key = s.bindings.actions["inspect_" .. page.name][1]
    if key or page == s.page then
      pages[#pages + 1] = { key = key and keymaps.label(key), label = page.label, active = page == s.page }
    end
  end
  local function action(name, label)
    local key = s.bindings.actions[name][1]
    if key and label then
      actions[#actions + 1] = { key = keymaps.label(key), label = label }
    end
  end
  action("inspect_details", expanded and s.page.collapse or s.page.expand)
  action("help", "key bindings")

  local left, left_width = hint_chunks(pages, "full")
  local right, right_width = hint_chunks(actions, "full")
  if left_width + right_width > width then
    right, right_width = hint_chunks(actions, "keys")
  end
  if left_width + right_width > width then
    left, left_width = hint_chunks(pages, "active")
  end
  if left_width + right_width > width then
    left = hint_chunks(pages, "keys")
  end
  s.float:set_border_labels({ bottom = { left = left, right = right } })
end

local function render(s)
  if not panel.alive(s) then
    return
  end
  local page, buf = s.page, s.ctx.buf
  local view, expanded = page.name, s.expanded[page.name]
  local width = vim.api.nvim_win_get_width(s.win)
  local data = { width = width }
  if view == "overview" or view == "servers" then
    data.servers = server_status.snapshot(buf)
  elseif view == "requests" then
    data.outcomes = request.history(buf)
    if expanded then
      data.lifecycle = recorder.history(buf)
    end
  end
  data.clients = snapshot_clients(buf, view)

  local name = vim.api.nvim_buf_get_name(buf)
  name = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]"
  local lines, highlights = views.render(view, data, clip(name, width, { side = "start" }), expanded)
  panel.write(s, lines)
  vim.api.nvim_buf_clear_namespace(s.out, ns, 0, -1)
  for _, span in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(s.out, ns, span[1], span[2], { end_col = span[3], hl_group = span[4] })
  end
  render_footer(s, width, expanded)
end

local function select_page(s, page)
  local changed = s.page ~= page
  s.page = page
  render(s)
  if changed and panel.alive(s) then
    vim.api.nvim_win_set_cursor(s.win, { 1, 0 })
  end
end

function M.open(opts)
  if not enabled then
    return false
  end
  opts = opts or {}
  local wrap = opts.wrap
  vim.validate("wrap", wrap, "boolean", true)
  local page = opts.view == nil and views.pages[1]
    or vim.iter(views.pages):find(function(candidate)
      return candidate.name == opts.view
    end)
  assert(page, "Unknown LSP Inspect view: " .. tostring(opts.view))
  local existing = panel.get("inspect")
  if existing and vim.api.nvim_get_current_win() == existing.win then
    if wrap ~= nil then
      vim.wo[existing.win][0].wrap = wrap
    end
    select_page(existing, page)
    return existing
  end
  local ctx
  if vim.bo.buftype == "" then
    ctx = request.context()
  elseif vim.bo.filetype == "checkhealth" then
    local alternate = vim.fn.bufnr("#")
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      if buf == alternate and vim.bo[buf].buftype == "" then
        ctx = request.context(win)
        break
      end
    end
  end
  if not ctx then
    vim.notify("Open a source buffer to inspect LSP providers", vim.log.levels.INFO, { title = "LspTools inspect" })
    return false
  end
  if wrap == nil then
    wrap = config.wrap
  end
  local s = panel.open("inspect", ctx, {
    keymap = opts.keymap or config.keymap,
    keymaps = opts.keymaps or config.keymaps,
    key_prefix = opts.key_prefix or config.key_prefix,
    float = float_layout(),
    focus = opts.focus ~= false,
    win_options = { wrap = wrap },
  })
  s.page, s.expanded = page, {}
  sessions[s] = true
  s.on_close = function()
    sessions[s] = nil
  end
  local function map(lhs, fn, desc)
    return s.bindings:legacy(lhs, fn, desc, "inspect")
  end
  for i, candidate in ipairs(views.pages) do
    s.bindings:map("inspect_" .. candidate.name, tostring(i), function()
      select_page(s, candidate)
    end, "Show " .. candidate.label)
  end
  s.bindings:map("inspect_details", "<Tab>", function()
    if s.page.expand then
      local view = s.page.name
      s.expanded[view] = not s.expanded[view]
      render(s)
    end
  end, "Toggle view details")
  s.bindings:map("inspect_wrap", "<M-z>", function()
    vim.wo[s.win][0].wrap = not vim.wo[s.win].wrap
  end, "Toggle line wrapping")
  map("r", function()
    render(s)
  end)
  map("b", function()
    panel.source(s, true)
  end)
  map("y", function()
    vim.fn.setreg('"', table.concat(vim.api.nvim_buf_get_lines(s.out, 0, -1, false), "\n"))
  end)
  map("l", function()
    if panel.source(s, false) then
      vim.cmd.edit(vim.fn.fnameescape(vim.lsp.log.get_filename()))
    end
  end)
  s.bindings:apply()
  vim.api.nvim_create_autocmd({ "LspAttach", "LspDetach" }, {
    group = s.group,
    buffer = s.ctx.buf,
    callback = function()
      vim.schedule(function()
        render(s)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = s.group,
    callback = function()
      if vim.tbl_contains(vim.v.event.windows, s.win) then
        render(s)
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = s.group,
    callback = function()
      if panel.alive(s) then
        s.float:update(float_layout())
        render(s)
      end
    end,
  })
  render(s)
  return s
end

function M.disable()
  enabled = false
  recorder.disable()
  for s in pairs(vim.tbl_extend("force", {}, sessions)) do
    panel.close(s)
  end
end

local setup_defaults = vim.deepcopy(config)

function M.setup(opts)
  M.disable()
  config = vim.tbl_extend("force", vim.deepcopy(setup_defaults), vim.deepcopy(opts or {}))
  enabled = true
  recorder.setup()
end

return M
