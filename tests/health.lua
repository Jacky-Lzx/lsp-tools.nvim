vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local tools = require("lsp-tools")
local root_calls = 0
tools.setup({
  code_actions = false,
  references = false,
  breadcrumbs = false,
  outline = false,
  rename = { backend = "delta", delta = { command = "/missing/lsp-tools-delta" } },
  results = true,
  servers = {
    lsp_tools_health = {
      cmd = { "/missing/lsp-tools-health-server" },
      filetypes = { "lsp-tools-health" },
      root_dir = function()
        root_calls = root_calls + 1
      end,
    },
  },
})
vim.bo.filetype = "lua"
local reports = {}
for _, level in ipairs({ "start", "ok", "info", "warn", "error" }) do
  vim.health[level] = function(message)
    reports[#reports + 1] = { level, message }
  end
end
local health = require("lsp-tools.health")
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local function has(level, needle)
  for _, report in ipairs(reports) do
    if report[1] == level and report[2]:find(needle, 1, true) then
      return true
    end
  end
  return false
end
local active
package.loaded.lualine = {
  get_config = function()
    return active
  end,
}
active = { winbar = { lualine_c = { "filename" } }, options = { disabled_filetypes = { winbar = {} } } }
health.check()
check(has("ok", "base-tools.nvim 0.1."), "base-tools version reported")
check(has("ok", "selection-tools.nvim 0.1."), "selection-tools version reported for rename")
check(has("ok", "git-tools.nvim 0.1."), "git-tools version reported for rename previews")
check(has("warn", "executable missing; rename"), "missing configured delta is actionable")
check(has("warn", "result titles may flicker"), "lualine ownership conflict detected")
check(not has("warn", "No LSP clients"), "an idle server is not a warning")
check(has("info", "Details: :LspTools inspect"), "full details have an explicit entry point")
check(not has("info", "deferred"), "normal deferred modules do not add inventory noise")
check(has("warn", "Executable missing: /missing/lsp-tools-health-server"), "missing managed server command reported")
check(root_calls == 0, "health does not invoke dynamic root callbacks")
check(
  not package.loaded["lsp-tools.results"]
    and not package.loaded["lsp-tools.rename"]
    and not package.loaded["git_tools"]
    and not package.loaded["git_tools.diff"]
    and not package.loaded["selection_tools"]
    and not package.loaded["selection_tools.picker"]
    and not package.loaded["snacks.picker"],
  "health does not load interactive implementations or providers"
)
active.options.disabled_filetypes.winbar = { "lsp-tools-results" }
reports = {}
health.check()
check(not has("warn", "result titles may flicker"), "proper winbar exclusion accepted")
local buf, contents, maps =
  vim.api.nvim_get_current_buf(), vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_get_keymap("n")
health.check()
check(
  vim.api.nvim_get_current_buf() == buf
    and vim.deep_equal(contents, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    and vim.deep_equal(maps, vim.api.nvim_get_keymap("n")),
  "health leaves source and global mappings unchanged"
)

local function check_with_loaded_version(module, version)
  local original = package.loaded[module]
  package.loaded[module] = version
  reports = {}
  health.check()
  package.loaded[module] = original
end
check_with_loaded_version("selection_tools.version", "0.2.0")
check(has("error", "selection-tools.nvim: requires ^0.1.0 (found 0.2.0)"), "incompatible selection-tools diagnosed")
check_with_loaded_version("git_tools.version", "unknown")
check(has("error", "git-tools.nvim: invalid version metadata"), "invalid git-tools version diagnosed")
check_with_loaded_version("base_tools.version", "0.1.8")
check(has("error", "base-tools.nvim: requires ^0.1.9 (found 0.1.8)"), "older base-tools version diagnosed")

local dependency_module = "base_tools.dependency"
local dependency = package.loaded[dependency_module]
package.loaded[dependency_module] = nil
package.preload[dependency_module] = function()
  error("fixture dependency loader failure")
end
reports = {}
health.check()
package.preload[dependency_module] = nil
package.loaded[dependency_module] = dependency
check(has("error", "fixture dependency loader failure"), "unavailable checker retains its loader error")

vim.opt.rtp:remove(vim.env.SELECTION_TOOLS_DIR)
vim.opt.rtp:remove(vim.env.GIT_TOOLS_DIR)
reports = {}
health.check()
check(
  has("error", "selection-tools.nvim: version metadata is unavailable"),
  "missing selection-tools version diagnosed"
)
check(has("error", "git-tools.nvim: version metadata is unavailable"), "missing git-tools version diagnosed")

tools.setup({ code_actions = false, rename = false, pickers = false })
reports = {}
health.check()
check(
  not has("error", "selection-tools.nvim") and not has("error", "git-tools.nvim"),
  "disabled dependency consumers skip optional checks"
)
print(("health checks: %d assertions passed"):format(count))
vim.cmd("qa!")
