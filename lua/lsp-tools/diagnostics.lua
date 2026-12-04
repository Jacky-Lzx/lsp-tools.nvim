local M = {}
local request = require("lsp-tools.lsp.request")
local CodeActionTriggerKind = require("vim.lsp.protocol").CodeActionTriggerKind
local config
local active = {}

function M.cancel(owner)
  local session = active[owner]
  if not session then
    return
  end

  active[owner] = nil
  session.token.cancel()
  if session.picker and not session.picker.closed then
    session.picker:close()
  end
end

function M.fix(owner, ctx, diagnostic, callbacks)
  M.cancel(owner)
  if not config then
    callbacks.status("Enable diagnostics to preview fixes")
    return
  end

  local session = {}
  local advance_timeout = config.advance_timeout
  local function finish()
    if active[owner] == session then
      active[owner] = nil
    end
  end

  request.start({
    buf = ctx.buf,
    method = "textDocument/codeAction",
    timeout = config.request_timeout,
    on_start = function(token)
      session.token = token
      active[owner] = session
    end,
    params = function(client)
      local function position(lnum, col)
        local line = vim.api.nvim_buf_get_lines(ctx.buf, lnum, lnum + 1, false)[1] or ""
        return { line = lnum, character = vim.str_utfindex(line, client.offset_encoding, col, false) }
      end
      local own = request.diagnostic_namespaces(client)[diagnostic.namespace]
      local original = diagnostic.user_data and diagnostic.user_data.lsp
      return {
        textDocument = { uri = ctx.uri },
        range = {
          start = position(diagnostic.lnum, diagnostic.col),
          ["end"] = position(diagnostic.end_lnum or diagnostic.lnum, diagnostic.end_col or diagnostic.col),
        },
        context = {
          triggerKind = CodeActionTriggerKind.Invoked,
          diagnostics = own and original and { original } or {},
        },
      }
    end,
  }, function(results)
    if not request.valid(ctx, true) then
      finish()
      return
    end
    if not callbacks.valid() then
      finish()
      callbacks.status("Diagnostic changed; refresh before fixing")
      return
    end

    local entries = {}
    for _, result in ipairs(results) do
      for _, action in ipairs(not result.error and result.result or {}) do
        entries[#entries + 1] = {
          action = action,
          ctx = {
            bufnr = ctx.buf,
            client_id = result.client.id,
            method = "textDocument/codeAction",
          },
        }
      end
    end
    if #entries == 0 then
      finish()
      callbacks.status("No code actions for this diagnostic")
      return
    end

    local picker = require("lsp-tools.code_actions").pick(entries, function()
      if active[owner] == session then
        finish()
        callbacks.applied(advance_timeout)
      end
    end, finish)
    if not picker then
      finish()
    elseif active[owner] == session then
      session.picker = picker
    elseif not picker.closed then
      picker:close()
    end
  end)
end

function M.disable()
  config = nil
  for _, owner in ipairs(vim.tbl_keys(active)) do
    M.cancel(owner)
  end
end

function M.setup(opts)
  local next_config = require("lsp-tools.config").tool("diagnostics", opts or {})
  M.disable()
  config = next_config
end

return M
