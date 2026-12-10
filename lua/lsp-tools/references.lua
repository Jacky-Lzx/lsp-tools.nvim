local M = {}
local plugin_context = require("lsp-tools.context")

local timer = require("base_tools.timer")
local request = require("lsp-tools.lsp.request")
local DocumentHighlightKind = require("vim.lsp.protocol").DocumentHighlightKind
local method = "textDocument/documentHighlight"
local namespace = vim.api.nvim_create_namespace("lsp-tools.references")
local highlight_groups = {
  [DocumentHighlightKind.Text] = "LspReferenceText",
  [DocumentHighlightKind.Read] = "LspReferenceRead",
  [DocumentHighlightKind.Write] = "LspReferenceWrite",
}
local config
local state, group

local function clear()
  local old = state
  state = nil
  if not old then
    return
  end

  old.timer:close()
  if old.pending then
    old.pending.cancel()
  end
  if vim.api.nvim_buf_is_valid(old.buf) then
    vim.api.nvim_buf_clear_namespace(old.buf, namespace, 0, -1)
  end
end

local function before(a, b)
  return a[1] < b[1] or a[1] == b[1] and a[2] < b[2]
end

local function current_index(token, cursor)
  for i, item in ipairs(token.items) do
    if not before(cursor, item.from) and before(cursor, item.to) then
      return i
    end
  end
end

local function allowed()
  local mode = vim.api.nvim_get_mode().mode
  return config ~= nil
    and vim.bo.buftype == ""
    and (mode == "n" or mode:match("^ni") ~= nil or mode:match("^[ic]") ~= nil)
end

local function valid(token, cursor)
  return state == token
    and allowed()
    and vim.api.nvim_win_is_valid(token.win)
    and vim.api.nvim_get_current_win() == token.win
    and vim.api.nvim_win_get_buf(token.win) == token.buf
    and vim.api.nvim_buf_get_changedtick(token.buf) == token.tick
    and (not cursor or vim.deep_equal(vim.api.nvim_win_get_cursor(token.win), token.pos))
end

local function notify(message)
  if config.notify_end then
    plugin_context:notify(message, vim.log.levels.INFO, { title = "LSP References" })
  end
end

local function jump(token, count, wrap, endpoint)
  local index = current_index(token, vim.api.nvim_win_get_cursor(token.win))
  if not index then
    notify("No reference at the cursor")
    return false
  end

  local start = index
  if endpoint == "first" then
    start = 1
  elseif endpoint == "last" then
    start = #token.items
  end
  local target = start + count
  if wrap then
    target = (target - 1) % #token.items + 1
  end

  if not token.items[target] then
    notify("No more references")
    return false
  end

  if target == index then
    return true
  end

  if config.jumplist then
    vim.cmd.normal({ "m`", bang = true })
  end

  vim.api.nvim_win_set_cursor(token.win, token.items[target].from)

  if config.foldopen then
    vim.cmd.normal({ "zv", bang = true })
  end

  return true
end

