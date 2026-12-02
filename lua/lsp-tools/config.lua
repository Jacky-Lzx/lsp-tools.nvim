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

local boolean_value = validators.type("boolean")
local string_value = validators.type("string")
local table_value = validators.type("table")
local function_value = validators.type("function")
local false_value = validators.one_of({ false })

local keymap_field = { replace = true, validate = validators.optional(validators.keymap()) }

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

local positive_number = validators.range(0, nil, { exclusive_min = true })
local optional_positive = { validate = validators.optional(positive_number) }
local optional_nonnegative_integer = { validate = validators.optional(validators.integer(0)) }
local optional_boolean = { validate = validators.optional(boolean_value) }
local optional_function = { validate = validators.optional(function_value) }

local common_fields = {
  keymap = keymap_field,
  request_timeout = optional_positive,
  resolve_timeout = optional_positive,
  advance_timeout = optional_positive,
  width = optional_positive,
  min_width = optional_positive,
  max_width = optional_positive,
  height = optional_positive,
  max_nodes = optional_positive,
  max_depth = optional_positive,
  max_items = optional_positive,
  debounce = { validate = validators.optional(validators.range(0)) },
  indent = optional_nonnegative_integer,
  open = optional_function,
  fallback = optional_function,
  validate = optional_function,
}

local diff_fields = {
  backend = { default = "vim", validate = validators.one_of({ "native", "vim", "delta" }) },
  native = {
    fields = {
      decorations = optional_boolean,
      file_header = optional_boolean,
      line_numbers = optional_boolean,
      syntax = optional_boolean,
      word_diff = optional_boolean,
      ft = { validate = validators.optional(string_value) },
      highlights = optional_function,
    },
  },
  delta = {
    fields = {
      command = { default = "delta", validate = string_value },
      args = { default = {}, validate = validators.list_of(string_value) },
      timeout = { default = 2000, validate = positive_number },
    },
  },
}

local preview_fraction = { validate = validators.optional(validators.range(0, 1, { exclusive_min = true })) }
local tool_fields = {
  breadcrumbs = {
    keymap = keymap_field,
    winbar = { default = false, validate = boolean_value },
    separator = { default = " › ", validate = string_value },
    debounce = { default = 200, validate = positive_number },
    request_timeout = { default = 3000, validate = positive_number },
    mode = { default = "all", validate = validators.one_of({ "all", "auto", "sections" }) },
    icons = { default = breadcrumb_icons, validate = validators.any_of(table_value, false_value) },
    client_name = { validate = validators.optional(validators.any_of(string_value, false_value)) },
    client_filter = { validate = validators.optional(validators.any_of(function_value, false_value)) },
  },
  code_actions = vim.tbl_extend("force", diff_fields, {
    request_timeout = { default = 3000, validate = positive_number },
    resolve_timeout = { default = 3000, validate = positive_number },
    picker = { default = {} },
  }),
  rename = vim.tbl_extend("force", diff_fields, {
    request_timeout = { default = 3000, validate = positive_number },
    picker = { default = {} },
    input = { default = false, validate = validators.any_of(false_value, function_value) },
  }),
  hover = {
    float = {
      default_choice = "off",
      choices = {
        off = { value = false },
        options = {
          fields = {
            on_render = optional_function,
            max_width = { validate = validators.optional(validators.integer(1)) },
            max_height = { validate = validators.optional(validators.integer(1)) },
          },
        },
      },
    },
  },
  pickers = {
    request_timeout = { default = 3000, validate = positive_number },
    debounce = { default = 100, validate = validators.range(0) },
    jump_single = { default = true, validate = boolean_value },
    include_current = { default = false, validate = boolean_value },
    include_declaration = { default = true, validate = boolean_value },
    picker = { default = {}, validate = table_value },
  },
  inspect = {
    width = { default = 0.7, validate = positive_number },
    height = { default = 0.65, validate = positive_number },
    wrap = { default = true, validate = boolean_value },
  },
  diagnostics = {
    width = { default = 0.35, validate = positive_number },
    request_timeout = { default = 3000, validate = positive_number },
    advance_timeout = { default = 5000, validate = positive_number },
  },
  results = {
    history = optional_nonnegative_integer,
    presets = {
      validate = validators.optional(validators.any_of(false_value, validators.map_of(table_value, string_value))),
    },
    preview = {
      default_choice = "off",
      choices = {
        off = { value = false },
        options = {
          fields = {
            before = optional_nonnegative_integer,
            after = optional_nonnegative_integer,
            layout = { validate = validators.optional(validators.one_of({ "float", "right", "bottom" })) },
            width = preview_fraction,
            height = preview_fraction,
          },
        },
      },
    },
  },
  outline = { mode = { validate = validators.optional(validators.one_of({ "auto", "all", "sections", "structure" })) } },
  lightbulb = { text = { validate = validators.optional(validators.nonempty_string()) } },
}

local tool_configs = {}

-- Resolve and validate options without importing a tool's implementation.
function M.tool(name, opts)
  return tool_configs[name]:resolve({ [name] = opts })[name]
end

local options = {}
for _, name in ipairs(M.tools) do
  local fields = tool_fields[name] or {}
  if name ~= "breadcrumbs" then
    fields = vim.tbl_extend("force", common_fields, fields)
  end
  local schema = config.new({ [name] = { fields = fields } })
  tool_configs[name] = schema
  options[name] = {
    -- Breadcrumbs consumes the defaults from the plugin store. Other tools resolve their own options.
    default = name == "breadcrumbs" and schema:get(name) or nil,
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
  ui = { fields = { keymap = keymap_field } },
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
