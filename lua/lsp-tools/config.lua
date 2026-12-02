local M = {}
local config = require("base_tools.config")
local validators = require("base_tools.config.validators")

M.tools = {
  "code_actions",
  "references",
  "rename",
  "outline",
  "breadcrumbs",
  "lightbulb",
  "linked_editing",
  "diagnostics",
  "hover",
  "links",
  "inspect",
  "hierarchy",
  "results",
  "pickers",
}

local string_value = validators.type("string")
local false_value = validators.one_of({ false })
local action_keys = validators.any_of(false_value, string_value, validators.list_of(string_value))

local function validate_keymap(value)
  if type(value) ~= "table" then
    return false, "must be a table"
  end
  for key in pairs(value) do
    if key ~= "strategy" and key ~= "bindings" then
      return false, "unknown field " .. tostring(key)
    end
  end
  if value.strategy ~= nil and value.strategy ~= "merge" and value.strategy ~= "replace" then
    return false, "strategy must be 'merge' or 'replace'"
  end
  local ok, parsed = pcall(require("base_tools.keymap").resolve, value.bindings, { name = "bindings", defaults = {} })
  if not ok then
    return false, tostring(parsed)
  end
  return true
end

local ui_fields = {
  key_prefix = { default = "<LocalLeader>", validate = validators.nonempty_string() },
  keymaps = { default = {}, validate = validators.map_of(action_keys, string_value) },
  keymap = { replace = true, validate = validators.optional(validate_keymap) },
}

-- An explicitly updated keymap is a complete specification for its configuration layer.
function M.merge_update(previous, patch)
  local candidate = vim.tbl_deep_extend("force", {}, previous, patch)
  if type(patch.ui) == "table" and patch.ui.keymap ~= nil then
    candidate.ui.keymap = patch.ui.keymap
  end
  for name, opts in pairs(patch.options) do
    if opts.keymap ~= nil then
      candidate.options[name].keymap = opts.keymap
    end
  end
  return candidate
end

local breadcrumb_icons = vim.deepcopy(require("lsp-tools.symbols.icons"))
breadcrumb_icons.get = nil

local function positive_delay(value)
  return type(value) == "number" and value > 0 and value < math.huge, "must be a finite positive number"
end

local breadcrumb_fields = {
  winbar = { default = false, validate = validators.type("boolean") },
  separator = { default = " › ", validate = string_value },
  debounce = { default = 200, validate = positive_delay },
  request_timeout = { default = 3000, validate = positive_delay },
  mode = { default = "all", validate = validators.one_of({ "all", "auto", "sections" }) },
  icons = { default = breadcrumb_icons, validate = validators.any_of(validators.type("table"), false_value) },
  client_name = { validate = validators.optional(validators.any_of(string_value, false_value)) },
  client_filter = { validate = validators.optional(validators.any_of(validators.type("function"), false_value)) },
}

function M.diff(config)
  assert(
    config.backend == "native" or config.backend == "vim" or config.backend == "delta",
    "backend must be 'native', 'vim' or 'delta'"
  )
  if config.native ~= nil then
    assert(type(config.native) == "table", "native must be a table")
    for _, key in ipairs({ "line_numbers", "file_header", "syntax", "word_diff", "decorations" }) do
      assert(config.native[key] == nil or type(config.native[key]) == "boolean", "native." .. key .. " must be boolean")
    end
    assert(
      config.native.highlights == nil or type(config.native.highlights) == "function",
      "native.highlights must be a function"
    )
    assert(config.native.ft == nil or type(config.native.ft) == "string", "native.ft must be a filetype string")
  end
  assert(type(config.delta) == "table", "delta must be a table")
  assert(type(config.delta.command) == "string", "delta.command must be an executable name or path")
  assert(type(config.delta.args) == "table" and vim.islist(config.delta.args), "delta.args must be a list")
  for _, arg in ipairs(config.delta.args) do
    assert(type(arg) == "string", "delta.args must contain strings")
  end
  assert(type(config.delta.timeout) == "number" and config.delta.timeout > 0, "delta.timeout must be positive")
end

