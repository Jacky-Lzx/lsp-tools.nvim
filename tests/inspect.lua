vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local inspect = require("lsp-tools.inspect")
local panel = require("lsp-tools.ui.panel")
local request = require("lsp-tools.lsp.request")
local buf = vim.api.nvim_get_current_buf()
-- Keep the default headless grid width: resizing columns without an attached UI
-- can make native checkhealth tabline redraws write beyond the allocated grid.
local function client(id, name, supported)
  local c = {
    id = id,
    name = name,
    offset_encoding = "utf-16",
    initialized = true,
    root_dir = "/project/" .. name,
    workspace_folders = { { uri = "file:///project" } },
    requests = { [5] = { bufnr = buf, type = "pending", method = "textDocument/hover" } },
    rpc = {
      is_closing = function()
        return true
      end,
    },
  }
  function c:supports_method(method)
    return supported[method] or false
  end
  function c:stop() end
  return c
end
local clients = {
  client(3, "中Attached", { ["textDocument/hover"] = true }),
  client(1, "main", { ["textDocument/rename"] = true, ["textDocument/hover"] = true }),
  client(4, "starting", {}),
}
clients[3].initialized = false
vim.lsp.get_clients = function(filter)
  filter = filter or {}
  return vim.tbl_filter(function(c)
    return (not filter.bufnr or filter.bufnr == buf)
      and (not filter.name or filter.name == c.name)
      and (filter._uninitialized or c.initialized)
  end, clients)
end
require("lsp-tools").setup({
  code_actions = false,
  references = false,
  rename = false,
  outline = false,
  breadcrumbs = false,
  inspect = true,
  servers = {
    lsp_tools_inspect = {
      cmd = { "/missing/lsp-tools-inspect-server", string.rep("long-argument ", 12) },
      filetypes = { "lsp-tools-inspect" },
    },
    lsp_tools_unrelated = {
      cmd = { "/missing/lsp-tools-unrelated-server" },
      filetypes = { "lsp-tools-unrelated" },
    },
  },
})
vim.cmd("noautocmd setfiletype lsp-tools-inspect")
local snapshot = inspect.snapshot(buf)
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
check(snapshot.clients[1].id == 1 and #snapshot.clients == 2, "client list sorted by ID")
check(
  snapshot.servers[1].name == "lsp_tools_inspect" and snapshot.servers[1].managed,
  "snapshot includes selected native configs"
)
check(
  snapshot.clients[1].root == "/project/main" and #snapshot.clients[1].workspaces == 1,
  "roots and workspace folders"
)
check(
  snapshot.clients[1].methods["textDocument/rename"] and not snapshot.clients[2].methods["textDocument/rename"],
  "buffer capabilities differ per client"
)
local source = vim.api.nvim_get_current_win()
local global_wrap = vim.go.wrap
vim.wo[source][0].wrap = false
local notice
local notify = vim.notify
vim.notify = function(message, _, opts)
  if opts.title == "LspTools info" then
    notice = message
  end
end
vim.cmd("LspTools info")
check(
  notice:find('name = "main"', 1, true)
    and notice:find('status = "initializing"', 1, true)
    and not notice:find("textDocument", 1, true)
    and not notice:find("lsp_tools_unrelated", 1, true),
  "info reports a short client status table"
)
check(not panel.get("inspect") and vim.api.nvim_get_current_win() == source, "info opens no inspection window")
vim.cmd("LspTools inspect")
local s = assert(panel.get("inspect"))
local float = vim.api.nvim_win_get_config(s.win)
check(s.float.win == s.win and s.float.buf == s.out, "inspect uses a BaseTools float with an owned scratch buffer")
check(vim.wo[s.win].wrap and not vim.wo[source].wrap, "inspect defaults to local wrapping")
check(float.relative == "editor" and float.border and float.focusable, "inspect opens a focusable bordered float")
check(float.title[1][1] == " LSP Inspect " and float.title_pos == "center", "inspect centers its title in the border")
check(vim.api.nvim_buf_get_lines(s.out, 0, 1, false)[1] == "[No Name]", "the report starts with its source buffer")
check(vim.fn.winlayout()[1] == "leaf" and float.row > 0 and float.col > 0, "inspection leaves source layout intact")
vim.api.nvim_win_set_config(s.win, { width = 30, height = 8 })
vim.api.nvim_exec_autocmds("VimResized", {})
local resized = vim.api.nvim_win_get_config(s.win)
check(
  resized.width == float.width
    and resized.height == float.height
    and resized.col == float.col
    and vim.deep_equal(resized.title, float.title)
    and resized.title_pos == "center",
  "editor resize reapplies the float dimensions and centered title"
)
local source_info = notice
notice = nil
vim.cmd("LspTools info")
check(notice == source_info and panel.get("inspect") == s, "info invoked from inspect reports the source buffer")
vim.notify = notify
local function text()
  return table.concat(vim.api.nvim_buf_get_lines(s.out, 0, -1, false), "\n")
end
local function has(value)
  return text():find(value, 1, true)
end
local function highlighted(group, value, prefix)
  local ns = vim.api.nvim_get_namespaces().LspToolsInspect
  local lines = vim.api.nvim_buf_get_lines(s.out, 0, -1, false)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(s.out, ns, 0, -1, { details = true })) do
    local line, col, details = lines[mark[2] + 1], mark[3], mark[4]
    if
      details.hl_group == group
      and line:sub(col + 1, details.end_col) == value
      and (not prefix or vim.startswith(line:sub(1, col), prefix))
    then
      return true
    end
  end
