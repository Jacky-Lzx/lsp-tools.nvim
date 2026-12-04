local M = {}
local timer = require("base_tools.timer")
local api = vim.api
local panel = require("lsp-tools.ui.panel")
local request = require("lsp-tools.lsp.request")
local function signature(d)
  return table.concat({ d.namespace or "", d.bufnr, d.message, d.source or "", d.code or "" }, "\31")
end

local function current_diagnostics(item)
  local d = item.data.diagnostic
  return api.nvim_buf_is_valid(d.bufnr) and vim.diagnostic.get(d.bufnr, { namespace = d.namespace }) or {}
end

local function valid(item)
  local d = item.data.diagnostic
  if not api.nvim_buf_is_valid(d.bufnr) or api.nvim_buf_get_changedtick(d.bufnr) ~= item.data.tick then
    return false
  end
  for _, current in ipairs(current_diagnostics(item)) do
    if
      current.lnum == d.lnum
      and current.col == d.col
      and current.end_lnum == d.end_lnum
      and current.end_col == d.end_col
      and signature(current) == item.data.signature
    then
      return true
    end
  end
  return false
end

local function matching_count(item)
  local count = 0
  for _, diagnostic in ipairs(current_diagnostics(item)) do
    if signature(diagnostic) == item.data.signature then
      count = count + 1
    end
  end
  return count
end