local function add(token, highlights, encoding)
  for _, item in ipairs(highlights or {}) do
    -- A broken range from one client must not hide valid results from another.
    local ok, reference = pcall(function()
      local range = item.range

      local function position(pos)
        local line = vim.api.nvim_buf_get_lines(token.buf, pos.line, pos.line + 1, false)[1]
        assert(line, "Invalid highlight line")

        return { pos.line + 1, vim.str_byteindex(line, encoding, pos.character, false) }
      end

      local kind = item.kind
      return {
        from = position(range.start),
        to = position(range["end"]),
        kind = highlight_groups[kind] and kind or DocumentHighlightKind.Text,
      }
    end)

    if ok and before(reference.from, reference.to) then
      token.items[#token.items + 1] = reference
    end
  end
end

local function finish(token)
  if not valid(token, true) then
    if state == token then
      clear()
    end
    return
  end
  token.ready = true
  table.sort(token.items, function(a, b)
    if vim.deep_equal(a.from, b.from) then
      return before(a.to, b.to)
    end
    return before(a.from, b.from)
  end)
  local items = {}
  for _, item in ipairs(token.items) do
    local last = items[#items]
    if last and vim.deep_equal(last.from, item.from) and vim.deep_equal(last.to, item.to) then
      last.kind = math.max(last.kind, item.kind)
    else
      items[#items + 1] = item
    end
  end
  token.items = items
  for _, item in ipairs(items) do
    vim.api.nvim_buf_set_extmark(token.buf, namespace, item.from[1] - 1, item.from[2], {
      end_row = item.to[1] - 1,
      end_col = item.to[2],
      hl_group = highlight_groups[item.kind],
      priority = vim.hl.priorities.user,
    })
  end
  if token.endpoint or (token.count and token.count ~= 0) then
    jump(token, token.count, token.wrap, token.endpoint)
  end
end

local function start_request(token)
  if token.started then
    return
  end

  if not valid(token, true) then
    if state == token then
      clear()
    end
    return
  end

  token.started = true
  token.timer:close()
  local clients = vim.lsp.get_clients({ bufnr = token.buf, method = method })
  if #clients == 0 then
    if token.count then
      notify("No language server supports document highlights in this buffer")
    end

    clear()
    return
  end

  request.start({
    buf = token.buf,
    method = method,
    clients = clients,
    timeout = config.request_timeout,
    params = function(client)
      return vim.lsp.util.make_position_params(token.win, client.offset_encoding)
    end,

    on_start = function(pending)
      token.pending = pending
    end,

    on_result = function(response)
      if not valid(token, true) then
        if state == token then
          clear()
        end
      elseif not response.error then
        add(token, response.result, response.client.offset_encoding or "utf-16")
      end
    end,
  }, function()
    token.pending = nil
    finish(token)
  end)
end

local function context()
  return {
    buf = vim.api.nvim_get_current_buf(),
    win = vim.api.nvim_get_current_win(),
    tick = vim.api.nvim_buf_get_changedtick(0),
    pos = vim.api.nvim_win_get_cursor(0),
    items = {},
    timer = timer.new(),
  }
end

local function refresh()
  if state and valid(state, not state.ready) then
    if not state.ready or current_index(state, vim.api.nvim_win_get_cursor(0)) then
      return
    end
  end

  clear()

  if not allowed() or #vim.lsp.get_clients({ bufnr = 0, method = method }) == 0 then
    return
  end

  state = context()

  local token = state
  token.timer:start(config.debounce, function()
    start_request(token)
  end)
end

---Jump between the current symbol's document highlights. Requests are asynchronous.
---@param destination? integer|"first"|"last" A signed count or an absolute endpoint.
---@param opts? {wrap?: boolean}
---@return boolean accepted Whether the jump was made or queued.
function M.jump(destination, opts)
  destination = destination or 1
  local endpoint = (destination == "first" or destination == "last") and destination or nil
  assert(
    endpoint or (type(destination) == "number" and destination % 1 == 0),
    "reference destination must be an integer, 'first', or 'last'"
  )
  local count = endpoint and 0 or destination

  if (not endpoint and count == 0) or not allowed() then
    return false
  end

  local wrap = opts and opts.wrap
  if wrap == nil then
    wrap = config.wrap
  end

  if state and valid(state, false) then
    if state.ready and current_index(state, vim.api.nvim_win_get_cursor(0)) then
      return jump(state, count, wrap, endpoint)
    elseif not state.ready and vim.deep_equal(state.pos, vim.api.nvim_win_get_cursor(0)) then
      if endpoint then
        state.endpoint, state.count = endpoint, 0
      else
        state.count = (state.count or 0) + count
      end
      state.wrap = wrap
      if not state.started then
        start_request(state)
      end

      return true
    end
  end

  clear()

  state = context()
  state.count, state.wrap, state.endpoint = count, wrap, endpoint
  start_request(state)

  return true
end

function M.disable()
  config = nil
  if group then
    vim.api.nvim_clear_autocmds({ group = group })
  end

  clear()
end

function M.setup(opts)
  local next_config = require("lsp-tools.config").tool("references", opts or {})

  M.disable()

  config = next_config

  group = vim.api.nvim_create_augroup("LspToolsReferences", { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufEnter", "WinEnter", "ModeChanged", "LspAttach" }, {
    group = group,
    callback = refresh,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group,
    callback = function()
      clear()
      refresh()
    end,
  })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave", "BufWipeout", "LspDetach" }, {
    group = group,
    callback = function(event)
      if state and state.buf == event.buf then
        clear()
      end

      if event.event == "LspDetach" then
        vim.schedule(function()
          if config == next_config then
            refresh()
          end
        end)
      end
    end,
  })

  refresh()
end

return M
