local M = {}

local config = require("lsp-tools.config")
local names = config.tools
local defaults = { code_actions = true, references = true, rename = true, outline = true, breadcrumbs = true }
local automatic = {
  references = "textDocument/documentHighlight",
  breadcrumbs = "textDocument/documentSymbol",
  lightbulb = "textDocument/codeAction",
  linked_editing = "textDocument/linkedEditingRange",
}

local lifecycle = require("base_tools.lifecycle")
local tools = {}
local hooks = {
  setup = function(module, opts)
    module.setup(opts)
  end,

  dispose = function(module)
    module.disable()
  end,
}
for _, name in ipairs(names) do
  tools[name] = lifecycle.new("lsp-tools." .. name, hooks)
end

local settings = config.settings
local automatic_group, activating

local function load(name)
  if not config.get("enabled", name) then
    return nil
  end

  return tools[name]:ensure()
end

local function call(name, method, ...)
  local module = load(name)
  if module then
    return module[method](...)
  end

  return false
end

local function pending_automatic()
  for name in pairs(automatic) do
    if config.get("enabled", name) and not tools[name]:peek() then
      return true
    end
  end
  return false
end

local function activate(buf)
  if activating or not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" or #vim.fn.win_findbuf(buf) == 0 then
    return
  end
  activating = true
  local ok, err = pcall(function()
    for _, name in ipairs(names) do
      local method = automatic[name]
      if
        method
        and config.get("enabled", name)
        and not tools[name]:peek()
        and #vim.lsp.get_clients({ bufnr = buf, method = method }) > 0
      then
        load(name)
      end
    end
  end)
  activating = false
  if not pending_automatic() and automatic_group then
    vim.api.nvim_del_augroup_by_id(automatic_group)
    automatic_group = nil
  end
  if not ok then
    error(err)
  end
end

local function watch_automatic()
  if automatic_group then
    vim.api.nvim_del_augroup_by_id(automatic_group)
    automatic_group = nil
  end
  if not pending_automatic() then
    return
  end
  automatic_group = vim.api.nvim_create_augroup("LspToolsAutomatic", { clear = true })
  -- Cursor checks also catch capabilities dynamically registered after LspAttach.
  -- Until then these checks allocate no timers, highlights or per-buffer sessions.
  vim.api.nvim_create_autocmd({ "LspAttach", "BufEnter", "CursorMoved", "CursorMovedI" }, {
    group = automatic_group,
    callback = function(ev)
      if ev.event == "LspAttach" then
        local group, buf = automatic_group, ev.buf
        vim.schedule(function()
          if automatic_group == group then
            activate(buf)
          end
        end)
        return
      end
      activate(ev.buf)
    end,
  })
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    activate(vim.api.nvim_win_get_buf(win))
  end
end

local function configure_tool(name, enabled, opts)
  local tool = tools[name]
  local cached = package.loaded["lsp-tools." .. name]
  if enabled then
    tool:configure(opts, cached)
    if name == "code_actions" then
      tool:ensure()
    end
  else
    tool:dispose(cached)
  end
  if name == "inspect" then
    local recorder = package.loaded["lsp-tools.inspect.recorder"]
    if enabled then
      require("lsp-tools.inspect.recorder").setup()
    elseif recorder then
      recorder.disable()
    end
  elseif name == "hover" then
    local float = package.loaded["lsp-tools.hover.float"]
    if enabled then
      require("lsp-tools.hover.float").setup(opts.float)
    elseif float then
      float.disable()
    end
  end
end

