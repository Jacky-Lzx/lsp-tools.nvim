vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT or vim.fn.getcwd())
local integration = require("lsp-tools.integrations.workspace")

local registered, removed = nil, false
local fake = {
  register_session_provider = function(provider)
    registered = provider
    return {
      remove = function()
        removed = true
      end,
    }
  end,
}
local closes = 0
package.loaded["lsp-tools.results"] = {
  close_all = function()
    closes = closes + 1
  end,
}
package.loaded.workspace_tools = fake
integration.dispose()
integration.setup()
assert(registered and registered.name == "lsp-tools", "workspace provider was not registered")
assert(type(registered.before_capture) == "function" and type(registered.before_restore) == "function")

registered.before_capture({ reason = "manual_save" })
assert(closes == 1, "results were not closed before capture")
registered.before_restore({ reason = "manual_restore" })
assert(closes == 2, "results were not closed before restore")

integration.dispose()
assert(removed, "workspace provider handle was not removed")
assert(vim.fn.exists("#LspToolsWorkspace") == 0, "workspace integration augroup leaked")

-- Load-order handshake: workspace-tools may load after lsp-tools.
package.loaded.workspace_tools = nil
registered, removed = nil, false
integration.setup()
assert(vim.fn.exists("#LspToolsWorkspace") == 1, "workspace ready listener was not installed")
package.loaded.workspace_tools = fake
vim.api.nvim_exec_autocmds("User", { pattern = "WorkspaceToolsReady" })
assert(registered and registered.name == "lsp-tools", "WorkspaceToolsReady did not register the provider")
integration.dispose()
assert(removed, "workspace ready provider was not removed")

package.loaded["lsp-tools.results"] = nil
package.loaded.workspace_tools = nil
print("lsp-tools.nvim: optional workspace results provider lifecycle passed")
vim.cmd("qa!")
