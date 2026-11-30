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
  inspect = handler("inspect"),
  toggle_outline = handler("toggle"),
  open_outline = handler("open"),
  close_outline = handler("close"),
}
local function exists(name)
  return vim.fn.exists(":" .. name) == 2
end

commands.setup(tools, {})
assert(exists("LspToolsInfo") and not exists("LspToolsOutline"))
commands.setup(tools, { outline = true })
commands.setup(tools, { outline = true })
vim.cmd("LspToolsInfo")
vim.cmd("LspToolsOutline")
vim.cmd("LspToolsOutlineOpen")
vim.cmd("LspToolsOutlineClose")
assert(vim.deep_equal(calls, { "inspect", "toggle", "open", "close" }))

vim.api.nvim_create_user_command("LspToolsOutlineOpen", function()
  calls[#calls + 1] = "user"
end, { force = true })
local ok, err = pcall(commands.setup, tools, { outline = true })
assert(not ok and tostring(err):find("Command already exists: LspToolsOutlineOpen", 1, true))
commands.dispose()
commands.dispose()
assert(not exists("LspToolsInfo") and not exists("LspToolsOutline") and not exists("LspToolsOutlineClose"))
assert(exists("LspToolsOutlineOpen"))
vim.cmd("LspToolsOutlineOpen")
assert(calls[#calls] == "user")

vim.api.nvim_del_user_command("LspToolsOutlineOpen")
commands.setup(tools, { outline = true })
commands.dispose()
assert(not exists("LspToolsOutlineOpen"))
print("Command ownership: feature gating, dispatch, repeated setup, conflicts and cleanup passed")