local function apply_configuration(candidate, previous, changed, opts)
  local servers = (
    opts.servers ~= nil
    or opts.server_activation ~= nil
    or opts.server_filetypes ~= nil
    or opts.server_provider ~= nil
  )
      and require("lsp-tools.servers")
    or nil
  local server_updates = servers
    and servers.prepare(
      opts.servers == nil and {} or opts.servers,
      opts.server_activation,
      opts.server_filetypes,
      opts.server_provider
    )
  local commands = require("lsp-tools.commands")
  local had_command = vim.api.nvim_get_commands({}).LspTools ~= nil
  commands.setup(M, candidate.enabled)

  local attempted = {}
  local ok, err = config.with_candidate(candidate, function()
    for _, name in ipairs(changed) do
      attempted[#attempted + 1] = name
      configure_tool(name, candidate.enabled[name], candidate.options[name])
    end
    watch_automatic()
    if servers then
      servers.apply(server_updates)
    end
  end)
  if not ok then
    local failures = {}
    local function restore(fn, ...)
      local restored, reason = pcall(fn, ...)
      if not restored then
        failures[#failures + 1] = tostring(reason)
      end
    end
    for i = #attempted, 1, -1 do
      local name = attempted[i]
      restore(configure_tool, name, previous.enabled[name], previous.options[name])
    end
    if had_command then
      restore(commands.setup, M, previous.enabled)
    else
      restore(commands.dispose)
    end
    restore(watch_automatic)
    if #failures > 0 then
      error(tostring(err) .. "\nCould not restore LSP configuration: " .. table.concat(failures, "\n"), 0)
    end
    error(err, 0)
  end
end

---Normalize the public boolean/table shorthand before configuring the shared store.
local function configure(opts, incremental)
  assert(opts == nil or type(opts) == "table", "lsp-tools: setup expects a table")
  opts = vim.deepcopy(opts or {})
  assert(
    opts.lua == nil or opts.lua == false,
    'lsp-tools: Lua libraries moved to lua-tools.nvim; move lua options to require("lua_tools").setup()'
  )
  local previous = settings:get()
  local patch = { enabled = {}, options = {}, ui = opts.ui }
  local changed = {}
  for _, name in ipairs(names) do
    local value = opts[name]
    assert(value == nil or type(value) == "boolean" or type(value) == "table", name .. " must be a boolean or table")
    if not incremental or value ~= nil then
      changed[#changed + 1] = name
      local on = value ~= nil and value ~= false and not (type(value) == "table" and value.enabled == false)
        or value == nil and defaults[name] == true
      patch.enabled[name] = on
      if on and type(value) == "table" then
        patch.options[name] = value
      elseif not incremental or previous.options[name] == nil then
        patch.options[name] = {}
      end
    end
  end
  local candidate = incremental and config.merge_update(previous, patch) or patch
  settings:configure(candidate, function(validated)
    apply_configuration(validated, previous, changed, opts)
  end)
  return M
end
---Configure all features from fresh defaults. Native server definitions remain native overlays.
function M.setup(opts)
  assert(vim.fn.has("nvim-0.13.0") == 1, "lsp-tools.nvim requires Neovim 0.13.0+")
  local result = configure(opts, false)
  require("lsp-tools.integrations.workspace").setup()
  return result
end

---Apply a partial feature/service update without resetting unrelated features.
function M.update(opts)
  return configure(opts, true)
end

function M.dispose()
  local workspace = package.loaded["lsp-tools.integrations.workspace"]
  if workspace then
    workspace.dispose()
  end
  if automatic_group then
    vim.api.nvim_del_augroup_by_id(automatic_group)
    automatic_group = nil
  end

  for _, name in ipairs(names) do
    tools[name]:dispose(package.loaded["lsp-tools." .. name])
  end

  for _, name in ipairs({ "hover.float", "inspect.recorder" }) do
    local module = package.loaded["lsp-tools." .. name]
    if module then
      module.disable()
    end
  end

  local servers = package.loaded["lsp-tools.servers"]
  if servers then
    servers.dispose()
  end

  require("lsp-tools.commands").dispose()

  settings:reset()
end

function M.configuration()
  local servers = package.loaded["lsp-tools.servers"]
  local configs, _, activation, _, hints, provider
  if servers then
    configs, _, activation, _, hints, provider = servers.configuration()
  end

  local snapshot = config.get()
  snapshot.servers = configs or {}
  snapshot.server_activation = activation or "eager"
  snapshot.server_filetypes = hints or {}
  snapshot.server_provider = provider
  return snapshot
end

---Inspect servers selected through setup without loading an interactive view.
---@param buf? integer
---@return table[]
function M.server_status(buf)
  if not package.loaded["lsp-tools.servers"] then
    return {}
  end
  return require("lsp-tools.servers.status").snapshot(buf)
end

---Render the enclosing symbol path as statusline or winbar text.
---@param opts? {winid?: integer, color?: boolean, icons?: boolean}
---@return string
function M.breadcrumbs(opts)
  local loaded = package.loaded["lsp-tools.breadcrumbs"]
  return loaded and loaded.statusline(opts) or ""
end

function M.register_outline_filters(filetype, spec)
  return require("lsp-tools.outline.filters").register(filetype, spec)
end

function M.open_outline(opts)
  return call("outline", "open", opts)
end

function M.toggle_outline()
  return call("outline", "toggle")
end

function M.close_outline()
  local loaded = package.loaded["lsp-tools.outline"]
  if loaded then
    loaded.close()
  end
end

---Request and preview all workspace edits before applying a rename.
---@param new_name? string
---@param opts? table
function M.rename(new_name, opts)
  return call("rename", "rename", new_name, opts)
end

---Cancel the active rename request or preview.
function M.cancel_rename()
  local loaded = package.loaded["lsp-tools.rename"]
  if loaded then
    loaded.cancel()
  end
end

---Jump between references to the symbol under the cursor in the current document.
---@param destination? integer|"first"|"last" A signed count or an absolute endpoint.
---@param opts? {wrap?: boolean}
function M.jump_reference(destination, opts)
  return call("references", "jump", destination, opts)
end

---Request code actions using Neovim's native range, context, and filter handling.
---@param opts? table
function M.code_action(opts)
  if config.get("enabled", "code_actions") then
    return load("code_actions").code_action(opts)
  end
  return vim.lsp.buf.code_action(opts)
end

---Handle a server's single-action window/showMessageRequest as a confirmation.
---Assign this function to the handler table for the servers that should use it.
---@param err lsp.ResponseError?
---@param params lsp.ShowMessageRequestParams
---@param ctx lsp.HandlerContext
---@return lsp.MessageActionItem|vim.NIL
function M.confirm_message_request(err, params, ctx)
  local thread, is_main = coroutine.running()
  local actions = params and params.actions
  local action = type(actions) == "table" and #actions == 1 and actions[1]
  local title = type(action) == "table" and action.title
  if
    err
    or not thread
    or is_main
    or type(title) ~= "string"
    or not title:match("%S")
    or title:find("[\r\n]")
    or type(params.message) ~= "string"
    or params.message == ""
  then
    return vim.lsp.handlers["window/showMessageRequest"](err, params, ctx)
  end

  require("base_tools.select").confirm({
    prompt = params.message,
    yes_label = title,
    no_label = "Cancel",
  }, function(accepted)
    vim.schedule(function()
      coroutine.resume(thread, accepted and action or vim.NIL)
    end)
  end)
  return coroutine.yield()
end

---Pin hover documentation in a searchable Markdown side window.
function M.hover(opts)
  return call("hover", "open", opts)
end

---Open the server's document link at the cursor, optionally falling back to a path opener.
function M.open_link(opts)
  return call("links", "open", opts)
end

---Inspect this buffer's clients, feature providers and recent request outcomes.
function M.inspect(opts)
  return call("inspect", "open", opts)
end

function M.call_hierarchy(opts)
  return call("hierarchy", "open", "call", opts)
end

function M.type_hierarchy(opts)
  return call("hierarchy", "open", "type", opts)
end

---Open a persistent location/result list; item positions use one-based rows and byte columns.
function M.results(items, opts)
  return call("results", "open", items, opts)
end
function M.results_history(opts)
  return call("results", "history", opts)
end
function M.diagnostics(opts)
  return call("results", "source", "diagnostics", opts, function()
    return load("diagnostics")
  end)
end
function M.close_results(id)
  local module = package.loaded["lsp-tools.results"]
  if module then
    module.close(id)
  end
end

function M.quickfix(opts)
  return call("results", "source", "qflist", opts)
end
function M.loclist(opts)
  return call("results", "source", "loclist", opts)
end

function M.locations(opts)
  return call("results", "source", "lsp", opts)
end
function M.from_picker(picker, opts)
  return call("results", "from_picker", picker, opts)
end

---Search LSP locations and symbols using selection-tools. Enable pickers in setup().
for _, kind in ipairs({
  "definitions",
  "declarations",
  "references",
  "implementations",
  "type_definitions",
  "symbols",
  "workspace_symbols",
}) do
  M["lsp_" .. kind] = function(opts)
    return call("pickers", "open", kind, opts)
  end
end

---Search diagnostics already received by Neovim; persistent diagnostics() is unchanged.
function M.pick_diagnostics(opts)
  return call("pickers", "open", "diagnostics", opts)
end

return M