end
local function footer_text(win)
  local parts = vim.api.nvim_win_get_config(win).footer
  return table.concat(vim.tbl_map(function(part)
    return part[1]
  end, parts))
end
local function active_footer()
  for _, part in ipairs(vim.api.nvim_win_get_config(s.win).footer) do
    if part[2] == "Visual" then
      return part[1]
    end
  end
end
local function key(lhs)
  vim.api.nvim_feedkeys(vim.keycode(lhs), "mx", false)
end
check(
  footer_text(s.win):find("4 Requests", 1, true) and active_footer() == "1 Overview" and not has("4 Requests"),
  "view shortcuts and the active view are displayed only on the bottom border"
)
check(
  has("main #1") and has("Attached") and has("starting #4") and has("Initializing") and has("/main"),
  "overview shows attached clients, including initializing clients, and their roots"
)
check(
  has("lsp_tools_inspect · Executable missing") and not has("lsp_tools_unrelated") and not has("Command:"),
  "overview reports relevant server issues without configuration details"
)
check(
  highlighted("Title", "Server issues")
    and highlighted("DiagnosticWarn", "Executable missing")
    and highlighted("DiagnosticOk", "Attached", "中Attached #3")
    and highlighted("DiagnosticInfo", "Initializing"),
  "overview highlights the status column using the correct byte range after wide characters"
)
check(not has("Request #5") and not has("Document symbols"), "overview omits request and capability entries")
check(text():match("\nClient%s+Status%s+Root\n"), "wide overview includes its Root column")
vim.api.nvim_win_set_config(s.win, { width = 26 })
key("<LocalLeader>r")
check(
  text():match("\nClient%s+Status\n") and has("Initializing") and not has("/project/main"),
  "narrow overview hides Root and keeps the client status"
)
check(
  highlighted("DiagnosticOk", "Attached") and highlighted("DiagnosticInfo", "Initializing"),
  "narrow table keeps status colors"
)
local narrow_footer = footer_text(s.win)
check(
  narrow_footer:find("1 Overview  2  3  4", 1, true)
    and narrow_footer:find("\\?", 1, true)
    and vim.fn.strdisplaywidth(narrow_footer) <= 26,
  "narrow footer keeps the active view, navigation keys and help"
)
vim.api.nvim_exec_autocmds("VimResized", {})
check(text():match("\nClient%s+Status%s+Root\n"), "editor resize returns the Root column when it fits")
check(footer_text(s.win):find("4 Requests", 1, true), "editor resize restores the full navigation labels")

