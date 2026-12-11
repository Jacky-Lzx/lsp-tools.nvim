-- Initialize native diagnostics before replacing the LSP client registry.
require("vim.lsp.diagnostic")
vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT or vim.fn.getcwd())
vim.opt.rtp:prepend(vim.env.SELECTION_TOOLS_DIR)
vim.opt.rtp:prepend(vim.env.GIT_TOOLS_DIR)
local original_clients, original_client = vim.lsp.get_clients, vim.lsp.get_client_by_id
local function run()
  local api = vim.api
  local tools = require("lsp-tools")
  tools.setup({
    code_actions = { request_timeout = vim.env.LSP_TOOLS_TUI == "1" and 500 or 80 },
    references = false,
    rename = false,
    outline = false,
    breadcrumbs = false,
  })
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".tex")
  local clients, requests, notices = {}, {}, {}
  vim.notify = function(message)
    notices[#notices + 1] = message
  end
  vim.lsp.get_clients = function()
    return clients
  end
  vim.lsp.get_client_by_id = function(id)
    for _, client in ipairs(clients) do
      if client.id == id then
        return client
      end
    end
  end
  local function client(id, encoding)
    local c = { id = id, name = "actions-" .. id, offset_encoding = encoding or "utf-16" }
    function c:supports_method(method)
      return method == "textDocument/codeAction"
    end
    function c:_provider_foreach() end
    function c:stop() end
    function c:request(method, params, callback, b)
      assert(method == "textDocument/codeAction")
      local call = { client = self, params = params, callback = callback, buf = b }
      requests[#requests + 1] = call
      return true, #requests
    end
    function c:cancel_request(id)
      requests[id].cancelled = true
    end
    function c:exec_cmd(command)
      self.executed = command.command
    end
    return c
  end
  local function reset()
    require("lsp-tools.code_actions.request").cancel()
    api.nvim_set_current_win(win)
    if vim.env.LSP_TOOLS_TUI == "1" then
      vim.cmd.stopinsert()
      coroutine.yield()
    end
    api.nvim_buf_set_lines(buf, 0, -1, false, { "😀 ciruit", "next" })
    api.nvim_win_set_cursor(win, { 1, 5 })
    clients = { client(11), client(12, "utf-8"), client(13) }
    requests, notices = {}, {}
  end
  local function reply(index, result, err)
    local r = requests[index]
    r.callback(err, result, {
      client_id = r.client.id,
      bufnr = r.buf,
      method = "textDocument/codeAction",
      params = r.params,
    })
  end
  local function action(title)
    return { title = title, kind = "quickfix", command = "fixture." .. title }
  end
  local function picker()
    return require("lsp-tools.ui.selection").current()
  end
  local original_all = vim.lsp.buf_request_all
  local function invoke(opts)
    local select = vim.ui.select
    tools.code_action(opts)
    assert(vim.lsp.buf_request_all == original_all, "native collector leaked")
    assert(vim.ui.select == select, "presentation override leaked")
  end
  local function wait(test, message)
    local start = vim.uv.hrtime()
    while not test() do
      assert((vim.uv.hrtime() - start) / 1e6 < 1000, message)
      if vim.env.LSP_TOOLS_TUI == "1" then
        coroutine.yield()
      else
        vim.wait(5)
      end
    end
  end
  local function frame(text)
    if vim.env.LSP_TOOLS_TUI ~= "1" then
      return
    end
    vim.cmd.redraw()
    local screen = {}
    for row = 1, vim.o.lines do
      local cells = {}
      for col = 1, vim.o.columns do
        cells[#cells + 1] = vim.fn.screenstring(row, col)
      end
      screen[#screen + 1] = table.concat(cells)
    end
    assert(table.concat(screen, "\n"):find(text, 1, true), "terminal frame missing: " .. text)
    coroutine.yield()
  end
  reset()
  if vim.env.LSP_TOOLS_TUI == "1" then
    vim.cmd.startinsert()
    wait(function()
      return api.nvim_get_mode().mode == "i"
    end, "enter source Insert mode")
  end
  invoke()
  assert(requests[1].params.range.start.character == 3)
  assert(requests[2].params.range.start.character == 5, "per-client Unicode range encoding")
  reply(1, { action("fast-one"), action("fast-two") })
  local p = assert(picker(), "fast client must open before slow clients reply")
  frame("fast-one")
  p:move(1)
  local selected = p:current()
  reply(2, { action("slow") })
  assert(picker() == p and #p.entries == 3, "late replies append to the existing picker")
  assert(p:current() == selected, "late results changed selection")
  frame("slow")
  p:set_query("future")
  assert(#p.matches == 0 and not p.closed)
  reply(3, { action("future") })
  wait(function()
    return #p.matches == 1
  end, "late result participates in the active query")
  assert(p.query == "future" and p:current().entry.action.title == "future")
  frame("future")
  p:close()
  assert(api.nvim_get_current_win() == win)

  reset()
  invoke()
  reply(1, { action("fast") })
  picker():close()
  assert(requests[2].cancelled and requests[3].cancelled, "close cancels outstanding requests")
  reply(2, { action("late") })
  assert(not picker(), "late reply reopened a cancelled picker")

  reset()
  local seen = 0
  invoke({
    filter = function(a)
      seen = seen + 1
      return a.title ~= "filtered"
    end,
  })
  reply(1, { action("filtered") })
  assert(not picker() and #notices == 0, "filtered early reply announced no actions")
  reply(2, { action("accepted") })
  assert(picker() and seen == 2)
  reply(3, { action("last") })
  assert(seen == 3, "caller filter ran more than once per action")
  picker():close()

  reset()
  invoke()
  wait(function()
    return requests[3].cancelled
  end, "request deadline cancels a stalled server")
  assert(
    not picker() and #notices == 1 and notices[1] == "No code actions available",
    vim.inspect({
      notices = notices,
      picker = picker(),
      mode = api.nvim_get_mode(),
      pos = api.nvim_win_get_cursor(win),
    })
  )
  reply(1, { action("too-late") })
  assert(not picker())

  reset()
  invoke()
  reply(1, { action("fast") })
  p = picker()
  wait(function()
    return requests[3].cancelled
  end, "slow clients time out after picker opened")
  assert(picker() == p and not p.closed and #notices == 0, "timeout discarded usable actions")
  p:close()

  reset()
  invoke()
  api.nvim_buf_set_lines(buf, 1, 2, false, { "changed" })
  reply(1, { action("stale") })
  assert(not picker() and requests[2].cancelled, "stale buffer opened actions")

  reset()
  invoke()
  local old = requests[1]
  invoke()
  assert(old.cancelled and requests[2].cancelled and requests[3].cancelled, "repeat invocation cancels prior requests")
  old.callback(nil, { action("superseded") }, { client_id = 11, bufnr = buf })
  assert(not picker())
  require("lsp-tools.code_actions.request").cancel()

  reset()
  invoke({ apply = true })
  reply(1, { action("only") })
  assert(not clients[1].executed and not picker(), "apply=true acted before all clients replied")
  reply(2, {})
  reply(3, {})
  assert(clients[1].executed == "fixture.only" and not picker(), "single final action applies natively")

  reset()
  invoke({ apply = true })
  reply(1, { action("one") })
  reply(2, { action("two") })
  assert(not picker())
  reply(3, {})
  assert(picker() and #picker().entries == 2 and not clients[1].executed)
  picker():close()

  reset()
  invoke()
  local shared = action("same action from distinct clients")
  reply(1, { shared })
  reply(2, { shared })
  assert(#picker().entries == 2, "actions from different clients were merged")
  reply(3, nil, { message = "server failed" })
  assert(#notices == 0 and not picker().closed)
  picker():close()

  reset()
  invoke()
  api.nvim_exec_autocmds("LspDetach", { buffer = buf, data = { client_id = clients[1].id } })
  assert(requests[1].cancelled and requests[2].cancelled and requests[3].cancelled)
  reply(1, { action("detached") })
  assert(not picker())

  reset()
  invoke({
    filter = function()
      error("filter failure")
    end,
  })
  reply(1, { action("filtered") })
  assert(requests[2].cancelled and not picker() and #notices == 1, "filter failure left active requests")

  reset()
  local native = vim.lsp.buf.code_action
  vim.lsp.buf.code_action = function()
    error("native failure")
  end
  assert(not pcall(tools.code_action))
  vim.lsp.buf.code_action = native
  assert(vim.lsp.buf_request_all == original_all, "native error leaked collection override")

  reset()
  local diagnostic = {
    range = { start = { line = 0, character = 3 }, ["end"] = { line = 0, character = 9 } },
    message = "typo",
    source = "fixture",
  }
  local ns = vim.lsp.diagnostic.get_namespace(clients[1].id)
  vim.diagnostic.set(ns, buf, {
    {
      lnum = 0,
      col = 5,
      end_lnum = 0,
      end_col = 11,
      message = "typo",
      user_data = { lsp = diagnostic },
    },
  })
  invoke({ context = { only = { "quickfix" } } })
  assert(vim.deep_equal(requests[1].params.context.diagnostics, { diagnostic }))
  assert(#requests[2].params.context.diagnostics == 0, "diagnostics leaked across clients")
  reply(1, { { title = "rewrite", kind = "refactor.rewrite" }, action("fix") })
  assert(#picker().entries == 1 and picker():current().entry.action.title == "fix")
  picker():close()
  vim.diagnostic.reset(ns, buf)

  reset()
  invoke({
    context = { diagnostics = { diagnostic } },
    range = { start = { 1, 5 }, ["end"] = { 2, 2 } },
  })
  assert(requests[1].params.range.start.character == 3 and requests[1].params.range["end"].line == 1)
  assert(vim.deep_equal(requests[2].params.context.diagnostics, { diagnostic }))
  require("lsp-tools.code_actions").disable()
  assert(requests[1].cancelled and requests[2].cancelled and requests[3].cancelled)
  local report =
    "Incremental code actions: early/late results, Unicode, diagnostics, filters, query/selection, cancellation, deadlines and apply semantics passed"
  if vim.env.LSP_TOOLS_TEST_TMP then
    vim.fn.writefile({ report }, vim.env.LSP_TOOLS_TEST_TMP .. "/result")
  end
  print(report)
  vim.lsp.get_clients, vim.lsp.get_client_by_id = original_clients, original_client
  vim.cmd("qa!")
end
if vim.env.LSP_TOOLS_TUI == "1" then
  local thread = coroutine.create(run)
  local function step()
    local ok, err = coroutine.resume(thread)
    if not ok then
      vim.lsp.get_clients, vim.lsp.get_client_by_id = original_clients, original_client
      vim.fn.writefile({ tostring(err), debug.traceback(thread) }, vim.env.LSP_TOOLS_TEST_TMP .. "/result")
      vim.cmd("cquit 1")
    elseif coroutine.status(thread) ~= "dead" then
      vim.defer_fn(step, 10)
    end
  end
  vim.schedule(step)
else
  run()
end