local function detail(results, item, v)
  local d = item.data.diagnostic
  local lines = {
    (vim.diagnostic.severity[d.severity] or "UNKNOWN")
      .. " · "
      .. (d.source or "unknown source")
      .. (d.code and " · " .. tostring(d.code) or ""),
    ("%s:%d:%d"):format(api.nvim_buf_get_name(d.bufnr), d.lnum + 1, d.col + 1),
  }
  vim.list_extend(lines, vim.split(d.message, "\n", { plain = true }))
  local original = d.user_data and d.user_data.lsp or {}
  if original.codeDescription and original.codeDescription.href then
    lines[#lines + 1] = "Documentation: " .. original.codeDescription.href
  end
  local locations = {}
  for _, related in ipairs(original.relatedInformation or {}) do
    lines[#lines + 1] = ""
    vim.list_extend(lines, vim.split(related.message, "\n", { plain = true }))
    local loc = related.location
    lines[#lines + 1] = loc.uri .. ":" .. (loc.range.start.line + 1)
    locations[#locations + 1] = { row = #lines, location = loc }
  end

  local buf, win = vim.lsp.util.open_floating_preview(lines, nil, {
    title = "Diagnostic",
    focus_id = "lsp-tools.diagnostic." .. item.id,
  })
  if #locations > 0 then
    vim.keymap.set("n", "<CR>", function()
      local row = api.nvim_win_get_cursor(win)[1]
      local target = locations[1]
      for _, related in ipairs(locations) do
        if related.row <= row then
          target = related
        end
      end
      local selected = panel.alive(v) and results.selected(v)
      if not selected or selected.id ~= item.id or not results.jump(v) then
        return
      end
      local encoding = "utf-16"
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = d.bufnr })) do
        if request.diagnostic_namespaces(client)[d.namespace] then
          encoding = client.offset_encoding
          break
        end
      end
      vim.lsp.util.show_document(target.location, encoding, { focus = true })
    end, { buffer = buf, desc = "Open related diagnostic location" })
  end
end

function M.open(results, opts, load_actions)
  local ctx = opts.context or request.context()
  local root = opts.root
    or vim.fs.root(ctx.buf, { ".git" })
    or (api.nvim_buf_get_name(ctx.buf) ~= "" and vim.fs.dirname(api.nvim_buf_get_name(ctx.buf)))
    or vim.fn.getcwd()
  root = vim.uv.fs_realpath(root) or vim.fs.normalize(root)
  local function collect(v)
    local diagnostics = vim.diagnostic.get(
      v.scope == "buffer" and ctx.buf or nil,
      opts.namespace and { namespace = opts.namespace } or {}
    )
    table.sort(diagnostics, function(a, b)
      if a.bufnr ~= b.bufnr then
        return a.bufnr < b.bufnr
      end
      if a.lnum ~= b.lnum then
        return a.lnum < b.lnum
      end
      if a.col ~= b.col then
        return a.col < b.col
      end
      return (a.namespace or 0) < (b.namespace or 0)
    end)
    local items, seen = {}, {}
    for _, d in ipairs(diagnostics) do
      local filename = api.nvim_buf_get_name(d.bufnr)
      if v.scope ~= "project" or filename ~= "" and vim.fs.relpath(root, filename) then
        local key = signature(d)
        seen[key] = (seen[key] or 0) + 1
        items[#items + 1] = {
          id = key .. ":" .. seen[key],
          bufnr = d.bufnr,
          pos = { d.lnum + 1, d.col },
          end_pos = { (d.end_lnum or d.lnum) + 1, d.end_col or d.col },
          text = d.message,
          severity = d.severity,
          namespace = d.namespace,
          code = d.code,
          source = d.source or "",
          data = { diagnostic = d, signature = key, tick = api.nvim_buf_get_changedtick(d.bufnr) },
        }
      end
    end
    return items
  end
  local function refresh(v)
    v.title = "Diagnostics · " .. v.scope .. (v.scope == "all" and " (received)" or "")
    local items = collect(v)
    results.set_items(v, items)
    local advance = v.advance
    if advance and matching_count(advance.item) < advance.count then
      v.advance = nil
      v.advance_timer:cancel()
      local next_item = v.filtered[math.min(advance.ordinal, #v.filtered)]
      if next_item then
        results.select(v, next_item.id)
        local current = api.nvim_get_current_win()
        if (current == v.win or current == advance.ctx.win) and request.valid(advance.ctx, true, true) then
          results.jump(v, current == v.win)
        end
      end
      v.status = next_item and "Fix confirmed; continued to the next matching diagnostic" or "Fix confirmed"
      results.render(v)
    end
  end

  local function fix(item, v, advance)
    local function status(message)
      if panel.alive(v) then
        v.status = message
        results.render(v)
      end
    end

    local actions = load_actions and load_actions()
    if not actions then
      status("Enable diagnostics to preview fixes")
      return
    end
    if not results.jump(v) or not panel.alive(v) then
      return
    end

    v.fix_actions = actions
    v.advance = nil
    v.advance_timer:cancel()
    local source = request.context()
    local matches = advance and matching_count(item)
    local ordinal = 1
    if advance then
      for i, candidate in ipairs(v.filtered) do
        if candidate.id == item.id then
          ordinal = i
          break
        end
      end
    end
    actions.fix(v, source, item.data.diagnostic, {
      status = status,
      valid = function()
        return panel.alive(v) and valid(item)
      end,
      applied = function(timeout)
        if not panel.alive(v) then
          return
        end
        v.status = "Fix applied"
        if advance then
          local after = source
          if api.nvim_win_is_valid(source.win) and api.nvim_win_get_buf(source.win) == source.buf then
            after = request.context(source.win)
          end
          v.advance = { item = item, count = matches, ordinal = ordinal, ctx = after }
          v.advance_timer:start(opts.advance_timeout or timeout, function()
            if panel.alive(v) then
              v.advance = nil
              status("Waiting for confirmed diagnostics; refresh manually to continue")
            end
          end)
        end
        if v.pinned then
          results.render(v)
        else
          refresh(v)
        end
      end,
    })
  end

  local options = vim.tbl_deep_extend("force", {
    id = "diagnostics",
    title = "Diagnostics",
    group_by = { "directory", "file" },
    sort = "severity",
  }, opts)
  options.context, options.refresh = ctx, refresh
  options.source_only_preview = true
  options.validate = valid
  options.watch = function(v)
    v.advance_timer = timer.new()
    v.scope = opts.scope or "all"
    assert(v.scope == "all" or v.scope == "project" or v.scope == "buffer", "Invalid diagnostic scope")
    api.nvim_create_autocmd({ "DiagnosticChanged", "BufWipeout" }, {
      group = v.group,
      callback = function(ev)
        if ev.buf == v.out then
          return
        end
        if ev.event == "BufWipeout" then
          -- Preview/help buffers are replaced during navigation. Only wiping
          -- a source represented in this overview can remove a result.
          local source = false
          for _, item in ipairs(v.items) do
            if item.bufnr == ev.buf then
              source = true
              break
            end
          end
          if not source then
            return
          end
        end
        results.schedule(v)
      end,
    })
    return function()
      v.advance_timer:close()
      if v.fix_actions then
        v.fix_actions.cancel(v)
      end
    end
  end
  options.actions = vim.tbl_extend("force", opts.actions or {}, {
    details = {
      keys = "<LocalLeader>d",
      desc = "Diagnostic details",
      action = function(item, v)
        detail(results, item, v)
      end,
    },
    fix = {
      keys = "<LocalLeader>a",
      desc = "Preview diagnostic fix",
      action = function(item, v)
        fix(item, v, false)
      end,
    },
    fix_next = {
      keys = "<LocalLeader>A",
      desc = "Fix and continue",
      action = function(item, v)
        fix(item, v, true)
      end,
    },
  })
  options.keys = vim.tbl_extend("force", opts.keys or {}, {
    scope = {
      keys = "<LocalLeader>S",
      desc = "Cycle all/project/buffer scope",
      action = function(v)
        v.scope = v.scope == "all" and "project" or v.scope == "project" and "buffer" or "all"
        results.refresh(v)
      end,
    },
  })
  local v = results.open({}, options)
  if v then
    refresh(v)
  end
  return v
end
return M
