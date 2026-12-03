-- Keep Neovim's parameter/filter/apply semantics, publish client replies incrementally.
local M = {}
local plugin_context = require("lsp-tools.context")
local active

function M.cancel()
  if active then
    active.cancel()
  end
end

local function accepts(action, id, opts)
  local context = opts.context

  if context then
    if context.only then
      local found = false
      for _, kind in ipairs(context.only) do
        if action.kind and (action.kind == kind or vim.startswith(action.kind, kind .. ".")) then
          found = true
          break
        end
      end

      if not found then
        return false
      end
    end

    if action.disabled and context.triggerKind ~= vim.lsp.protocol.CodeActionTriggerKind.Invoked then
      return false
    end
  end

  return not opts.filter or opts.filter(action, id)
end

-- The native API prepares client-specific ranges/diagnostics synchronously. Adapt
-- only that collection call; no global override survives an async boundary.
function M.start(opts, config, present)
  M.cancel()

  opts = opts or {}
  local request = require("lsp-tools.lsp.request")
  local origin = request.context()
  local session = { active = true }
  active = session

  local group = vim.api.nvim_create_augroup("LspToolsCodeActionRequest", { clear = true })

  function session.cancel()
    if not session.active then
      return
    end

    session.active = false

    if session.token then
      session.token.cancel()
    end

    vim.api.nvim_clear_autocmds({ group = group })

    if session.picker and not session.picker.closed then
      session.picker:close()
    end

    if active == session then
      active = nil
    end
  end

  local function valid()
    if session.active and request.valid(origin, session.picker == nil, true) then
      return true
    end

    session.cancel()

    return false
  end

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWipeout", "LspDetach" }, {
    group = group,
    buffer = origin.buf,
    callback = function(event)
      if
        event.event == "LspDetach"
        or event.event == "BufWipeout"
        or not request.valid(origin, session.picker == nil, true)
      then
        session.cancel()
      end
    end,
  })

  local native_opts = vim.tbl_extend("force", {}, opts)
  native_opts.filter = nil -- Apply a caller filter once per response, before publication.

  local all = vim.lsp.buf_request_all
  local intercepted = false

  vim.lsp.buf_request_all = function(buf, method, params, handler)
    if method ~= "textDocument/codeAction" then
      return all(buf, method, params, handler)
    end

    intercepted = true
    local results, count, published = {}, 0, 0
    local function publish(complete)
      if not valid() or opts.apply and not complete then
        return
      end

      if count == published and (not complete or count > 0) then
        return
      end

      published = count

      -- Native result handling owns apply=true and action formatting. Capture its
      -- synchronous presentation call so later replies update the same picker.
      local select = vim.ui.select
      vim.ui.select = function(entries, select_opts, on_choice)
        if session.update then
          session.update(entries, select_opts)
        else
          session.picker, session.update = present(entries, select_opts, function(choice)
            session.cancel()
            on_choice(choice)
          end, function()
            session.cancel()
          end)
          if not session.active and session.picker and not session.picker.closed then
            session.picker:close()
          end
        end
      end

      local ok, err = pcall(handler, results)
      vim.ui.select = select
      if not ok then
        session.cancel()
        error(err)
      end

      if complete and not session.picker then
        session.cancel()
      end
    end

    session.token = request.start({
      buf = origin.buf,
      method = method,
      params = params,
      timeout = config.request_timeout,
      on_result = function(response)
        if not valid() then
          return
        end

        local actions = {}
        if not response.error then
          for _, action in ipairs(response.result or {}) do
            local ok, accepted = pcall(accepts, action, response.client.id, opts)
            if not ok then
              session.cancel()
              plugin_context:notify(accepted, vim.log.levels.ERROR, { title = "Code Actions" })
              return
            end

            if accepted then
              actions[#actions + 1] = action
            end
          end
        end

        count = count + #actions
        results[response.client.id] = {
          result = actions,
          context = response.context or {
            client_id = response.client.id,
            bufnr = origin.buf,
            method = method,
          },
        }

        -- Empty/filtered early replies must not announce "No code actions".
        if #actions > 0 then
          publish(false)
        end
      end,
    }, function()
      publish(true)
    end)

    if not session.active then
      session.token.cancel()
    end

    return session.cancel
  end

  local ok, result = pcall(vim.lsp.buf.code_action, native_opts)
  vim.lsp.buf_request_all = all
  if not ok or not intercepted then
    session.cancel()
  end

  if not ok then
    error(result)
  end

  if not intercepted then
    return result
  end

  return session.cancel
end

return M
