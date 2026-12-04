vim.opt.rtp:prepend(vim.env.GIT_TOOLS_DIR or (vim.env.LSP_TOOLS_ROOT .. "/../git-tools.nvim"))
vim.opt.rtp:prepend(vim.env.SELECTION_TOOLS_DIR or (vim.env.LSP_TOOLS_ROOT .. "/../selection-tools.nvim"))
local function run()
  vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
  vim.opt.rtp:prepend(vim.env.SNACKS_DIR or (vim.fn.stdpath("data") .. "/lazy/snacks.nvim"))
  local tui = vim.env.LSP_TOOLS_TUI == "1"
  local function wait(test, message)
    if not tui then
      assert(vim.wait(10000, test, 10), message)
      return
    end
    local start = vim.uv.hrtime()
    while not test() do
      assert((vim.uv.hrtime() - start) / 1e6 < 10000, message)
      coroutine.yield()
    end
  end
  local tools = require("lsp-tools")
  tools.setup({
    lightbulb = { debounce = 10, text = "!" },
    diagnostics = true,
    results = { auto_preview = false, debounce = 1 },
    inspect = { wrap = false },
    references = false,
    breadcrumbs = false,
    outline = false,
  })
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local directory = assert(vim.env.LSP_TOOLS_TEST_TMP)
  vim.api.nvim_buf_set_name(buf, directory .. "/main.lua")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world", "next" })
  local id = assert(vim.lsp.start({
    name = "workflow-fixture",
    cmd = { "python3", vim.env.LSP_TOOLS_ROOT .. "/tests/server.py" },
    root_dir = directory,
  }))
  local client = vim.lsp.get_client_by_id(id)
  wait(function()
    return client.initialized
  end, "workflow server initializes")
  local bulb_ns = vim.api.nvim_create_namespace("lsp-tools.lightbulb")
  wait(function()
    return #vim.api.nvim_buf_get_extmarks(buf, bulb_ns, 0, -1, {}) == 1
  end, "real LSP code action indicator appears")
  if tui then
    vim.cmd("redraw!")
    local position = vim.api.nvim_win_get_position(win)
    local line = ""
    for col = position[2] + 1, position[2] + vim.api.nvim_win_get_width(win) do
      line = line .. vim.fn.screenstring(position[1] + 1, col)
    end
    assert(line:find("!", 1, true), "code action indicator is visible in terminal")
  end
  local ns = vim.lsp.diagnostic.get_namespace(id, false)
  vim.diagnostic.set(ns, buf, { { lnum = 0, col = 0, end_col = 5, message = "Fix greeting", severity = 1 } })
  local s = assert(tools.diagnostics({ focus = true, group_by = {} }))
  if tui then
    vim.api.nvim_input(vim.keycode("<LocalLeader>A"))
  else
    vim.fn.maparg("<LocalLeader>A", "n", false, true).callback()
  end
  local function picker()
    return require("lsp-tools.ui.selection").current()
  end
  wait(function()
    return picker() and picker():current()
  end, "diagnostic key opens actual preview")
  local p = picker()
  wait(function()
    return vim.api.nvim_win_get_buf(p.preview_win)
      and table
        .concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(p.preview_win), 0, -1, false), "\n")
        :find("你好😀", 1, true)
  end, "resolved edit preview")
  assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "hello world")
  if tui then
    vim.api.nvim_input("<CR>")
  else
    p:confirm()
  end
  wait(function()
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "你好😀 world"
  end, "confirmed fix applies")
  assert(s.advance)
  vim.diagnostic.set(ns, buf, {})
  wait(function()
    return not s.advance and #s.items == 0
  end, "overview refresh confirms the fix")
  vim.api.nvim_set_current_win(win)
  vim.cmd("LspTools inspect")
  local info = assert(require("lsp-tools.ui.panel").get("inspect"))
  assert(vim.api.nvim_win_get_config(info.win).relative == "editor", "Inspect opens a floating window")
  assert(not vim.wo[info.win].wrap, "Inspect honors the configured nowrap setting")
  local function report()
    return table.concat(vim.api.nvim_buf_get_lines(info.out, 0, -1, false), "\n")
  end
  assert(report():find("workflow-fixture", 1, true) and report():find("Attached", 1, true))
  assert(not report():find("textDocument/codeAction", 1, true), "overview hides request events")
  local function border_text(bottom)
    vim.cmd("redraw!")
    local config = vim.api.nvim_win_get_config(info.win)
    local row = config.row + (bottom and config.height + 2 or 1)
    local chars = {}
    for col = config.col + 2, config.col + config.width + 1 do
      chars[#chars + 1] = vim.fn.screenstring(row, col)
    end
    return table.concat(chars)
  end
  if tui then
    assert(border_text(false):find("LSP Inspect", 1, true), "inspection title is on the top border")
    assert(border_text(true):find("4 Requests", 1, true), "inspection shortcuts are on the bottom border")
    local function attr_at(value)
      for row, line in ipairs(vim.api.nvim_buf_get_lines(info.out, 0, -1, false)) do
        local col = line:find(value, 1, true)
        if col then
          local pos = vim.fn.screenpos(info.win, row, col)
          return vim.fn.screenattr(pos.row, pos.col)
        end
      end
    end
    local heading, status, client = attr_at("Client"), attr_at("Attached"), attr_at("workflow-fixture")
    assert(
      heading and status and client and heading ~= client and status ~= client,
      "overview visibly colors headings and status"
    )
    vim.api.nvim_input("<M-z>")
    wait(function()
      return vim.wo[info.win].wrap
    end, "Alt+Z enables wrap in the floating inspector")
    vim.api.nvim_input("4")
  else
    vim.cmd("LspTools inspect requests")
  end
  wait(function()
    return report():find("In-flight requests", 1, true)
  end, "Requests page opens in the same panel")
  assert(not report():find("Native request lifecycle", 1, true))
  if tui then
    assert(border_text(true):find("<Tab> Show full history", 1, true), "Requests shows its expand action in the footer")
    vim.api.nvim_input("<Tab>")
  else
    vim.fn.maparg("<Tab>", "n", false, true).callback()
  end
  wait(function()
    local text = report()
    return text:find("Native request lifecycle (status only)", 1, true)
      and text:find("textDocument/codeAction", 1, true)
  end, "full request history shows the recorded code action lifecycle")
  if tui then
    assert(
      border_text(true):find("<Tab> Show recent tool results", 1, true),
      "the footer shows the collapse action after expanding history"
    )
    vim.api.nvim_input("1")
    wait(function()
      return report():find("workflow-fixture", 1, true) and not report():find("In-flight requests", 1, true)
    end, "overview shortcut returns to the compact view")
    vim.api.nvim_input(vim.keycode("<LocalLeader>y"))
    wait(function()
      return vim.fn.getreg('"'):find("workflow-fixture", 1, true)
    end, "inspection copy key")
    vim.api.nvim_input(vim.keycode("<LocalLeader>q"))
    wait(function()
      return not vim.api.nvim_win_is_valid(info.win)
    end, "inspection closes")
    vim.api.nvim_set_current_win(s.win)
    vim.api.nvim_input(vim.keycode("<LocalLeader>q"))
    wait(function()
      return not vim.api.nvim_win_is_valid(s.win)
    end, "diagnostic window closes")
  else
    require("lsp-tools.inspect").disable()
    require("lsp-tools.results").close("diagnostics")
  end
  assert(
    vim.api.nvim_get_current_win() == win and #vim.api.nvim_list_wins() == 1,
    "workflow restores source without leaked windows"
  )
  client:stop(true)
  print("workflows: real LSP diagnostic resolve/preview/apply and client inspection passed")
end

if vim.env.LSP_TOOLS_TUI == "1" then
  local thread = coroutine.create(run)
  local function step()
    local ok, err = coroutine.resume(thread)
    if not ok then
      vim.fn.writefile({ tostring(err), debug.traceback(thread) }, vim.env.LSP_TOOLS_TEST_TMP .. "/result")
      vim.cmd("cquit 1")
    elseif coroutine.status(thread) == "dead" then
      vim.fn.writefile({ "diagnostic and inspection terminal passed" }, vim.env.LSP_TOOLS_TEST_TMP .. "/result")
      vim.cmd("qa!")
    else
      vim.defer_fn(step, 10)
    end
  end
  vim.defer_fn(step, 50)
else
  run()
  vim.cmd("qa!")
end
