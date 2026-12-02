local M = {}
local api = vim.api
local request = require("lsp-tools.lsp.request")
local location = require("lsp-tools.results.location")
local function refresh_key(v)
  local key = (v.bindings.actions.refresh or {})[1]
  return key and require("lsp-tools.ui.keymaps").label(key) or "the refresh action"
end
local methods = {
  { id = "definitions", label = "Definitions", method = "textDocument/definition" },
  { id = "references", label = "References", method = "textDocument/references" },
  { id = "implementations", label = "Implementations", method = "textDocument/implementation" },
  { id = "type_definitions", label = "Type Definitions", method = "textDocument/typeDefinition" },
  { id = "declarations", label = "Declarations", method = "textDocument/declaration" },
}
for i, spec in ipairs(methods) do
  spec.order = i
end
local function context(v)
  if api.nvim_win_is_valid(v.ctx.win) and vim.bo[api.nvim_win_get_buf(v.ctx.win)].buftype == "" then
    return api.nvim_win_call(v.ctx.win, request.context)
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(v.tab)) do
    if vim.bo[api.nvim_win_get_buf(win)].buftype == "" then
      return api.nvim_win_call(win, request.context)
    end
  end
end
local function cancel(v)
  v.query_generation = (v.query_generation or 0) + 1
  for _, token in pairs(v.requests or {}) do
    token.cancel()
  end
  v.requests = {}
  v.loading = false
end
local function origin_valid(v)
  return v.query
    and api.nvim_buf_is_valid(v.query.buf)
    and api.nvim_buf_get_changedtick(v.query.buf) == v.query.tick
    and vim.uri_from_bufnr(v.query.buf) == v.query.uri
end
function M.open(results, opts)
  local selected = {}
  for _, spec in ipairs(methods) do
    if not opts.method or opts.method == spec.id or opts.method == spec.method then
      selected[#selected + 1] = spec
    end
  end
  assert(#selected > 0, "Unknown location method")
  local function refresh(v)
    local ctx = context(v)
    if not ctx then
      v.status = "Open a source window before querying LSP locations"
      results.render(v)
      return
    end
    cancel(v)
    v.query, v.stale = ctx, false
    v.loading = true
    v.ctx.win = ctx.win
    v.title = "LSP · " .. vim.fn.fnamemodify(api.nvim_buf_get_name(ctx.buf), ":t") .. ":" .. ctx.pos[1]
    v.status = "Loading locations…"
    results.render(v)
    local generation, remaining = v.query_generation, #selected
    local sections, errors, cache = {}, {}, {}
    for _, spec in ipairs(selected) do
      local token = request.start({
        buf = ctx.buf,
        method = spec.method,
        timeout = opts.request_timeout,
        params = function(client)
          local params = request.position(ctx, client)
          if spec.id == "references" then
            params.context = { includeDeclaration = opts.include_declaration ~= false }
          end
          return params
        end,
      }, function(responses)
        if not require("lsp-tools.ui.panel").alive(v) or generation ~= v.query_generation then
          return
        end
        if not request.valid(ctx, true, true) then
          cancel(v)
          v.stale = true
          v.status = "Source position changed; " .. refresh_key(v) .. " queries the current source"
          results.render(v)
          return
        end
        local items, seen = {}, {}
        if #responses == 0 then
          errors[#errors + 1] = spec.label .. ": unsupported"
        end
        for _, response in ipairs(responses) do
          if response.error then
            errors[#errors + 1] = response.client.name .. ": " .. tostring(response.error.message or response.error)
          else
            local entries = response.result or {}
            if type(entries) ~= "table" then
              errors[#errors + 1] = response.client.name .. ": invalid location response"
              entries = {}
            end
            if entries.uri or entries.targetUri then
              entries = { entries }
            end
            for _, value in ipairs(entries) do
              local ok, item = pcall(location.lsp, value, response.client, cache)
              if ok then
                local key = table.concat({
                  spec.id,
                  item.uri,
                  item.pos[1],
                  item.pos[2],
                  item.end_pos[1],
                  item.end_pos[2],
                  item.column_unknown and item.data.encoding or "",
                }, "\31")
                if seen[key] then
                  seen[key].data.client_ids[#seen[key].data.client_ids + 1] = response.client.id
                else
                  item.id, item.section, item.source, item.section_order = key, spec.label, "LSP", spec.order
                  seen[key] = item
                  items[#items + 1] = item
                end
              else
                errors[#errors + 1] = response.client.name .. ": invalid location"
              end
            end
          end
        end
        sections[spec.id] = items
        remaining = remaining - 1
        if remaining == 0 then
          v.loading = false
          local all = {}
          for _, selected_spec in ipairs(selected) do
            vim.list_extend(all, sections[selected_spec.id] or {})
          end
          v.status = #errors > 0 and table.concat(errors, " · ") or nil
          results.set_items(v, all)
        end
      end)
      if token.active then
        v.requests[spec.id] = token
      end
    end
  end
  local options = vim.tbl_deep_extend(
    "force",
    { id = "lsp", title = "LSP locations", group_by = { "section", "file" }, sort = "position" },
    opts
  )
  options.refresh = refresh
  options.validate = function(item, v)
    if v.loading or v.stale or not origin_valid(v) then
      return false
    end
    if
      item.bufnr
      and item.data.tick
      and (not api.nvim_buf_is_valid(item.bufnr) or api.nvim_buf_get_changedtick(item.bufnr) ~= item.data.tick)
    then
      return false
    end
    return vim.deep_equal(item.data.stat, location.stat(item.filename))
  end
  options.on_jump = function(item)
    local ok = vim.lsp.util.show_document(item.data.location, item.data.encoding, { focus = true })
    if ok then
      item.bufnr = api.nvim_get_current_buf()
      item.data.tick = api.nvim_buf_get_changedtick(item.bufnr)
    end
    return ok
  end
  options.to_quickfix = function(item)
    return vim.lsp.util.locations_to_items({ item.data.location }, item.data.encoding)[1]
  end
  options.watch = function(v)
    api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWipeout", "LspDetach" }, {
      group = v.group,
      callback = function(ev)
        if not v.query then
          return
        end
        local affected = ev.buf == v.query.buf
        for _, item in ipairs(v.items) do
          if item.bufnr == ev.buf then
            affected = true
            break
          end
        end
        if affected then
          cancel(v)
          v.stale = true
          v.status = "Source changed or client detached; " .. refresh_key(v) .. " refreshes locations"
          results.render(v)
        end
      end,
    })
    if opts.follow_symbol then
      api.nvim_create_autocmd("CursorMoved", {
        group = v.group,
        callback = function()
          if not v.pinned and api.nvim_get_current_win() == v.ctx.win and vim.bo.buftype == "" then
            results.schedule(v)
          end
        end,
      })
    end
    return function()
      cancel(v)
    end
  end
  local v = results.open({}, options)
  if v then
    refresh(v)
  end
  return v
end
return M
