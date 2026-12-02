local M = {}
local validators = require("base_tools.config.validators")

local nonempty_string = validators.nonempty_string()
local strings = validators.list_of(nonempty_string)
local function nonempty_strings(value)
  local valid, message = strings(value)
  if not valid then
    return false, message
  end
  return #value > 0, "must not be empty"
end

local command = validators.any_of(validators.type("function"), nonempty_strings)
local fields = {
  { "filetypes", strings },
  { "root_markers", validators.list_of(validators.any_of(nonempty_string, nonempty_strings)) },
  { "root_dir", validators.any_of(validators.type("string"), validators.type("function")) },
  { "workspace_required", validators.type("boolean") },
  { "settings", validators.type("table") },
  { "capabilities", validators.type("table") },
}

local function validate(rule, value, path)
  local valid, message = rule(value)
  assert(valid, path .. " " .. (message or "is invalid"))
end

function M.name(name)
  assert(
    type(name) == "string" and name:match("^[%w_][%w_.%-]*$") and name ~= "_configs",
    "servers keys must be nonempty LSP config names without paths or wildcards"
  )
end

-- Validate native fields without running commands, root callbacks or client hooks.
-- Unknown fields are passed through for server-specific extensions.
function M.validate(name, config, complete)
  local prefix = "servers." .. name .. "."
  if complete or config.cmd ~= nil then
    validate(command, config.cmd, prefix .. "cmd")
  end
  for _, field in ipairs(fields) do
    local name, rule = field[1], field[2]
    if config[name] ~= nil then
      validate(rule, config[name], prefix .. name)
    end
  end
end

return M
