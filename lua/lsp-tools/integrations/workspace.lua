-- Optional workspace-tools adapter. Requiring this module loads no workspace module.
local M = {}

local group = "LspToolsWorkspace"
local handle

local function available()
  local workspace = package.loaded.workspace_tools
  if type(workspace) == "table" and type(workspace.register_session_provider) == "function" then
    return workspace
  end
end

local function close_results()
  local results = package.loaded["lsp-tools.results"]
  if results and results.close_all then
    results.close_all()
  end
end

local function provider()
  return {
    name = "lsp-tools",
    priority = 100,
    before_capture = close_results,
    before_restore = close_results,
  }
end

function M.setup()
  pcall(vim.api.nvim_del_augroup_by_name, group)
  local workspace = available()
  if workspace then
    if not handle then
      local ok, result = pcall(workspace.register_session_provider, provider())
      if ok then
        handle = result
      end
    end
    return
  end

  vim.api.nvim_create_autocmd("User", {
    group = vim.api.nvim_create_augroup(group, { clear = true }),
    pattern = "WorkspaceToolsReady",
    once = true,
    callback = function()
      if handle then
        return
      end
      local loaded = available()
      if loaded then
        local ok, result = pcall(loaded.register_session_provider, provider())
        if ok then
          handle = result
        end
      end
    end,
  })
end

function M.dispose()
  if handle then
    pcall(handle.remove, handle)
    handle = nil
  end
  pcall(vim.api.nvim_del_augroup_by_name, group)
end

return M
