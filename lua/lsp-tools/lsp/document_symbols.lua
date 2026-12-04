local M = {}

local api = vim.api
local request = require("lsp-tools.lsp.request")
local method = "textDocument/documentSymbol"

---Keep the preferred provider if it remains eligible, otherwise select by client ID.
---@param buf integer
---@param opts {client_name?: string, client_filter?: fun(client: vim.lsp.Client, bufnr: integer): boolean}
---@param preferred? vim.lsp.Client|integer
---@return vim.lsp.Client?
function M.select_client(buf, opts, preferred)
  local clients = vim.lsp.get_clients({ bufnr = buf, method = method })
  table.sort(clients, function(a, b)
    return a.id < b.id
  end)

  local selected
  for _, client in ipairs(clients) do
    if
      (not opts.client_name or client.name == opts.client_name)
      and (not opts.client_filter or opts.client_filter(client, buf))
    then
      if client == preferred or client.id == preferred then
        return client
      end
      selected = selected or client
    end
  end
  return selected
end

---@class lsp_tools.DocumentSymbolSnapshot
---@field buf integer
---@field tick integer
---@field uri string
---@field lines string[]

---Capture the document revision and the lines used to decode symbol positions.
---@param buf integer
---@return lsp_tools.DocumentSymbolSnapshot
function M.snapshot(buf)
  return {
    buf = buf,
    tick = api.nvim_buf_get_changedtick(buf),
    uri = vim.uri_from_bufnr(buf),
    lines = api.nvim_buf_get_lines(buf, 0, -1, false),
  }
end

function M.is_attached(buf, client)
  return vim.lsp.get_client_by_id(client.id) == client and vim.lsp.buf_is_attached(buf, client.id)
end

---Check that a response still describes the requested buffer and provider.
---@param snapshot lsp_tools.DocumentSymbolSnapshot
---@param client vim.lsp.Client
---@return boolean
function M.is_current(snapshot, client)
  local buf = snapshot.buf
  return api.nvim_buf_is_loaded(buf)
    and api.nvim_buf_get_changedtick(buf) == snapshot.tick
    and vim.uri_from_bufnr(buf) == snapshot.uri
    and M.is_attached(buf, client)
end

---Submit a single-provider request and schedule its response for the owner.
function M.start(snapshot, client, opts, callback)
  return request.start({
    buf = snapshot.buf,
    method = method,
    clients = { client },
    params = { textDocument = { uri = snapshot.uri } },
    timeout = opts.timeout,
    on_start = opts.on_start,
  }, function(results, pending)
    vim.schedule(function()
      callback(pending, results[1])
    end)
  end)
end

return M
