local M = {}
local plugin_context = require("lsp-tools.context")
local timer = require("base_tools.timer")
local active = {}
local function notify(message)
  plugin_context:notify(message, vim.log.levels.ERROR, { title = "Code Actions" })
end

function M.open(actions, opts, on_choice, config, on_applied)
  local closed, generation = false, 0
  local picker
  local stop_render = function() end
  local items, pending = {}, {}
  local by_action = {}
  local function collect(entries, format)
    for _, entry in ipairs(entries) do
      local client_actions = by_action[entry.ctx.client_id] or {}
      by_action[entry.ctx.client_id] = client_actions
      if not client_actions[entry.action] then
        local buf = entry.ctx.bufnr
        local item = {
          text = format(entry),
          entry = entry,
          root = require("lsp-tools.code_actions.preview").root(buf, vim.lsp.get_client_by_id(entry.ctx.client_id)),
          tick = vim.api.nvim_buf_get_changedtick(buf),
        }
        client_actions[entry.action] = item
        items[#items + 1] = item
      end
    end
  end
  collect(actions, opts.format_item)

  local function resolve(item, callback)
    if item.resolved then
      return callback(item.resolved)
    end
    if item.waiters then
      table.insert(item.waiters, callback)
      return
    end
    local entry = item.entry
    local client = vim.lsp.get_client_by_id(entry.ctx.client_id)
    if not client then
      return callback(nil, "Language server disconnected")
    end
    local action = entry.action
    if action.disabled then
      return callback(nil, action.disabled.reason)
    end
    if
      type(action.command) == "string"
      or (action.edit and action.command)
      or not client:supports_method("codeAction/resolve")
    then
      item.resolved = action
      return callback(action)
    end
    item.waiters = { callback }
    local done = false
    local request_id
    local timeout = timer.new()
    local function finish(err, result)
      if done then
        return
      end
      done = true
      timeout:close()
      pending[item] = nil
      local waiters = item.waiters
      item.waiters = nil
      if closed then
        return
      end
      -- Like native code_action, preserve an executable original action if
      -- optional resolution fails. Actions without an edit/command stay open.
      local fallback = err and (action.edit or action.command)
      item.resolved = (not err or fallback) and (result or action) or nil
      for _, waiter in ipairs(waiters) do
        waiter(item.resolved, not item.resolved and err and (err.message or tostring(err)))
      end
    end
    local sent
    sent, request_id = client:request("codeAction/resolve", vim.deepcopy(action), finish, entry.ctx.bufnr)
    if not sent then
      finish({ message = "Could not send codeAction/resolve" })
      return
    end
    if not done then
      if closed then
        timeout:close()
        client:cancel_request(request_id)
        return
      end
      pending[item] = { client = client, id = request_id, timer = timeout }
      timeout:start(config.resolve_timeout, function()
        if not done then
          client:cancel_request(request_id)
          finish({ message = "Code action resolution timed out" })
        end
      end)
    end
  end

  local function close()
    closed = true
    active[close] = nil
    generation = generation + 1
    stop_render()
    for _, request in pairs(pending) do
      request.timer:close()
      request.client:cancel_request(request.id)
    end
    pending = {}
  end

  local options = vim.tbl_deep_extend("force", {
    title = "Code Actions",
    items = items,
    format = "text",
    layout = { width = 0.85, height = 0.8, preview_height = 0.7 },
  }, config.picker)
  options.preview = function(ctx)
    generation = generation + 1
    stop_render()
    local current = generation
    local item = ctx.item
    if not item then
      return
    end
    if not ctx.has_preview then
      ctx.set_lines({ "Resolving code action…" })
    end
    local displayed, displayed_sources
    resolve(item, function(action, err)
      vim.schedule(function()
        if closed or current ~= generation or ctx.picker:current() ~= item then
          return
        end
        local ok, lines, _, sources = pcall(
          require("lsp-tools.code_actions.preview").lines,
          action or {},
          (vim.lsp.get_client_by_id(item.entry.ctx.client_id) or {}).offset_encoding or "utf-16",
          item.root
        )
        stop_render = require("lsp-tools.code_actions.render").start(
          ctx,
          err and { err } or ok and lines or { "Preview unavailable: " .. tostring(lines) },
          config,
          function()
            return not closed and current == generation and ctx.picker:current() == item
          end,
          ok and not err and sources or nil
        )
        displayed_sources = ok and not err and sources or nil
        displayed = err and { err } or ok and lines or { "Preview unavailable: " .. tostring(lines) }
      end)
    end)
    return {
      close = function()
        stop_render()
      end,
      resize = function()
        if displayed and not ctx.is_cancelled() then
          stop_render()
          stop_render = require("lsp-tools.code_actions.render").start(ctx, displayed, config, nil, displayed_sources)
        end
      end,
    }
  end
  options.confirm = function(picker, item, accept, is_cancelled, reject)
    if not item then
      return
    end
    resolve(item, function(action, err)
      vim.schedule(function()
        if closed or is_cancelled and is_cancelled() then
          return
        end
        if err then
          notify(err)
          if reject then
            reject()
          end
          return
        end
        local entry = item.entry
        local client = vim.lsp.get_client_by_id(entry.ctx.client_id)
        if not client or not vim.api.nvim_buf_is_valid(entry.ctx.bufnr) then
          notify("The language server or original buffer is no longer available")
          if reject then
            reject()
          end
          return
        end
        if vim.api.nvim_buf_get_changedtick(entry.ctx.bufnr) ~= item.tick then
          notify("The buffer changed. Request code actions again before applying.")
          if reject then
            reject()
          end
          return
        end
        if accept then
          if not accept() then
            return
          end
        else
          close()
          picker:close()
        end
        -- Apply the cached resolved action, avoiding a second resolve request.
        -- Native code_action still owns requests, ranges, diagnostics and filters.
        local ok, problem = pcall(function()
          if action.disabled then
            error(action.disabled.reason)
          end
          if action.edit then
            vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
          end
          if action.command then
            client:exec_cmd(type(action.command) == "table" and action.command or action, entry.ctx)
          end
        end)
        if not ok then
          notify(tostring(problem))
        elseif on_applied then
          on_applied(action, entry.ctx)
        end
      end)
    end)
  end
  options.on_close = function(_, outcome)
    if not closed then
      close()
      if not outcome or outcome.reason ~= "confirm" then
        on_choice(nil)
      end
    end
  end
  picker = require("lsp-tools.ui.selection").pick(options)
  if not closed then
    active[close] = function()
      picker:close()
    end
  end
  return picker,
    function(entries, next_opts)
      if closed then
        return
      end
      local count = #items
      collect(entries, next_opts.format_item)
      if #items == count then
        return
      end
      local _, index = picker:current()
      local saved = { index = index, offset = picker.offset, marks = {} }
      -- Appending preserves source order and item identity, including resolve caches.
      picker:set_items(items)
      picker:restore(saved)
    end
end

function M.disable()
  for _, stop in ipairs(vim.tbl_values(active)) do
    stop()
  end
end

return M
