local M = {}

local required_base_tools = "^0.1.9"
local required_selection_tools = "^0.1.0"
local required_git_tools = "^0.1.0"

function M.check()
  vim.health.start("lsp-tools.nvim")
  if vim.fn.has("nvim-0.12") == 0 then
    vim.health.error("Neovim 0.12+ is required", { "Upgrade Neovim" })
    return
  end

  local ok, dependency = pcall(function()
    require("base_tools")
    return require("base_tools.dependency")
  end)
  if not ok then
    vim.health.error("Could not load base-tools.nvim dependency checks:\n" .. tostring(dependency), {
      "Install or upgrade base-tools.nvim to " .. required_base_tools,
    })
    return
  end

  local version, err = dependency.check("base_tools", required_base_tools)
  if not version then
    vim.health.error("base-tools.nvim: " .. err, {
      "Install a compatible base-tools.nvim version",
    })
    return
  end

  vim.health.ok("base-tools.nvim " .. version .. " is compatible.")

  local issues = {}
  local function problem(level, message, advice)
    issues[#issues + 1] = { level = level, message = message, advice = advice }
  end

  local plugin = package.loaded["lsp-tools"]
  local config = plugin and plugin.configuration()
  if not config or not next(config.enabled) then
    vim.health.info("Not configured; LSP tool checks skipped.")
    return
  end

  local function check_dependency(name, module, required)
    local advice = { ("Install or update %s to %s, or disable the affected tools"):format(name, required) }

    local installed, reason = dependency.check(module, required)
    if installed then
      vim.health.ok(("%s %s is compatible."):format(name, installed))
    else
      problem("error", name .. ": " .. reason, advice)
    end
  end

  if config.enabled.code_actions or config.enabled.rename or config.enabled.pickers then
    check_dependency("selection-tools.nvim", "selection_tools", required_selection_tools)
  end
  if config.enabled.code_actions or config.enabled.rename then
    check_dependency("git-tools.nvim", "git_tools", required_git_tools)
  end

  local missing = {}
  for _, name in ipairs({ "code_actions", "rename" }) do
    local opts = config.options[name] or {}
    local cmd = (opts.delta or {}).command or "delta"
    if config.enabled[name] and opts.backend == "delta" and vim.fn.executable(cmd) == 0 then
      missing[cmd] = missing[cmd] or {}
      table.insert(missing[cmd], name)
    end
  end

  for cmd, tools in pairs(missing) do
    problem(
      "warn",
      cmd .. ": executable missing; " .. table.concat(tools, ", ") .. " use native diff.",
      { 'Install the configured delta executable or choose backend = "vim"' }
    )
  end

  if package.loaded["lsp-tools.servers"] then
    local status = require("lsp-tools.servers.status")
    for _, server in ipairs(status.snapshot()) do
      if server.error or server.requested and not server.configured then
        problem("error", server.name .. ": " .. status.describe(server), { "Correct the server configuration" })
      elseif server.requested and server.executable == false then
        problem(
          "warn",
          server.name .. ": " .. status.describe(server),
          { "Install the server or override its cmd. Inspect it with :LspTools inspect servers" }
        )
      end
    end
  end

  local lualine = package.loaded.lualine
  if config.enabled.results and type(lualine) == "table" and type(lualine.get_config) == "function" then
    local ok, value = pcall(lualine.get_config)
    if ok then
      local active = next(value.winbar or {}) or next(value.inactive_winbar or {})
      local excluded = ((value.options or {}).disabled_filetypes or {}).winbar or {}
      if active and not vim.tbl_contains(excluded, "lsp-tools-results") then
        problem(
          "warn",
          "lualine also manages result winbars; result titles may flicker.",
          { 'Add "lsp-tools-results" to options.disabled_filetypes.winbar in lualine' }
        )
      end
    end
  end

  table.sort(issues, function(a, b)
    if a.level ~= b.level then
      return a.level == "error"
    end
    return a.message < b.message
  end)

  for _, issue in ipairs(issues) do
    vim.health[issue.level](issue.message, issue.advice)
  end

  if #issues == 0 then
    vim.health.ok("Enabled LSP tools and server configurations are valid.")
  end

  vim.health.info("Details: :LspTools inspect")
end

return M
