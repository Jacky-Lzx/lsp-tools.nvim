local M = {}

---Resolve the general input-tools API at use time, without a setup dependency.
---Missing/older input-tools installations fall back to the global provider.
---@param opts table
---@param on_confirm fun(value: string?)
function M.input(opts, on_confirm)
  local ok, tools = pcall(require, "input-tools")
  if ok and type(tools) == "table" and type(tools.input) == "function" then
    return tools.input(opts, on_confirm)
  end
  -- Preserve a readable label for providers that only support vim.ui.input.
  if
    opts.title ~= nil
    or opts.title_pos ~= nil
    or opts.position ~= nil
    or opts.width ~= nil
    or opts.vim_mode ~= nil
    or type(opts.default) == "table"
    or opts.validate ~= nil
    or opts.on_change ~= nil
    or opts.change_delay ~= nil
    or opts.hints ~= nil
    or opts.history ~= nil
    or opts.multiline ~= nil
  then
    local title = opts.title
    opts = vim.tbl_extend("force", {}, opts)
    opts.title, opts.title_pos, opts.position, opts.width, opts.vim_mode = nil, nil, nil, nil, nil
    opts.validate, opts.on_change, opts.change_delay = nil, nil, nil
    opts.hints, opts.history, opts.multiline = nil, nil, nil
    if type(opts.default) == "table" then
      local parts = {}
      for _, part in ipairs(opts.default) do
        parts[#parts + 1] = type(part) == "string" and part or part.text or ""
      end
      opts.default = table.concat(parts)
    end
    if type(title) == "string" and title ~= "" and (opts.prompt == nil or opts.prompt == "") then
      opts.prompt = title .. ": "
    end
  end
  return vim.ui.input(opts, on_confirm)
end

-- Compose only for the built-in provider; custom rename providers retain strings.
function M.rename(opts, on_confirm)
  opts = vim.tbl_extend("force", {}, opts, {
    default = { { text = opts.default or "", selected = true } },
    hints = true,
    history = "lsp.rename:" .. vim.bo.filetype .. ":" .. vim.fn.getcwd(),
    validate = function(value)
      return value ~= "" and not value:find("[%z\r\n]") or "Use a nonempty single-line name"
    end,
  })
  return M.input(opts, on_confirm)
end

return M
