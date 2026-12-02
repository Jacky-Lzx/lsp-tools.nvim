local M = {}
local api = vim.api
local config = require("lsp-tools.config")
local keymap = require("base_tools.keymap")

local function expand_leaders(lhs)
  return (
    lhs
      :gsub("<[Ll]ocal[Ll]eader>", function()
        return vim.g.maplocalleader or "\\"
      end)
      :gsub("<[Ll]eader>", function()
        return vim.g.mapleader or "\\"
      end)
  )
end

function M.label(lhs)
  return vim.fn.keytrans(vim.keycode(expand_leaders(lhs)))
end

local function key_id(lhs)
  -- Keep distinct mappings such as <Tab> and <C-I> distinct during overlays.
  return (expand_leaders(lhs):gsub("<[^<>]+>", string.lower):gsub("<space>", " "))
end

local function key_list(value)
  if type(value) == "string" then
    return { value }
  end
  return value or {}
end

local function resolve_bindings(ordered, definitions, expand, ui, opts)
  local effective, sequence = {}, {}
  local function put(lhs, actions, desc)
    lhs = expand(lhs)
    local id = key_id(lhs)
    local binding = { lhs = lhs, actions = actions, desc = desc, id = id }
    effective[id] = binding
    sequence[#sequence + 1] = binding
  end
  local function apply_legacy(overrides)
    for _, def in ipairs(ordered) do
      local action = def.action
      local value = overrides and overrides[action]
      if definitions[action] == def and value ~= nil then
        for id, binding in pairs(effective) do
          if vim.tbl_contains(binding.actions, action) then
            binding.actions = vim.tbl_filter(function(entry)
              return entry ~= action
            end, binding.actions)
            if #binding.actions == 0 then
              effective[id] = nil
            end
          end
        end
        for _, lhs in ipairs(key_list(value)) do
          put(lhs, { action })
        end
      end
    end
  end
  local function apply_layer(layer)
    apply_legacy(layer.keymaps)
    local spec = layer.keymap
    if not spec then
      return
    end
    if spec.strategy == "replace" then
      effective = {}
    end
    for lhs, value in pairs(spec.bindings or {}) do
      if value == false then
        effective[key_id(expand(lhs))] = nil
      end
    end
    for _, binding in ipairs(keymap.resolve(spec.bindings, { defaults = {} })) do
      local actions = vim.tbl_filter(function(action)
        return type(action) == "function" or definitions[action] ~= nil
      end, binding.actions)
      if #actions > 0 then
        put(binding.lhs, actions, binding.desc)
      end
    end
  end
  for _, def in ipairs(ordered) do
    if definitions[def.action] == def then
      for _, lhs in ipairs(key_list(def.keys)) do
        put(lhs, { def.action })
      end
    end
  end
  apply_layer(ui)
  apply_layer(opts)

  return vim.tbl_filter(function(binding)
    return effective[binding.id] == binding
  end, sequence)
end

function M.new(buf, opts)
  opts = opts or {}
  local ui = config.get("ui")
  local prefix = opts.key_prefix or ui.key_prefix
  local definitions, ordered = {}, {}
  local function expand(lhs)
    return (lhs:gsub("<prefix>", function()
      return prefix
    end))
  end
  local self = { buf = buf, entries = {}, actions = {}, options = opts }
  function self:resolve(action, default)
    local value = (self.options.keymaps or {})[action]
    if value == nil then
      value = ui.keymaps[action]
    end
    if value == nil then
      value = default
    end
    return vim.tbl_map(expand, key_list(value))
  end
  function self:map(action, default, callback, desc)
    if ui.keymap or opts.keymap then
      local definition = { action = action, keys = default, callback = callback, desc = desc or action }
      definitions[action] = definition
      ordered[#ordered + 1] = definition
      self.actions[action] = {}
      return
    end
    for _, lhs in ipairs(self.actions[action] or {}) do
      local label = M.label(lhs)
      if self.entries[label] and self.entries[label].action == action then
        pcall(vim.keymap.del, "n", lhs, { buffer = self.buf })
        self.entries[label] = nil
      end
    end
    local keys = self:resolve(action, default)
    self.actions[action] = keys
    for _, lhs in ipairs(keys) do
      local label = M.label(lhs)
      local previous = self.entries[label]
      if previous and previous.action ~= action then
        self.actions[previous.action] = vim.tbl_filter(function(key)
          return M.label(key) ~= label
        end, self.actions[previous.action] or {})
      end
      vim.keymap.set("n", lhs, callback, { buffer = self.buf, silent = true, desc = desc or action })
      self.entries[label] = { lhs = label, desc = desc or action, action = action }
    end
    return keys
  end
  function self:apply()
    if #ordered == 0 then
      return
    end

    local bindings = resolve_bindings(ordered, definitions, expand, ui, opts)
    local function run(action)
      local def = definitions[action]
      return def ~= nil and def.callback() ~= false
    end
    local installed = {}
    for _, binding in ipairs(bindings) do
      local descriptions = vim.tbl_map(function(action)
        return type(action) == "string" and definitions[action].desc or "Custom action"
      end, binding.actions)
      binding.desc = binding.desc or table.concat(descriptions, " / ")
      binding.callback = function()
        for _, action in ipairs(binding.actions) do
          if not api.nvim_buf_is_valid(buf) then
            return
          end
          if type(action) == "string" then
            if run(action) then
              return
            end
          elseif action({ buf = buf, run = run }) then
            return
          end
        end
      end
      vim.keymap.set("n", binding.lhs, binding.callback, { buffer = buf, silent = true, desc = binding.desc })
      installed[binding.callback] = binding
    end
    -- Read back the surviving native mappings for help and action hints.
    for _, mapping in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
      local binding = installed[mapping.callback]
      if binding then
        binding.label = vim.fn.keytrans(mapping.lhsraw)
      end
    end
    for _, binding in ipairs(bindings) do
      if binding.label then
        local first = binding.actions[1]
        self.entries[binding.label] = {
          lhs = binding.label,
          desc = binding.desc,
          action = type(first) == "string" and first or nil,
        }
        for _, action in ipairs(binding.actions) do
          if type(action) == "string" then
            table.insert(self.actions[action], binding.lhs)
          end
        end
      end
    end
  end
  function self:legacy(lhs, callback, desc, kind)
    local action = ({
      r = "refresh",
      f = "follow",
      b = "return_source",
      y = "copy",
      gx = "open_link",
      a = "fix",
      A = "fix_next",
      p = "preview",
      g = "callsite",
      d = "direction",
      h = "collapse",
      l = "expand",
      ["<Tab>"] = "expand",
      ["<CR>"] = "jump",
      ["]d"] = "next",
      ["[d"] = "previous",
    })[lhs] or lhs
    if lhs == "l" and kind == "inspect" then
      action = "log"
    end
    local default = lhs:match("^%a$") and "<prefix>" .. lhs or lhs
    if action == "expand" then
      default = { "<Tab>", "<prefix>l" }
    end
    return self:map(action, default, callback, desc or action:gsub("_", " "))
  end
  function self:hint()
    local key = (self.actions.help or {})[1]
    return key and (M.label(key) .. " key bindings") or ""
  end
  function self:close_help()
    if self.help and api.nvim_win_is_valid(self.help) then
      api.nvim_win_close(self.help, true)
    end
    self.help = nil
  end
  function self:show_help(win)
    self:close_help()
    local entries = vim.tbl_values(self.entries)
    table.sort(entries, function(a, b)
      return a.lhs < b.lhs
    end)
    local lines = {}
    for _, entry in ipairs(entries) do
      lines[#lines + 1] = ("  %-18s %s"):format(entry.lhs, entry.desc)
    end
    local buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].bufhidden, vim.bo[buf].modifiable = "wipe", false
    vim.bo[buf].filetype = "lsp-tools-results"
    local width, height = math.max(1, math.min(76, vim.o.columns - 4)), math.max(1, math.min(#lines, vim.o.lines - 6))
    self.help = api.nvim_open_win(buf, true, {
      relative = "editor",
      row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
      col = math.max(0, math.floor((vim.o.columns - width) / 2)),
      width = width,
      height = height,
      style = "minimal",
      border = "rounded",
      title = " Tool keys ",
    })
    require("lsp-tools.window").apply(self.help)
    vim.keymap.set("n", "<Esc>", function()
      self:close_help()
      if api.nvim_win_is_valid(win) then
        api.nvim_set_current_win(win)
      end
    end, { buffer = buf, nowait = true, desc = "Close key bindings help" })
  end
  return self
end
return M
