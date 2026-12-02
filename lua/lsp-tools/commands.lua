local M = {}
local registry = require("base_tools.user_command").new()

local name = "LspTools"
local panel_actions = { "toggle", "open", "close" }

local function show_info()
  return require("lsp-tools.info").show()
end

function M.setup(tools, enabled)
  local actions, items = {}, {}

  local function add_item(id, label, run)
    items[#items + 1] = { id = id, label = label, run = run }
  end

  local function add_simple(command, label, available, run)
    actions[#actions + 1] = {
      name = command,
      nargs = 0,
      run = function()
        return run()
      end,
    }
    if available then
      add_item(command, label, run)
    end
  end

  local function add_choice(command, label, available, values, option, run)
    actions[#actions + 1] = {
      name = command,
      nargs = "?",
      complete = { values },
      run = function(args)
        local value = args.fargs[2]
        assert(
          not value or vim.tbl_contains(values, value),
          ("Use :%s %s [%s]"):format(name, command, table.concat(values, "/"))
        )
        if value then
          return run({ [option] = value })
        end
        return run()
      end,
    }
    if available then
      add_item(command, label, run)
    end
  end

  local function add_panel(command, label, available, handlers)
    actions[#actions + 1] = {
      name = command,
      nargs = "?",
      complete = { panel_actions },
      run = function(args)
        local run = handlers[args.fargs[2] or "toggle"]
        assert(run, ("Use :%s %s [toggle/open/close]"):format(name, command))
        return run()
      end,
    }
    if available then
      for _, action in ipairs(panel_actions) do
        local verb = action:sub(1, 1):upper() .. action:sub(2)
        add_item(command .. " " .. action, verb .. " " .. label, handlers[action])
      end
    end
  end

  local function add_results_panel(command, label, id, open)
    add_panel(command, label, enabled.results, {
      toggle = function()
        return open({ id = id, toggle = true })
      end,
      open = function()
        return open({ id = id, toggle = false })
      end,
      close = function()
        return tools.close_results(id)
      end,
    })
  end

  add_simple("info", "Show LSP status", true, show_info)
  add_choice(
    "inspect",
    "Inspect LSP details",
    enabled.inspect,
    { "overview", "servers", "providers", "requests" },
    "view",
    tools.inspect
  )
  add_panel("outline", "Outline", enabled.outline, {
    toggle = tools.toggle_outline,
    open = tools.open_outline,
    close = tools.close_outline,
  })
  add_panel("diagnostic", "diagnostic details", enabled.diagnostics, {
    toggle = tools.toggle_diagnostic,
    open = tools.diagnostic,
    close = tools.close_diagnostic,
  })
  add_results_panel("diagnostics", "diagnostic results", "diagnostics", tools.diagnostics)
  add_results_panel("quickfix", "Quickfix results", "qflist", tools.quickfix)
  add_results_panel("loclist", "location-list results", "loclist", tools.loclist)
  add_results_panel("locations", "LSP locations", "lsp", tools.locations)
  add_simple("pick_diagnostics", "Search diagnostics", enabled.pickers, tools.pick_diagnostics)
  add_simple("hover", "Pin hover documentation", enabled.hover, tools.hover)
  add_simple("code_action", "Choose a code action", enabled.code_actions, tools.code_action)
  add_simple("link", "Open the link under the cursor", enabled.links, tools.open_link)
  actions[#actions + 1] = {
    name = "rename",
    nargs = "?",
    run = function(args)
      return tools.rename(args.fargs[2])
    end,
  }
  if enabled.rename then
    add_item("rename", "Rename the symbol under the cursor", tools.rename)
  end
  add_choice(
    "call_hierarchy",
    "Open call hierarchy",
    enabled.hierarchy,
    { "incoming", "outgoing" },
    "direction",
    tools.call_hierarchy
  )
  add_choice(
    "type_hierarchy",
    "Open type hierarchy",
    enabled.hierarchy,
    { "supertypes", "subtypes" },
    "direction",
    tools.type_hierarchy
  )

  registry.create_group(name, {
    default = "menu",
    menu = {
      select = function(entries, opts, on_choice)
        local ok, adapter = pcall(require, "selection_tools.command_menu")
        local select = ok and adapter or vim.ui.select
        return select(entries, opts, on_choice)
      end,
      items = function()
        return vim.deepcopy(items)
      end,
    },
    actions = actions,
  }, { desc = "Choose an LSP tool or run an action" })
end

function M.dispose()
  registry.delete(name)
end

return M
