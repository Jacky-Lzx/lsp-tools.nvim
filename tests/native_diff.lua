vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT or vim.fn.getcwd())
local config = require("lsp-tools.config")
for _, tool in ipairs({ "rename", "code_actions" }) do
  local defaults = config.tool(tool, {})
  assert(defaults.backend == "vim")
  assert(vim.deep_equal(defaults.delta, { command = "delta", args = {}, timeout = 2000 }))
  local custom = config.tool(tool, { delta = { timeout = 0.5, args = { "--width=40" } } })
  assert(vim.deep_equal(custom.delta, { command = "delta", args = { "--width=40" }, timeout = 0.5 }))
  config.tool(tool, { backend = "native", native = { file_header = false, ft = "lua" } })
  config.tool(tool, {
    backend = "native",
    native = {
      decorations = false,
      highlights = function()
        return {}
      end,
    },
  })
  config.tool(tool, { backend = "delta" })
  config.tool(tool, { backend = "vim" })
  for _, invalid in ipairs({
    { backend = "unknown" },
    { backend = "native", native = false },
    { backend = "native", native = { syntax = "true" } },
    { backend = "native", native = { ft = 1 } },
    { backend = "native", native = { decorations = "true" } },
    { backend = "native", native = { highlights = false } },
    { delta = { args = { false } } },
    { delta = { timeout = 0 } },
    { delta = { timeout = math.huge } },
    { delta = { timeout = 0 / 0 } },
  }) do
    assert(not pcall(config.tool, tool, invalid), "Invalid diff options must be rejected")
    assert(not pcall(require("lsp-tools." .. tool).setup, invalid), "Direct setup must use the same diff schema")
  end
end
print("LSP native diff configuration: rename/code actions accept native options and reject invalid values")
vim.cmd("qa!")