-- Validate supplied options without importing the implementation or its defaults.
function M.tool(name, opts)
  for key, field in pairs(ui_fields) do
    if opts[key] ~= nil then
      local valid, message = field.validate(opts[key])
      assert(valid, name .. "." .. key .. " " .. (message or "is invalid"))
    end
  end
  if name == "breadcrumbs" then
    return
  end
  if name == "hover" and opts.float ~= nil then
    assert(opts.float == false or type(opts.float) == "table", "hover.float must be false or a table")
    if type(opts.float) == "table" then
      assert(
        opts.float.on_render == nil or type(opts.float.on_render) == "function",
        "hover.float.on_render must be a function"
      )
      for _, key in ipairs({ "max_width", "max_height" }) do
        local value = opts.float[key]
        assert(
          value == nil or type(value) == "number" and value >= 1 and value % 1 == 0,
          "hover.float." .. key .. " must be a positive integer"
        )
      end
    end
  end
  if name == "pickers" then
    for _, key in ipairs({ "jump_single", "include_current", "include_declaration" }) do
      assert(opts[key] == nil or type(opts[key]) == "boolean", "pickers." .. key .. " must be boolean")
    end
    assert(opts.picker == nil or type(opts.picker) == "table", "pickers.picker must be a table")
  end
  if name == "inspect" then
    assert(opts.wrap == nil or type(opts.wrap) == "boolean", "inspect.wrap must be boolean")
  end
  if name == "results" and opts.history ~= nil then
    assert(
      type(opts.history) == "number" and opts.history >= 0 and opts.history % 1 == 0,
      "results.history must be a nonnegative integer"
    )
  end
  if name == "results" and opts.presets then
    assert(type(opts.presets) == "table", "results.presets must be a table")
    for key, value in pairs(opts.presets) do
      assert(type(key) == "string" and type(value) == "table", "presets must map names to filter tables")
    end
  end
  if name == "results" and opts.preview then
    assert(type(opts.preview) == "table", "results.preview must be a table")
    for _, key in ipairs({ "before", "after" }) do
      local value = opts.preview[key]
      assert(
        value == nil or type(value) == "number" and value >= 0 and value % 1 == 0,
        "preview context must be a nonnegative integer"
      )
    end
    assert(
      opts.preview.layout == nil or vim.tbl_contains({ "float", "right", "bottom" }, opts.preview.layout),
      "invalid preview layout"
    )
    for _, key in ipairs({ "width", "height" }) do
      assert(
        opts.preview[key] == nil
          or type(opts.preview[key]) == "number" and opts.preview[key] > 0 and opts.preview[key] <= 1,
        "preview size must be a fraction between 0 and 1"
      )
    end
  end
  for _, key in ipairs({
    "request_timeout",
    "resolve_timeout",
    "advance_timeout",
    "width",
    "min_width",
    "max_width",
    "max_nodes",
    "max_depth",
    "height",
    "max_items",
  }) do
    if opts[key] ~= nil then
      assert(type(opts[key]) == "number" and opts[key] > 0, name .. "." .. key .. " must be positive")
    end
  end
  if opts.debounce ~= nil then
    assert(type(opts.debounce) == "number" and opts.debounce >= 0, name .. ".debounce must be nonnegative")
  end
  if opts.indent ~= nil then
    assert(
      type(opts.indent) == "number" and opts.indent >= 0 and opts.indent % 1 == 0,
      "outline.indent must be a nonnegative integer"
    )
  end
  if name == "outline" then
    if opts.mode ~= nil then
      assert(vim.tbl_contains({ "auto", "all", "sections", "structure" }, opts.mode), "invalid " .. name .. ".mode")
    end
  end
  if name == "lightbulb" and opts.text ~= nil then
    assert(type(opts.text) == "string" and opts.text ~= "", "lightbulb text must not be empty")
  end
  for _, key in ipairs({ "open", "fallback", "validate" }) do
    if opts[key] ~= nil then
      assert(type(opts[key]) == "function", name .. "." .. key .. " must be a function")
    end
  end
  if name == "rename" and opts.input ~= nil then
    assert(opts.input == false or type(opts.input) == "function", "rename.input must be a function or false")
  end
  if name == "rename" or name == "code_actions" then
    M.diff(
      vim.tbl_deep_extend("force", { backend = "vim", delta = { command = "delta", args = {}, timeout = 2000 } }, opts)
    )
  end
end

local options = {}
for _, name in ipairs(M.tools) do
  options[name] = {
    fields = name == "breadcrumbs" and breadcrumb_fields or nil,
    validate = function(value, get)
      if get("enabled", name) then
        M.tool(name, value)
      end
      return true
    end,
  }
end

M.settings = config.new({
  enabled = { default = {}, validate = validators.map_of(validators.type("boolean"), string_value) },
  options = { fields = options },
  ui = { fields = ui_fields },
})

local applying

function M.get(...)
  if not applying then
    return M.settings:get(...)
  end
  return vim.deepcopy(select("#", ...) == 0 and applying or vim.tbl_get(applying, ...))
end

-- Setup hooks and opened tool windows read the candidate while it is being applied.
function M.with_candidate(candidate, apply)
  applying = candidate
  local ok, err = pcall(apply)
  applying = nil
  return ok, err
end

return M
