local M = {}
local registry = require("base_tools.user_command").new()

local commands = {
  { name = "LspToolsInfo", method = "inspect", desc = "Inspect LSP clients, roots, providers and requests" },
  { name = "LspToolsOutline", method = "toggle_outline", feature = "outline" },
  { name = "LspToolsOutlineOpen", method = "open_outline", feature = "outline" },
  { name = "LspToolsOutlineClose", method = "close_outline", feature = "outline" },
}

function M.setup(tools, enabled)
  local definitions = {}
  for _, command in ipairs(commands) do
    if not command.feature or enabled[command.feature] then
      definitions[#definitions + 1] = {
        command.name,
        function()
          return tools[command.method]()
        end,
        { desc = command.desc or command.name },
      }
    end
  end
  registry.create_many(definitions)
end

function M.dispose()
  for _, command in ipairs(commands) do
    registry.delete(command.name)
  end
end

return M
