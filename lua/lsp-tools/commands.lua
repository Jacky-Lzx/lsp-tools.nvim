local M = {}
local registry = require("base_tools.user_command").new()

local name = "LspTools"
local inspect_views = { "overview", "servers", "providers", "requests" }
local outline_actions = {
  { name = "toggle", label = "Toggle Outline", method = "toggle_outline" },
  { name = "open", label = "Open Outline", method = "open_outline" },
  { name = "close", label = "Close Outline", method = "close_outline" },
}

local function show_info()
  return require("lsp-tools.info").show()
end

function M.setup(tools, enabled)
  local outline_names = vim.tbl_map(function(action)
    return action.name
  end, outline_actions)

  registry.create_group(name, {
    default = "menu",
    menu = {
      select = function(items, opts, on_choice)
        local ok, adapter = pcall(require, "selection_tools.command_menu")
        local select = ok and adapter or vim.ui.select
        return select(items, opts, on_choice)
      end,
      items = function()
        local items = { { id = "info", label = "Show LSP status", run = show_info } }
        if enabled.inspect then
          items[#items + 1] = { id = "inspect", label = "Inspect LSP details", run = tools.inspect }
        end
        if enabled.outline then
          for _, action in ipairs(outline_actions) do
            items[#items + 1] = {
              id = "outline " .. action.name,
              label = action.label,
              run = tools[action.method],
            }
          end
        end
        return items
      end,
    },
    actions = {
      {
        name = "info",
        run = function(command)
          assert(#command.fargs == 1, "Use :LspTools info")
          return show_info()
        end,
      },
      {
        name = "inspect",
        complete = { inspect_views },
        run = function(command)
          local view = command.fargs[2]
          assert(
            #command.fargs <= 2 and (not view or vim.tbl_contains(inspect_views, view)),
            "Use :LspTools inspect [overview/servers/providers/requests]"
          )
          if not view then
            return tools.inspect()
          end
          return tools.inspect({ view = view })
        end,
      },
      {
        name = "outline",
        complete = { outline_names },
        run = function(command)
          local requested = command.fargs[2] or "toggle"
          local action = vim.iter(outline_actions):find(function(candidate)
            return candidate.name == requested
          end)
          assert(action and #command.fargs <= 2, "Use :LspTools outline [toggle/open/close]")
          return tools[action.method]()
        end,
      },
    },
  }, { desc = "Choose an LSP tool or run an action" })
end

function M.dispose()
  registry.delete(name)
end

return M
