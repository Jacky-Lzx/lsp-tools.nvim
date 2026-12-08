local M = {}

local registered = {}
local discovered = {}
local missing = {}
local empty = { modes = {}, default_mode = "all", breadcrumbs_default_mode = "all" }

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

local builtins = {
  all = { label = "All" },
  compact = { label = "Compact", include = compact },
}

local function add_mode(modes, name, mode)
  assert(type(name) == "string" and name ~= "" and name ~= "auto" and name ~= "all", "invalid outline mode name")
  assert(not modes[name], "duplicate outline mode: " .. name)
  assert(type(mode) == "table" and type(mode.include) == "function", "outline mode needs an include filter: " .. name)
  local label = mode.label
  assert(label == nil or type(label) == "string" and label ~= "", "invalid outline mode label: " .. name)
  modes[name] = { label = label or name:gsub("^%l", string.upper), include = mode.include }
end

local function default_mode(modes, name, fallback, field)
  if name == nil then
    return fallback
  end
  assert(type(name) == "string" and (modes[name] or builtins[name]), "invalid outline filter " .. field)
  return name
end

local function validate(spec)
  assert(type(spec) == "table", "outline filters must be a table")
  assert(spec.modes == nil or type(spec.modes) == "table", "outline modes must be a table")

  local modes = {}
  for name, mode in pairs(spec.modes or {}) do
    add_mode(modes, name, mode)
  end
  -- Accept the flat predicate form used by existing filetype adapters.
  for name, value in pairs(spec) do
    if name ~= "default_mode" and name ~= "breadcrumbs_default_mode" and name ~= "modes" then
      add_mode(modes, name, { include = value })
    end
  end

  -- Breadcrumbs auto used the sections predicate in legacy specs.
  local legacy_breadcrumbs = type(spec.sections) == "function" and "sections" or "all"
  return {
    modes = modes,
    default_mode = default_mode(modes, spec.default_mode, "all", "default_mode"),
    breadcrumbs_default_mode = default_mode(
      modes,
      spec.breadcrumbs_default_mode,
      legacy_breadcrumbs,
      "breadcrumbs_default_mode"
    ),
  }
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

local function resolve_mode(spec, configured, fallback)
  local name = configured == "auto" and fallback or configured
  return (spec.modes[name] or builtins[name]) and name or "all"
end

local function bind_filter(mode, context)
  local include = mode.include
  if include then
    return function(node)
      return include(node, context)
    end
  end
end

function M.view(context, configured_mode, selected_mode)
  local spec = for_filetype(context.filetype)
  local mode = (spec.modes[selected_mode] or builtins[selected_mode]) and selected_mode
    or resolve_mode(spec, configured_mode, spec.default_mode)
  local definition = spec.modes[mode] or builtins[mode]
  return mode, bind_filter(definition, context), definition.label
end

function M.next_mode(filetype, mode)
  if mode == "all" then
    return "compact"
  end

  local names = vim.tbl_keys(for_filetype(filetype).modes)
  table.sort(names)
  for _, name in ipairs(names) do
    if name ~= "compact" and (mode == "compact" or name > mode) then
      return name
    end
  end
  return "all"
end

function M.breadcrumbs(context, configured_mode)
  if configured_mode == "all" then
    return
  end

  local spec = for_filetype(context.filetype)
  local mode = resolve_mode(spec, configured_mode, spec.breadcrumbs_default_mode)
  return bind_filter(spec.modes[mode] or builtins[mode], context)
end

return M
