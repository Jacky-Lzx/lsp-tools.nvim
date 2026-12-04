vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local tools = require("lsp-tools")
tools.setup({
  diagnostics = true,
  results = { auto_preview = false, debounce = 1 },
  references = false,
  breadcrumbs = false,
})
local buf = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".lua")
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "你好😀 world", "second diagnostic" })
local client = { id = 7, name = "test", offset_encoding = "utf-16" }
local other = { id = 8, name = "other", offset_encoding = "utf-8" }
local ns = vim.lsp.diagnostic.get_namespace(client.id, false)
local original = {
  range = { start = { line = 0, character = 2 }, ["end"] = { line = 0, character = 4 } },
  message = "fix this",
}
local first = { lnum = 0, col = 6, end_col = 10, message = original.message, user_data = { lsp = original } }
local second = { lnum = 1, col = 0, message = "second" }
vim.diagnostic.set(ns, buf, { first, second })

local replies, cancelled, applied = {}, {}, nil
local function request(self, method, params, reply)
  assert(method == "textDocument/codeAction")
  local own = self == client
  assert(params.range.start.character == (own and 2 or 6))
  assert(params.range["end"].character == (own and 4 or 10))
  assert(vim.deep_equal(params.context.diagnostics, own and { original } or {}))
  replies[self.id] = reply
  return true, self.id
end
client.request, other.request = request, request
local function cancel(_, id)
  cancelled[id] = true
end
client.cancel_request, other.cancel_request = cancel, cancel
vim.lsp.get_clients = function()
  return { client, other }
end
require("lsp-tools.code_actions").pick = function(entries, callback)
  assert(#entries == 1 and entries[1].ctx.client_id == client.id)
  applied = callback
  return { closed = true }
end

local results = require("lsp-tools.results")
local v = assert(tools.diagnostics({ focus = true, group_by = {} }))
local function fix_next()
  vim.api.nvim_set_current_win(v.win)
  vim.fn.maparg("<LocalLeader>A", "n", false, true).callback()
end
fix_next()
assert(replies[client.id] and replies[other.id])
replies[other.id](nil, {})
replies[client.id](nil, { { title = "Fix" } })
assert(applied, "requested fixes reach the code-action picker")
vim.diagnostic.set(ns, buf, { second })
applied()
assert(not v.advance and results.selected(v).text == "second", "refresh before apply callback still advances")

vim.diagnostic.set(ns, buf, { first, second })
results.refresh(v)
results.select(v, v.items[1].id)
fix_next()
results.close("diagnostics")
assert(cancelled[client.id] and cancelled[other.id], "closing the overview cancels outstanding fixes")
print("diagnostics: client-specific range and context, synchronous refresh, and cancellation passed")
vim.cmd("qa!")
