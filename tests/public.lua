vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local original = vim.ui.select
local mappings = vim.api.nvim_get_keymap("n")
local tools = require("lsp-tools")
check(vim.ui.select == original, "requiring the plugin does not install behavior")
tools.setup({
  code_actions = false,
  references = false,
  rename = false,
  outline = false,
  breadcrumbs = false,
})
check(not package.loaded["lsp-tools.code_actions"], "disabled tools stay unloaded")
check(not package.loaded["lsp-tools.references"], "disabled reference tool stays unloaded")
check(not package.loaded["lsp-tools.rename"], "disabled rename tool stays unloaded")
check(not package.loaded["lsp-tools.outline"], "disabled outline tool stays unloaded")
check(not package.loaded["lsp-tools.breadcrumbs"], "disabled breadcrumbs stay unloaded")
for _, name in ipairs({
  "lightbulb",
  "linked_editing",
  "diagnostics",
  "hover",
  "links",
  "inspect",
  "hierarchy",
  "results",
  "pickers",
}) do
  check(not package.loaded["lsp-tools." .. name], name .. " stays unloaded until explicitly enabled")
  check(not pcall(tools.setup, { [name] = "bad" }), "invalid " .. name .. " options fail")
end
check(tools.breadcrumbs() == "", "initially disabled breadcrumbs render empty")
check(not tools.open_outline(), "opening an initially disabled outline does nothing")
check(not package.loaded["code_actions"], "the old plugin is not loaded")
check(not package.loaded["git_tools.diff"], "the diff engine stays deferred until a preview needs it")
tools.setup({ code_actions = { backend = "vim", resolve_timeout = 50 } })
local adapter = vim.ui.select
check(adapter ~= original, "public setup enables the code action adapter")
check(not package.loaded["selection_tools.picker"], "selection UI stays deferred until opening code actions")
tools.setup()
check(vim.ui.select == adapter, "public setup is idempotent")
local forwarded
vim.lsp.buf.code_action = function(opts)
  forwarded = opts
  return "native-result"
end
local options = { context = { only = { "quickfix" } }, apply = true }
check(tools.code_action(options) == "native-result", "public action returns native results")
check(vim.deep_equal(forwarded, options), "public action preserves native option values")
check(options.context.only[1] == "quickfix" and options.apply == true, "public action leaves caller options unchanged")
tools.setup({ code_actions = { enabled = false } })
check(vim.ui.select == original, "disable restores the previous select provider")
vim.api.nvim_exec_autocmds("UIEnter", {})
vim.wait(10, function()
  return false
end, 1)
check(vim.ui.select == original, "disabled tools are not reinstalled by UIEnter")
tools.setup({ code_actions = true })
check(vim.ui.select ~= original, "a disabled tool can be enabled again")
local newer = function() end
vim.ui.select = newer
tools.setup({ code_actions = false })
check(vim.ui.select == newer, "disable preserves a newer UI provider")
local delegated = 0
vim.ui.select = function()
  delegated = delegated + 1
end
tools.setup()
local wrapped = vim.ui.select
local after = function(...)
  return wrapped(...)
end
vim.ui.select = after
tools.setup({ code_actions = false })
local legacy_entries = { { action = { title = "old" }, ctx = { client_id = 1, bufnr = 1 } } }
local legacy_options = {
  kind = "codeaction",
  format_item = function()
    return "old"
  end,
}
vim.ui.select(legacy_entries, legacy_options, function() end)
check(delegated == 1, "disabled wrappers delegate even when captured by another provider")
tools.setup()
wrapped(legacy_entries, legacy_options, function() end)
check(delegated == 2, "re-enabling the adapter does not reactivate a superseded wrapper")
check(not pcall(tools.setup, { code_actions = "bad" }), "invalid feature configuration fails")
check(not pcall(tools.setup, { references = "bad" }), "invalid reference configuration fails")
check(not pcall(tools.setup, { rename = "bad" }), "invalid rename configuration fails")
check(not pcall(tools.setup, { outline = "bad" }), "invalid outline configuration fails")
check(not pcall(tools.setup, { breadcrumbs = "bad" }), "invalid breadcrumbs configuration fails")
check(not pcall(tools.setup, { code_actions = { resolve_timeout = 0 } }), "invalid timeout fails")
check(vim.deep_equal(mappings, vim.api.nvim_get_keymap("n")), "setup installs no user mappings")
check(not package.loaded["code_actions"], "code-actions.nvim is never required")
tools.setup({
  code_actions = false,
  references = false,
  rename = false,
  outline = false,
  breadcrumbs = false,
})
local method = "window/showMessageRequest"
local original_handler = vim.lsp.handlers[method]
local params = { message = "Update references?", actions = { { title = "Update", details = "Preserve this field" } } }
local ctx = { method = method, client_id = 1 }
for _, choice in ipairs({ { "<CR>", vim.NIL }, { "y", params.actions[1] }, { "<Esc>", vim.NIL } }) do
  local result
  local origin = vim.api.nvim_get_current_win()
  local thread = coroutine.create(function()
    result = tools.confirm_message_request(nil, params, ctx)
  end)
  check(coroutine.resume(thread), "confirmation did not open")
  local choice_win = vim.api.nvim_get_current_win()
  check(choice_win ~= origin, "confirmation did not focus its window")
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(
    text:find(params.message, 1, true) and text:match("Update%s+Cancel"),
    "confirmation lost the server prompt or action"
  )
  assert(vim.fn.maparg(choice[1], "n", false, true).callback)()
  assert(vim.wait(1000, function()
    return coroutine.status(thread) == "dead"
  end))
  check(result == choice[2], "confirmation did not return the original action or null")
  check(vim.api.nvim_get_current_win() == origin, "confirmation did not restore focus")
end
check(vim.lsp.handlers[method] == original_handler, "confirmation replaced the global handler")

vim.lsp.handlers[method] = function(_, other, source)
  check(#other.actions == 2 and source == ctx, "native fallback lost the request")
  return other.actions[2]
end
local multi = { message = "Choose", actions = { { title = "First" }, { title = "Second" } } }
local thread = coroutine.create(function()
  check(
    tools.confirm_message_request(nil, multi, ctx) == multi.actions[2],
    "multiple actions did not use the native handler"
  )
end)
local ok, err = coroutine.resume(thread)
check(ok and coroutine.status(thread) == "dead", err)
vim.lsp.handlers[method] = original_handler

print(("lsp-tools public API: %d assertions passed"):format(count))
vim.cmd("qa!")
