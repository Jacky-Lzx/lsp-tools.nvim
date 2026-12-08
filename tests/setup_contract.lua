vim.opt.rtp:prepend(vim.fn.getcwd())
local plugin = require("lsp-tools")
local options = {}
local caller = vim.deepcopy(options)
plugin.setup(options)
assert(vim.deep_equal(caller, options), "setup mutated caller configuration")
local breadcrumb_defaults = plugin.configuration().options.breadcrumbs
assert(breadcrumb_defaults.winbar == false and breadcrumb_defaults.mode == "all")
assert(breadcrumb_defaults.debounce == 200 and breadcrumb_defaults.request_timeout == 3000)
assert(not package.loaded["lsp-tools.breadcrumbs"], "Resolving defaults must leave breadcrumbs cold")
local commands = vim.api.nvim_get_commands({})
local handlers = vim.api.nvim_get_autocmds({})
assert(not pcall(plugin.setup, false), "setup(false) must reject an invalid configuration type")
assert(vim.deep_equal(commands, vim.api.nvim_get_commands({})), "Invalid setup replaced commands")
assert(vim.deep_equal(handlers, vim.api.nvim_get_autocmds({})), "Invalid setup replaced handlers")
plugin.setup(caller)
assert(#vim.api.nvim_get_autocmds({}) == #handlers, "Repeated setup duplicated automatic handlers")
print("lsp-tools.nvim: setup input isolation, invalid configuration and registration lifetime passed")

local opts = {
  rename = { delta = { args = { "--width=40" } } },
  lightbulb = { debounce = 12 },
  breadcrumbs = { client_name = "fixture", icons = { Method = { icon = "m" } } },
  ui = { keymap = { bindings = { z = "close" } } },
}
plugin.setup(opts)
opts.rename.delta.args[1] = "changed"
assert(plugin.configuration().options.rename.delta.args[1] == "--width=40")
plugin.update({ references = false })
assert(plugin.configuration().enabled.lightbulb and plugin.configuration().options.lightbulb.debounce == 12)
assert(plugin.configuration().options.rename.delta.args[1] == "--width=40")
local before = plugin.configuration()
assert(vim.deep_equal(before.options.breadcrumbs.icons.Method, { icon = "m", hl = "Function" }))
local moved, message = pcall(plugin.setup, { lua = true })
assert(not moved and tostring(message):find("lua-tools.nvim", 1, true))
assert(vim.deep_equal(before, plugin.configuration()), "Migration error changed existing tools")
assert(not package.loaded.lua_tools and not package.loaded["lsp-tools.languages.lua"])
assert(not pcall(plugin.setup, { rename = { request_timeout = -1 } }))
assert(vim.deep_equal(before, plugin.configuration()))
local ok, wrap_error = pcall(plugin.update, { inspect = { wrap = "off" } })
assert(not ok and tostring(wrap_error):find("inspect.wrap must be boolean", 1, true))
assert(vim.deep_equal(before, plugin.configuration()))

for _, invalid in ipairs({
  { code_actions = { resolve_timeout = math.huge } },
  { rename = { delta = { timeout = math.huge } } },
  { references = { debounce = math.huge } },
  { diagnostics = { advance_timeout = 0 / 0 } },
  { outline = { width = math.huge } },
  { outline = { debounce = 0 } },
  { hover = { float = { max_width = math.huge } } },
  { results = { max_items = 1.5 } },
  { results = { preview = { height = math.huge } } },
}) do
  assert(not pcall(plugin.setup, invalid), "Setup accepted an invalid numeric option")
  assert(not pcall(plugin.update, invalid), "Update accepted an invalid numeric option")
  assert(vim.deep_equal(before, plugin.configuration()), "An invalid numeric option changed the configuration")
end

for _, invalid in ipairs({ "compact", { "compact" }, { tex = false }, { tex = "" } }) do
  local accepted, reason = pcall(plugin.update, { outline = { mode_by_filetype = invalid } })
  assert(not accepted and tostring(reason):find("outline.mode_by_filetype", 1, true))
  assert(vim.deep_equal(before, plugin.configuration()), "Invalid Outline modes changed the configuration")
end

local results = require("lsp-tools.config").tool("results", { group_by = {}, history = 0, focus = false })
assert(next(results.group_by) == nil and results.history == 0 and results.focus == false)

for key, value in pairs({ client_name = true, client_filter = "bad", winbar = "on", request_timeout = math.huge }) do
  local accepted, reason = pcall(plugin.update, { breadcrumbs = { [key] = value } })
  assert(not accepted and tostring(reason):find("breadcrumbs." .. key, 1, true))
  assert(vim.deep_equal(before, plugin.configuration()), "Invalid breadcrumbs update changed configuration")
end
plugin.update({ breadcrumbs = { enabled = false, debounce = math.huge } })
assert(plugin.configuration().enabled.breadcrumbs == false)
plugin.update({ breadcrumbs = true })
assert(vim.deep_equal(plugin.configuration().options.breadcrumbs, before.options.breadcrumbs))
local filter = function()
  return true
end
plugin.update({ breadcrumbs = { client_name = false, client_filter = filter } })
local breadcrumb_options = plugin.configuration().options.breadcrumbs
assert(breadcrumb_options.client_name == false and breadcrumb_options.client_filter == filter)
assert(vim.deep_equal(breadcrumb_options.icons, before.options.breadcrumbs.icons))
plugin.update({ breadcrumbs = { client_filter = false } })
assert(plugin.configuration().options.breadcrumbs.client_filter == false)
assert(not package.loaded["lsp-tools.breadcrumbs"], "Updating options must leave breadcrumbs cold")

plugin.update({
  rename = { enabled = false, backend = "ignored" },
  ui = { keymap = { bindings = { ["<LocalLeader>?"] = false } } },
})
local disabled = plugin.configuration()
assert(disabled.enabled.rename == false and vim.deep_equal(disabled.options.rename, before.options.rename))
assert(vim.deep_equal(disabled.ui.keymap.bindings, { ["<LocalLeader>?"] = false }))
plugin.update({ rename = true })
assert(
  plugin.configuration().enabled.rename and vim.deep_equal(plugin.configuration().options.rename, before.options.rename)
)
plugin.update({ rename = { delta = { args = {} } } })
assert(next(plugin.configuration().options.rename.delta.args) == nil)

local prior = plugin.configuration()
local code_actions = require("lsp-tools.code_actions")
local setup_actions = code_actions.setup
local rejected_candidate
code_actions.setup = function(candidate)
  if candidate.request_timeout == 12345 then
    rejected_candidate = plugin.configuration()
    error("fixture setup failed")
  end
  return setup_actions(candidate)
end
local select_before = vim.ui.select
local applied, apply_error = pcall(plugin.update, {
  code_actions = { request_timeout = 12345 },
  ui = { keymap = { bindings = { ["<F8>"] = "help" } } },
})
code_actions.setup = setup_actions
assert(not applied and tostring(apply_error):find("fixture setup failed", 1, true))
assert(rejected_candidate.options.code_actions.request_timeout == 12345)
assert(vim.deep_equal(rejected_candidate.ui.keymap.bindings, { ["<F8>"] = "help" }))
assert(vim.deep_equal(prior, plugin.configuration()), "A failed tool setup must not publish the candidate")
assert(vim.ui.select == select_before, "Failed configuration preserves the native selection integration")

plugin.setup()
assert(not plugin.configuration().enabled.lightbulb)
assert(vim.deep_equal(plugin.configuration().options.breadcrumbs, breadcrumb_defaults))
assert(next(plugin.configuration().options.rename) == nil)
assert(plugin.configuration().ui.keymap == nil)
local custom = function() end
vim.api.nvim_create_user_command("LspTools", custom, { force = true })
plugin.dispose()
plugin.dispose()
assert(not plugin.configuration().enabled.rename)
assert(vim.fn.exists("#LspToolsAutomatic") == 0)
assert(vim.fn.exists(":LspTools") == 2, "Disposal removed a user replacement")
vim.api.nvim_del_user_command("LspTools")
plugin.setup(caller)
plugin.dispose()
