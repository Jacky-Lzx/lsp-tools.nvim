local function run()
  vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
  local tui = vim.env.LSP_TOOLS_TUI == "1"
  local tex = vim.env.LSP_TOOLS_OUTLINE_SERVER == "texquill"
  if tex then
    vim.opt.rtp:append(vim.env.TEX_TOOLS_PATH or vim.env.LSP_TOOLS_ROOT .. "/../tex-tools.nvim")
  end
  local api = vim.api
  local function wait(test, message)
    if not tui then
      assert(vim.wait(15000, test, 20), message)
      return
    end
    local start = vim.uv.hrtime()
    while not test() do
      assert((vim.uv.hrtime() - start) / 1e6 < 15000, message)
      coroutine.yield()
    end
  end
  local directory = assert(vim.env.LSP_TOOLS_TEST_TMP)
  vim.cmd("enew!")
  local buf, source = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local source_statuscolumn = "%#LineNr#      "
  vim.o.statuscolumn = source_statuscolumn
  api.nvim_buf_set_name(buf, directory .. (tex and "/main.tex" or "/main.lua"))
  local lines = tex
      and {
        "\\documentclass{article}",
        "\\newcommand{\\mycmd}{text}",
        "\\begin{document}",
        "\\section{Alpha}",
        "body",
        "\\subsection{Beta}",
        "\\label{sec:beta}",
        "\\paragraph{Paragraph detail}",
        "\\section{Gamma}",
        "tail",
        "\\end{document}",
      }
    or {
      "local function alpha()",
      "  local function beta()",
      "    return 1",
      "  end",
      "  return beta()",
      "end",
      "local implementation_value = 42",
      "return alpha()",
    }
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = tex and "tex" or "lua"
  local capabilities = vim.lsp.protocol.make_client_capabilities()
  -- No filesystem watching is needed for these unsaved, isolated document tests.
  capabilities.workspace.didChangeWatchedFiles.dynamicRegistration = false
  local id = vim.lsp.start({
    capabilities = capabilities,
    name = "outline-real-" .. (tex and "texquill" or "luals"),
    cmd = tex and { "texquill", "lsp" } or {
      "lua-language-server",
      "--logpath=" .. directory .. "/log",
      "--metapath=" .. directory .. "/meta",
    },
    root_dir = directory,
    settings = { Lua = { workspace = { checkThirdParty = false }, telemetry = { enable = false } } },
  })
  local client = assert(vim.lsp.get_client_by_id(id))
  wait(function()
    return client.initialized
  end, "real server initializes")
  local tools = require("lsp-tools")
  tools.setup({
    code_actions = false,
    references = false,
    rename = false,
    outline = { request_timeout = 10000, mode = tex and "auto" or "compact" },
  })
  local win = tools.open_outline()
  local out = api.nvim_win_get_buf(win)
  local function text()
    return table.concat(api.nvim_buf_get_lines(out, 0, -1, false), "\n")
  end
  local title, child = tex and "Alpha" or "alpha", tex and "Beta" or "beta"
  wait(function()
    return text():find(title)
  end, "real LSP returns the main symbol")
  assert(api.nvim_get_current_win() == source, "initial focus preserved")
  assert(vim.wo[win].statusline:find("Compact"), "the footer shows the configured compact view")
  local function check_gutter(expected_mode)
    assert(vim.wo[win].statuscolumn == "", "outline clears inherited statuscolumn")
    assert(vim.wo[source].statuscolumn == source_statuscolumn, "source retains statuscolumn")
    if tui then
      vim.cmd("redraw!")
      local left = api.nvim_win_get_position(win)[2] + 1
      local cell = vim.fn.screenpos(win, 1, 1)
      assert(cell.col == left, "outline starts at the left edge without empty gutter columns")
      assert(vim.fn.getwininfo(win)[1].textoff == 0, "outline gutter occupies no screen columns")
      local width = api.nvim_win_get_width(win)
      local function screen_line(row)
        local cells = {}
        for col = left, left + width - 1 do
          cells[#cells + 1] = vim.fn.screenstring(row, col)
        end
        return table.concat(cells)
      end
      local before, after = screen_line(cell.row - 1):match("^( *)Outline( *)$")
      assert(before and math.abs(#before - #after) <= 1, "the winbar shows only the centered Outline title")
      local bottom = cell.row + vim.fn.winheight(win)
      assert(screen_line(bottom):find("^" .. expected_mode), "the mode is in the bottom row")
    end
  end
  check_gutter("Compact")
  local function key(value)
    if tui then
      api.nvim_input(vim.keycode(value))
    else
      api.nvim_feedkeys(vim.keycode(value), "xt", false)
    end
  end
  if tex then
    assert(
      not text():find("mycmd") and not text():find("sec:beta") and not text():find("Paragraph detail"),
      "compact article shows headings through subsubsection"
    )
  else
    assert(not text():find(child) and not text():find("implementation_value"), "compact hides local symbols")
    api.nvim_set_current_win(win)
    key("m")
    wait(function()
      return text():find(child) and text():find("implementation_value")
    end, "all mode restores nested functions and variables")
  end
  local child_row
  for row, line in ipairs(api.nvim_buf_get_lines(out, 0, -1, false)) do
    if line:find(child) then
      child_row = row
      assert(line:find("^ %S"), "the child has exactly one leading space")
    end
  end
  assert(child_row, "real LSP returns nested symbols")
  api.nvim_set_current_win(win)
  api.nvim_win_set_cursor(win, { child_row, 0 })
  key("<CR>")
  wait(function()
    return api.nvim_get_current_win() == source
  end, "Enter returns to source")
  assert(api.nvim_win_get_cursor(source)[1] == (tex and 6 or 2), "jump uses symbol selection range")
  local namespace = api.nvim_create_namespace("lsp-tools.outline.current")
  api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  assert(#api.nvim_buf_get_extmarks(out, namespace, 0, -1, {}) == 1, "current symbol highlighted")
  api.nvim_set_current_win(win)
  api.nvim_win_set_cursor(win, { 1, 0 })
  local before = api.nvim_buf_line_count(out)
  key("h")
  wait(function()
    return api.nvim_buf_line_count(out) < before
  end, "real key collapses subtree")
  key("l")
  wait(function()
    return api.nvim_buf_line_count(out) == before
  end, "real key expands subtree")
  check_gutter(tex and "Compact" or "All")
  if tex then
    for _, mode in ipairs({ "Sections", "Structure", "All" }) do
      key("m")
      wait(function()
        return vim.wo[win].statusline:find("^" .. mode)
      end, "m advances to " .. mode)
    end
    assert(text():find("mycmd"), "all mode includes macro definition")
    key("m")
    wait(function()
      return vim.wo[win].statusline:find("^Compact") and not text():find("mycmd")
    end, "m wraps to compact headings")
  end
  api.nvim_set_current_win(source)
  local changed = vim.deepcopy(lines)
  local edit_row = tex and 9 or 2
  changed[edit_row] = tex and "\\section{Updated}" or "  local function updated()"
  table.insert(changed, 1, "")
  api.nvim_buf_set_lines(buf, 0, -1, false, changed)
  api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  api.nvim_set_current_win(win)
  api.nvim_win_set_cursor(win, { 1, 0 })
  key("<CR>")
  wait(function()
    return text():find(tex and "Updated" or "updated") ~= nil and api.nvim_get_current_win() == source
  end, "one Enter after editing refreshes actual LSP symbols and returns to source")
  assert(api.nvim_win_get_cursor(source)[1] == (tex and 5 or 2), "deferred jump uses the updated symbol line")
  check_gutter(tex and "Compact" or "All")
  local cursor = api.nvim_win_get_cursor(source)
  api.nvim_set_current_win(win)
  if not tex then
    key("m")
    wait(function()
      return vim.wo[win].statusline:find("Compact") and not text():find("updated")
    end, "switch back to compact code symbols")
  end
  key("<LocalLeader>q")
  wait(function()
    return not api.nvim_win_is_valid(win)
  end, "q closes sidebar")
  assert(
    api.nvim_get_current_win() == source and vim.deep_equal(cursor, api.nvim_win_get_cursor(source)),
    "close preserves latest source cursor"
  )
  tools.setup({ code_actions = false, references = false, rename = false, outline = false })
  client:stop(true)
  local result = ("outline %s: real %s hierarchy, gutter, keys, focus, filtering and live updates passed"):format(
    tui and "TUI" or "headless",
    tex and "TeXquill" or "LuaLS"
  )
  if tui then
    vim.fn.writefile({ result }, directory .. "/result")
  else
    io.stdout:write(result .. "\n")
  end
  vim.cmd("qa!")
end
if vim.env.LSP_TOOLS_TUI == "1" then
  local thread = coroutine.create(run)
  local function step()
    local ok, err = coroutine.resume(thread)
    if not ok then
      io.stderr:write(tostring(err) .. "\n")
      vim.cmd("cquit 1")
      return
    end
    if coroutine.status(thread) ~= "dead" then
      vim.defer_fn(step, 10)
    end
  end
  vim.schedule(step)
else
  run()
end
