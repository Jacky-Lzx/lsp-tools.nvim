local M = {}

local timer = require("base_tools.timer")
local request = require("lsp-tools.lsp.request")
local CodeActionTriggerKind = require("vim.lsp.protocol").CodeActionTriggerKind
local ns = vim.api.nvim_create_namespace("lsp-tools.lightbulb")
local indicator_priority = 20
local config
local group, pending, debounce, marked
local method = "textDocument/codeAction"

local function signs_changed(bufnr)
  vim.api.nvim_exec_autocmds("User", { pattern = "SignsChanged", data = { bufnr = bufnr }, modeline = false })
end

local function clients()
  if not config or vim.bo.buftype ~= "" or vim.api.nvim_get_mode().mode:sub(1, 1) ~= "n" then
    return {}
  end

  return vim.lsp.get_clients({ bufnr = vim.api.nvim_get_current_buf(), method = method })
end

local function clear()
  if pending then
    pending.cancel()
    pending = nil
  end

  if debounce then
    debounce:cancel()
  end

  local previous = marked
  marked = nil
  if previous and vim.api.nvim_buf_is_valid(previous.buf) then
    vim.api.nvim_buf_clear_namespace(previous.buf, ns, 0, -1)
    if previous.sign then
      signs_changed(previous.buf)
    end
  end
end

local function query()
  clear()

  local providers = clients()
  if #providers == 0 then
    return
  end

  local ctx = request.context()
  pending = request.start({
    buf = ctx.buf,
    method = method,
    clients = providers,
    timeout = config.request_timeout,
    params = function(client)
      local params = request.position(ctx, client)
      params.range = { start = params.position, ["end"] = params.position }
      params.position = nil

      local diagnostics = {}
      for namespace in pairs(request.diagnostic_namespaces(client)) do
        for _, diagnostic in ipairs(vim.diagnostic.get(ctx.buf, { namespace = namespace, lnum = ctx.pos[1] - 1 })) do
          local original = diagnostic.user_data and diagnostic.user_data.lsp
          if original then
            diagnostics[#diagnostics + 1] = original
          end
        end
      end

      params.context = { diagnostics = diagnostics, triggerKind = CodeActionTriggerKind.Automatic }

      return params
    end,
  }, function(results)
    if not config or not request.valid(ctx, true) then
      return
    end

    for _, result in ipairs(results) do
      if not result.error and type(result.result) == "table" then
        for _, action in ipairs(result.result) do
          if not action.disabled then
            local icon, hl = require("lsp-tools.ui.icons").get("ui", "lightbulb", config.text, config.hl)
            if icon == "" then
              return
            end

            local opts = config.sign and { sign_text = icon, sign_hl_group = hl }
              or { virt_text = { { icon, hl } }, virt_text_pos = "eol" }
            opts.priority = indicator_priority
            vim.api.nvim_buf_set_extmark(ctx.buf, ns, ctx.pos[1] - 1, 0, opts)
            marked = { buf = ctx.buf, sign = config.sign }
            if marked.sign then
              signs_changed(ctx.buf)
            end

            return
          end
        end
      end
    end
  end)
end

local function schedule()
  clear()
  if #clients() > 0 then
    debounce:start(config.debounce, query)
  end
end

function M.disable()
  config = nil
  clear()

  if debounce then
    debounce:close()
    debounce = nil
  end

  if group then
    vim.api.nvim_del_augroup_by_id(group)
    group = nil
  end
end

function M.setup(opts)
  local next_config = require("lsp-tools.config").tool("lightbulb", opts or {})

  M.disable()

  config = next_config
  debounce = timer.new()

  group = vim.api.nvim_create_augroup("LspToolsLightbulb", { clear = true })
  vim.api.nvim_create_autocmd(
    { "CursorMoved", "TextChanged", "BufEnter", "InsertLeave", "LspAttach", "DiagnosticChanged" },
    {
      group = group,
      callback = schedule,
    }
  )
  vim.api.nvim_create_autocmd(
    { "InsertEnter", "BufLeave", "WinLeave", "BufWipeout", "LspDetach" },
    { group = group, callback = clear }
  )

  require("lsp-tools.ui.icons").watch(group, schedule)

  schedule()
end

return M