key("2")
check(
  active_footer() == "2 Servers" and footer_text(s.win):find("<Tab>", 1, true) and not has("<Tab>"),
  "details key and active Servers view are shown in the footer"
)
check(
  has("Configured servers") and has("Executable missing") and has("Workspace: file:///project") and has("/project/main"),
  "servers shows configuration and workspace details"
)
check(
  highlighted("Title", "Configured servers")
    and highlighted("DiagnosticWarn", "Executable missing: /missing/lsp-tools-inspect-server")
    and highlighted("Directory", "/project/main"),
  "servers highlights headings, executable warnings and paths"
)
check(not has("lsp_tools_unrelated"), "servers defaults to relevant configs")
local command_row
for i, line in ipairs(vim.api.nvim_buf_get_lines(s.out, 0, -1, false)) do
  if line:find("  Command: ", 1, true) == 1 then
    command_row = i - 1
    break
  end
end
assert(command_row, "server command row exists")
local function command_height()
  return vim.api.nvim_win_text_height(s.win, { start_row = command_row, end_row = command_row }).all
end
check(command_height() > 1, "a long command spans several screen rows with wrap enabled")
local servers_text = text()
key("<M-z>")
check(not vim.wo[s.win].wrap and command_height() == 1, "Alt+Z displays the full command on one logical screen row")
check(text() == servers_text, "wrapping changes presentation while preserving the report text")
vim.cmd("LspTools inspect servers")
vim.api.nvim_exec_autocmds("VimResized", {})
check(not vim.wo[s.win].wrap, "reopening a view and resizing keep the current wrap setting")
vim.cmd("setlocal wrap")
key("<LocalLeader>r")
check(command_height() > 1 and not vim.wo[source].wrap and vim.go.wrap == global_wrap, "wrap stays local to the float")
key("<Tab>")
check(has("lsp_tools_unrelated"), "servers can show every selected config")
key("<Tab>")
check(not has("lsp_tools_unrelated"), "servers can return to relevant configs")

vim.cmd("LspTools inspect providers")
check(
  panel.get("inspect") == s and has("Hover  main #1, 中Attached #3"),
  "direct commands reuse the current inspection panel"
)
check(
  has("Rename  main #1") and has("Hover queries capable clients.") and not has("Linked editing"),
  "providers show supported methods and relevant selection rules"
)
key("<Tab>")
check(
  has("Linked editing  Unsupported") and has("uses the first capable client"),
  "provider details include unsupported methods"
)
check(
  highlighted("Identifier", "Linked editing") and highlighted("Comment", "Unsupported"),
  "providers distinguishes method names and unavailable capabilities"
)

for i = 1, 7 do
  local function respond(_, _, _, callback)
    if i == 7 then
      callback({ message = "fixture error\nextra detail" })
    elseif i == 6 then
      callback(nil, { true })
    else
      callback(nil, {})
    end
    return true, i
  end
  request.start({
    buf = buf,
    method = "fixture/method" .. i,
    clients = { { name = "main", id = 1, request = respond } },
  }, function() end)
end
key("4")
check(
  has("Request #5 pending") and has("fixture/method7") and has("ERROR: fixture error extra detail"),
  "requests shows in-flight requests and tool errors"
)
check(
  highlighted("DiagnosticError", "ERROR: fixture error extra detail")
    and highlighted("DiagnosticInfo", "pending")
    and highlighted("DiagnosticOk", "result"),
  "requests distinguishes errors, pending events and successful results"
)
check(
  has("fixture/method7") < has("fixture/method3") and not has("fixture/method2") and not has("Native request lifecycle"),
  "request history defaults to the five newest tool results"
)
for i = 1, 100 do
  vim.api.nvim_exec_autocmds("LspRequest", {
    buffer = buf,
    data = {
      client_id = 1,
      request_id = i,
      request = { bufnr = buf, method = "textDocument/hover", type = "complete" },
    },
  })
