local M = {}
local plugin_context = require("lsp-tools.context")

local function source_buffer()
  local panel = package.loaded["lsp-tools.ui.panel"]
  local inspect = panel and panel.get("inspect")
  if inspect and vim.api.nvim_get_current_win() == inspect.win then
    return inspect.ctx.buf
  end

  if vim.bo.filetype == "checkhealth" then
    local alternate = vim.fn.bufnr("#")
    if alternate > 0 and vim.api.nvim_buf_is_loaded(alternate) and vim.bo[alternate].buftype == "" then
      return alternate
    end
  end

  return vim.api.nvim_get_current_buf()
end

function M.show()
  local buf = source_buffer()
  local clients = vim.lsp.get_clients({ bufnr = buf, _uninitialized = true })
  table.sort(clients, function(a, b)
    return a.id < b.id
  end)

  local info = {
    filetype = vim.bo[buf].filetype,
    clients = vim.tbl_map(function(client)
      return {
        id = client.id,
        name = client.name,
        root = client.root_dir,
        status = client.initialized and "attached" or "initializing",
      }
    end, clients),
  }
  plugin_context:notify(vim.inspect(info), vim.log.levels.INFO, { title = "LspTools info", filetype = "lua" })

  return info
end

return M
