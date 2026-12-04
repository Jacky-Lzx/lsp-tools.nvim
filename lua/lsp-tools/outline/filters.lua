local M = {}

local registered = {}
local discovered = {}
local missing = {}
local empty = {}
local filter_modes = { compact = true, sections = true, structure = true }

local kind = vim.lsp.protocol.SymbolKind
local callables = {
  [kind.Function] = true,
  [kind.Method] = true,
  [kind.Constructor] = true,
}
local containers = {
  [kind.Module] = true,
  [kind.Namespace] = true,
  [kind.Package] = true,
  [kind.Class] = true,
  [kind.Enum] = true,
  [kind.Interface] = true,
  [kind.Struct] = true,
}

local function compact(node)
  if not (callables[node.kind] or containers[node.kind]) then
    return false
  end

  local parent = node.parent
  while parent do
    if callables[parent.kind] then
      return false
    end

    parent = parent.parent
  end

  return true
end

local function supports(mode, filters)
  return mode == "all" or mode == "compact" or filter_modes[mode] and filters[mode] ~= nil
end

local function validate(spec)
  assert(type(spec) == "table", "outline filters must be a table")

  for name, value in pairs(spec) do
    if name == "default_mode" then
      assert(type(value) == "string" and supports(value, spec), "invalid outline filter default_mode")
    else
      assert(filter_modes[name] and type(value) == "function", "invalid outline filter: " .. tostring(name))
    end
  end

  return vim.tbl_extend("force", {}, spec)
end

function M.register(filetype, spec)
  assert(type(filetype) == "string" and filetype ~= "", "outline filters require a filetype")
  registered[filetype] = spec ~= nil and validate(spec) or nil
end

local function for_filetype(filetype)
  local filters = registered[filetype] or discovered[filetype]
  if filters then
    return filters
  end

  if filetype:match("^[%w_%-]+$") then
    local runtimepath = vim.o.runtimepath
    if missing[filetype] ~= runtimepath then
      local path = "lua/lsp-tools/outline/filters/" .. filetype .. ".lua"
      if #vim.api.nvim_get_runtime_file(path, false) > 0 then
        filters = validate(require("lsp-tools.outline.filters." .. filetype))
        discovered[filetype] = filters

        return filters
      end

      missing[filetype] = runtimepath
    end
  end

  return empty
end

function M.view(context, configured_mode, show_all)
  local filters = for_filetype(context.filetype)
  local default_mode = filters.default_mode or "all"
  local mode = configured_mode == "auto" and default_mode or configured_mode
  if not supports(mode, filters) then
    mode = "all"
  end

  if show_all == true then
    mode = "all"
  elseif show_all == false and mode == "all" then
    mode = default_mode ~= "all" and default_mode or "compact"
  end

  local filter = filters[mode] or mode == "compact" and compact
  if filter then
    return mode, function(node)
      return filter(node, context)
    end
  end

  return mode
end

return M