end
check(#inspect.snapshot(buf).lifecycle == 80, "bounded lifecycle recording")
key("<Tab>")
check(
  has("status only") and has("request #100") < has("request #99") and has("fixture/method1"),
  "full history includes older tool results and separately labeled lifecycle events"
)
check(highlighted("Comment", "complete"), "native completion has neutral color")
key("<LocalLeader>r")
check(has("request #100"), "refresh preserves the active view and its disclosure state")
key("1")
check(not has("request #100") and has("/main"), "overview shortcut restores the compact view")
key("<LocalLeader>y")
check(vim.fn.getreg('"') == text(), "copy inspection view")
key("4")
vim.cmd("LspTools inspect")
check(has("/main") and not has("request #100"), "bare inspect returns to overview from an existing view")

clients = {}
vim.lsp.config("lsp_tools_inspect", { cmd = "invalid" })
key("<LocalLeader>r")
check(
  has("No client attached") and has("lsp_tools_inspect · Configuration error"),
  "overview distinguishes unattached clients from a known configuration error"
)
check(highlighted("DiagnosticError", "Configuration error"), "overview marks configuration errors")
key("<Esc>")
check(
  not s.float:valid() and not vim.api.nvim_buf_is_valid(s.out) and vim.api.nvim_get_current_win() == source,
  "Escape releases the float and scratch buffer and restores source focus"
)
local unfocused = assert(require("lsp-tools").inspect({
  focus = false,
  wrap = false,
  keymap = { strategy = "replace", bindings = { o = "inspect_overview" } },
}))
check(
  vim.api.nvim_get_current_win() == source and not vim.wo[unfocused.win].wrap,
  "opening applies a per-call wrap override"
)
local custom_footer = footer_text(unfocused.win)
check(
  custom_footer:find("o Overview", 1, true)
    and not custom_footer:find("Providers", 1, true)
    and not custom_footer:find("\\?", 1, true),
  "footer reflects remapped and disabled actions"
)
vim.api.nvim_set_current_win(unfocused.win)
check(
  require("lsp-tools").inspect({ wrap = true }) == unfocused and vim.wo[unfocused.win].wrap,
  "an explicit override also applies to an open float"
)
vim.api.nvim_win_close(unfocused.win, true)
check(
  not panel.get("inspect") and not unfocused.float:valid() and not vim.api.nvim_buf_is_valid(unfocused.out),
  "native window closure releases the session and scratch buffer"
)

local temporary = vim.api.nvim_create_buf(true, false)
vim.api.nvim_win_set_buf(source, temporary)
local from_temporary = assert(inspect.open({ focus = false }))
vim.api.nvim_win_set_buf(source, buf)
vim.api.nvim_buf_delete(temporary, { force = true })
check(
  not panel.get("inspect") and not from_temporary.float:valid() and not vim.api.nvim_buf_is_valid(from_temporary.out),
  "wiping the source closes its float and releases the report"
)
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "inspection source" })
vim.cmd("checkhealth lsp-tools")
assert(
  vim.wait(1000, function()
    return vim.bo.filetype == "checkhealth"
  end),
  "checkhealth did not finish"
)
vim.cmd("LspTools inspect servers")
local from_health = assert(panel.get("inspect"), "Inspect opens from the health buffer")
check(from_health.ctx.buf == buf, "Inspect keeps the original source context across health tabs")
check(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1] == "inspection source", "Inspect preserves source contents")
local tools = require("lsp-tools")
tools.update({ inspect = { wrap = false } })
check(not panel.alive(from_health), "reconfiguring Inspect closes its panel")
vim.api.nvim_set_current_win(source)
local no_wrap = assert(tools.inspect())
check(not vim.wo[no_wrap.win].wrap, "Inspect preserves an explicit false in setup options")
inspect.disable()
check(not panel.alive(no_wrap), "disable closes owned panel")
print(("inspection: %d assertions passed"):format(count))
vim.cmd("qa!")
