vim.opt.rtp:prepend(vim.fn.getcwd())
local commands = require("lsp-tools.commands")
local calls = {}
local function handler(name)
  return function(...)
    assert(select("#", ...) == 0)
    calls[#calls + 1] = name
  end
end
local function results_handler(id)
  return function(opts)
    assert(opts.id == id and type(opts.toggle) == "boolean")
    calls[#calls + 1] = id .. (opts.toggle and " toggle" or " open")
  end
end
local tools = {
  inspect = function(opts)
    calls[#calls + 1] = opts and "inspect " .. opts.view or "inspect"
  end,
  toggle_outline = handler("toggle"),
  open_outline = handler("open"),
  close_outline = handler("close"),
  toggle_diagnostic = handler("diagnostic toggle"),
  diagnostic = handler("diagnostic open"),
  close_diagnostic = handler("diagnostic close"),
  diagnostics = results_handler("diagnostics"),
  quickfix = results_handler("qflist"),
  loclist = results_handler("loclist"),
  locations = results_handler("lsp"),
  close_results = function(id)
    calls[#calls + 1] = id .. " close"
  end,
  pick_diagnostics = handler("pick_diagnostics"),
  hover = handler("hover"),
  code_action = handler("code_action"),
  open_link = handler("link"),
  rename = function(new_name)
    calls[#calls + 1] = new_name and "rename " .. new_name or "rename"
  end,
  call_hierarchy = function(opts)
    calls[#calls + 1] = opts and "call_hierarchy " .. opts.direction or "call_hierarchy"
  end,
  type_hierarchy = function(opts)
    calls[#calls + 1] = opts and "type_hierarchy " .. opts.direction or "type_hierarchy"
  end,
}
local function exists()
  return vim.fn.exists(":LspTools") == 2
end

local menu, choose
local notice
vim.notify = function(_, level, opts)
  assert(level == vim.log.levels.INFO and opts.title == "LspTools info" and opts.filetype == "lua")
  assert(opts.source == "lsp-tools.nvim")
  notice = opts.body
end
local adapter = "selection_tools.command_menu"
package.preload[adapter] = function()
  error("command menu adapter unavailable")
end
vim.ui.select = function(items, opts, callback)
  assert(opts.prompt == "LspTools")
  menu, choose = items, callback
end
local function menu_ids()
  return vim.tbl_map(function(item)
    return item.id
  end, menu)
end

commands.setup(tools, {})
assert(exists())
assert(vim.fn.exists(":LspToolsInfo") == 0 and vim.fn.exists(":LspToolsOutline") == 0)
vim.cmd("LspTools")
assert(vim.deep_equal(menu_ids(), { "info" }))
choose(nil)
assert(#calls == 0)
vim.cmd("LspTools info")
assert(notice:find("clients", 1, true) and #calls == 0)
notice = nil
choose(menu[1])
assert(notice:find("filetype", 1, true) and #calls == 0)

commands.setup(tools, { inspect = true, outline = true })
commands.setup(tools, { inspect = true, outline = true })
assert(vim.deep_equal(vim.fn.getcompletion("LspTools out", "cmdline", true), { "outline" }))
assert(vim.deep_equal(vim.fn.getcompletion("LspTools outline ", "cmdline", true), { "toggle", "open", "close" }))
local views = { "overview", "servers", "providers", "requests" }
assert(vim.deep_equal(vim.fn.getcompletion("LspTools info ", "cmdline", true), {}))
assert(vim.deep_equal(vim.fn.getcompletion("LspTools inspect ", "cmdline", true), views))
vim.cmd("LspTools inspect")
for _, view in ipairs(views) do
  vim.cmd("LspTools inspect " .. view)
end
assert(
  vim.deep_equal(calls, { "inspect", "inspect overview", "inspect servers", "inspect providers", "inspect requests" })
)
calls = {}
vim.cmd("LspTools outline")
vim.cmd("LspTools outline toggle")
vim.cmd("LspTools outline open")
vim.cmd("LspTools outline close")
assert(vim.deep_equal(calls, { "toggle", "toggle", "open", "close" }))
assert(not pcall(vim.cmd, "LspTools outline unknown"))
assert(not pcall(vim.cmd, "LspTools outline open extra"))
assert(not pcall(vim.cmd, "LspTools info extra"))
assert(not pcall(vim.cmd, "LspTools inspect extra"))
assert(not pcall(vim.cmd, "LspTools inspect servers extra"))

vim.cmd("LspTools")
assert(vim.deep_equal(menu_ids(), { "info", "inspect", "outline toggle", "outline open", "outline close" }))
choose(menu[4])
assert(#calls == 5 and calls[5] == "open")

package.preload[adapter] = nil
package.loaded[adapter] = nil
vim.cmd("LspTools")
local picker = assert(require("selection_tools").current())
local rows = vim.api.nvim_buf_get_lines(picker.list_buf, 0, -1, false)
assert(rows[1]:find("info%s+Show LSP status"))
assert(rows[2]:find("inspect%s+Inspect LSP details"))
assert(rows[4]:find("outline open%s+Open Outline"))
picker:close()

calls = {}
for _, panel in ipairs({
  { "diagnostic", "diagnostic" },
  { "diagnostics", "diagnostics" },
  { "quickfix", "qflist" },
  { "loclist", "loclist" },
  { "locations", "lsp" },
}) do
  local command, id = "LspTools " .. panel[1], panel[2]
  assert(vim.deep_equal(vim.fn.getcompletion(command .. " ", "cmdline", true), { "toggle", "open", "close" }))
  vim.cmd(command)
  vim.cmd(command .. " toggle")
  vim.cmd(command .. " open")
  vim.cmd(command .. " close")
  assert(vim.deep_equal(calls, { id .. " toggle", id .. " toggle", id .. " open", id .. " close" }))
  assert(not pcall(vim.cmd, command .. " unknown"))
  assert(not pcall(vim.cmd, command .. " open extra"))
  calls = {}
end
assert(vim.deep_equal(vim.fn.getcompletion("LspTools diagnos", "cmdline", true), { "diagnostic", "diagnostics" }))
assert(vim.deep_equal(vim.fn.getcompletion("LspTools call_hierarchy o", "cmdline", true), { "outgoing" }))
assert(vim.deep_equal(vim.fn.getcompletion("LspTools type_hierarchy ", "cmdline", true), { "supertypes", "subtypes" }))
local actions = {
  "pick_diagnostics",
  "hover",
  "code_action",
  "link",
  "rename",
  "rename replacement",
  "call_hierarchy",
  "call_hierarchy outgoing",
  "type_hierarchy subtypes",
}
for _, action in ipairs(actions) do
  vim.cmd("LspTools " .. action)
end
assert(vim.deep_equal(calls, actions))
assert(not pcall(vim.cmd, "LspTools hover extra"))
assert(not pcall(vim.cmd, "LspTools call_hierarchy unknown"))

package.preload[adapter] = function()
  error("command menu adapter unavailable")
end
package.loaded[adapter] = nil
commands.setup(tools, { diagnostics = true, results = true, pickers = true })
vim.cmd("LspTools")
local entries = menu_ids()
assert(not vim.tbl_contains(entries, "outline open") and not vim.tbl_contains(entries, "hover"))
assert(vim.tbl_contains(entries, "diagnostics toggle") and vim.tbl_contains(entries, "pick_diagnostics"))
local close = vim.iter(menu):find(function(item)
  return item.id == "diagnostic close"
end)
choose(assert(close))
assert(calls[#calls] == "diagnostic close")

vim.api.nvim_create_user_command("LspTools", function()
  calls[#calls + 1] = "user"
end, { force = true })
local ok, err = pcall(commands.setup, tools, { outline = true })
assert(not ok and tostring(err):find("Command already exists: LspTools", 1, true))
commands.dispose()
commands.dispose()
assert(exists())
vim.cmd("LspTools")
assert(calls[#calls] == "user")

vim.api.nvim_del_user_command("LspTools")
commands.setup(tools, { outline = true })
commands.dispose()
assert(not exists())
print("LspTools command: dispatch, default picker, argument completion, conflicts and cleanup passed")
