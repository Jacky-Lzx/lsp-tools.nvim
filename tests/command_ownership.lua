vim.opt.rtp:prepend(vim.fn.getcwd())
local commands = require("lsp-tools.commands")
local calls = {}
local function handler(name)
  return function(...)
    assert(select("#", ...) == 0)
    calls[#calls + 1] = name
  end
end
local tools = {
  inspect = function(opts)
    calls[#calls + 1] = opts and "inspect " .. opts.view or "inspect"
  end,
  toggle_outline = handler("toggle"),
  open_outline = handler("open"),
  close_outline = handler("close"),
}
local function exists()
  return vim.fn.exists(":LspTools") == 2
end

local menu, choose
local notice
vim.notify = function(message, level, opts)
  assert(level == vim.log.levels.INFO and opts.title == "LspTools info" and opts.filetype == "lua")
  notice = message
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
