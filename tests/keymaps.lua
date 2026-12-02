vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
vim.g.mapleader = ","
vim.g.maplocalleader = " x"
local tools, api = require("lsp-tools"), vim.api
tools.setup({
  code_actions = false,
  references = false,
  breadcrumbs = false,
  outline = false,
  results = true,
  hover = { keymap = { bindings = { ["<LocalLeader>f"] = false } } },
  ui = { keymap = { bindings = { ["<LocalLeader>y"] = false } } },
})
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local refreshed = 0
local v = tools.results({ { bufnr = api.nvim_get_current_buf(), text = "hello" } }, {
  focus = true,
  keymap = { bindings = { ["<LocalLeader>p"] = false, ["<F6>"] = "refresh" } },
  refresh = function()
    refreshed = refreshed + 1
  end,
})
check(
  vim.fn.maparg("<LocalLeader>p", "n") == "" and not v.keymaps["<Space>xp"],
  "disabled actions install no key or help row"
)
vim.fn.maparg("<F6>", "n", false, true).callback()
check(
  refreshed == 1 and v.keymaps["<F6>"] and vim.fn.maparg("<LocalLeader>r", "n") ~= "",
  "custom and default keys both invoke refresh"
)
check(vim.fn.maparg("g", "n") == "" and vim.fn.maparg("f", "n") == "", "native motions stay available")
vim.fn.maparg("<LocalLeader>?", "n", false, true).callback()
check(
  v.help and not table.concat(api.nvim_buf_get_lines(v.help.buf, 0, -1, false), "\n"):find("Preview source", 1, true),
  "help reflects the effective action configuration"
)
vim.fn.maparg("<LocalLeader>?", "n", false, true).callback()
check(not v.help and api.nvim_get_current_win() == v.win, "help closes using the local leader")
check(
  not pcall(tools.setup, { ui = { keymaps = { preview = "p" } } }) and api.nvim_win_is_valid(v.win),
  "legacy configuration is rejected without closing the view"
)
for _, opts in ipairs({ { ui = { key_prefix = "x" } }, { results = { key_prefix = "x" } } }) do
  local ok, err = pcall(tools.update, opts)
  check(not ok and tostring(err):find("key_prefix was removed", 1, true), "removed prefix option is rejected")
end
tools.close_results()
local h = tools.hover()
api.nvim_set_current_win(h.win)
check(
  vim.fn.maparg("<LocalLeader>r", "n", false, true).callback
    and vim.fn.maparg("<Leader>r", "n") == ""
    and vim.fn.maparg("r", "n") == "",
  "other panels use the local leader and preserve native letters"
)
check(
  vim.fn.maparg("<LocalLeader>f", "n") == "" and vim.fn.maparg("<LocalLeader>y", "n") == "",
  "tool and shared action disabling combine"
)
vim.fn.maparg("<LocalLeader>?", "n", false, true).callback()
local help = h.bindings.help
check(help and api.nvim_win_is_valid(help), "other panels expose owned key help")
require("lsp-tools.hover").disable()
check(not api.nvim_win_is_valid(help), "closing a panel cleans up its help")
tools.setup({ results = false, hover = false })
local buf = api.nvim_create_buf(false, true)
local bindings = require("lsp-tools.keymaps").new(buf)
bindings:map("first", "<F8>", function() end)
bindings:map("second", "<F8>", function() end)
bindings:map("first", "<F9>", function() end)
bindings:apply()
local retained = api.nvim_buf_call(buf, function()
  return vim.fn.maparg("<F8>", "n", false, true)
end)
check(
  #bindings.actions.second == 1 and bindings.entries["<F8>"].action == "second" and retained.desc == "second",
  "rebinding a replaced action preserves the effective owner"
)
check(not pcall(tools.setup, { ui = false }), "non-table shared UI options are rejected")
api.nvim_buf_delete(buf, { force = true })

local function mapping(buffer, lhs)
  return api.nvim_buf_call(buffer, function()
    return vim.fn.maparg(lhs, "n", false, true)
  end)
end
local source = api.nvim_get_current_buf()
local events, results_buf = {}, nil
local function open_results(opts)
  return tools.results(
    { { bufnr = source, text = "hello" } },
    vim.tbl_extend("force", {
      focus = true,
      refresh = function()
        events[#events + 1] = "refresh"
      end,
    }, opts or {})
  )
end
tools.setup({
  code_actions = false,
  results = {
    keymap = {
      bindings = {
        ["<Space>xp"] = false,
        ["<F6>"] = {
          function(ctx)
            check(ctx.buf == results_buf and ctx.run("unknown") == false, "chain receives its buffer and action runner")
            events[#events + 1] = "guard"
            return false
          end,
          "refresh",
          function()
            error("chain continued after a handled action")
          end,
          desc = "Guarded refresh",
        },
        ["<F7>"] = "refresh",
        ["<Tab>"] = "preview",
        ["<C-I>"] = "refresh",
      },
    },
  },
  hover = { keymap = { bindings = { ["<LocalLeader>f"] = false } } },
  ui = {
    keymap = { bindings = { ["<F7>"] = "help", ["<F8>"] = "help", ["<LocalLeader>q"] = "sort" } },
  },
})
v = open_results()
results_buf = v.out
check(next(mapping(v.out, "<LocalLeader>p")) == nil, "false removes a local-leader mapping by its expanded key")
check(
  mapping(v.out, "<LocalLeader>?").callback and mapping(v.out, "<F8>").callback,
  "merge keeps the default and global help aliases"
)
check(mapping(v.out, "<F7>").desc == "Refresh results", "tool binding takes precedence over a global binding")
check(mapping(v.out, "<F6>").desc == "Guarded refresh" and v.keymaps["<F6>"], "chain description appears in key help")
mapping(v.out, "<F6>").callback()
check(vim.deep_equal(events, { "guard", "refresh" }), "chain runs until a named action handles the key")
check(v.keymaps["<Tab>"] and v.keymaps["<C-I>"], "distinct native mappings both appear in key help")
check(not pcall(tools.update, { results = { keymap = { strategy = "invalid" } } }), "invalid strategy is rejected")
check(not pcall(tools.update, { ui = { keymap = { bindings = { ["<F10>"] = true } } } }), "invalid binding is rejected")
check(api.nvim_win_is_valid(v.win), "invalid configuration leaves the panel open")
tools.close_results()
h = tools.hover()
check(
  mapping(h.out, "<LocalLeader>q").desc == "Close tool",
  "an unavailable global action leaves the inherited key intact"
)
check(
  next(mapping(h.out, "<LocalLeader>f")) == nil,
  "a tool can disable an inherited shortcut alongside a global keymap"
)
require("lsp-tools.hover").disable()

tools.update({ results = { keymap = { strategy = "replace", bindings = { ["<F9>"] = "refresh" } } } })
v = open_results()
check(
  vim.deep_equal(vim.tbl_keys(v.keymaps), { "<F9>" }),
  "replace drops default, global and previously configured bindings"
)
tools.close_results()
tools.update({ results = { keymap = { strategy = "replace", bindings = {} } } })
v = open_results()
check(
  next(v.keymaps) == nil and next(api.nvim_buf_get_keymap(v.out, "n")) == nil,
  "empty replacement clears all panel mappings"
)
tools.close_results()
v = open_results({ keymap = { strategy = "replace", bindings = { ["<F10>"] = "help" } } })
check(
  vim.deep_equal(vim.tbl_keys(v.keymaps), { "<F10>" }),
  "a per-call keymap replaces the tool's keymap specification"
)
tools.close_results()
tools.update({
  ui = { keymap = { strategy = "replace", bindings = { ["<F1>"] = "close" } } },
  results = { keymap = { bindings = { ["<F2>"] = "refresh" } } },
})
v = open_results()
local keys = vim.tbl_keys(v.keymaps)
table.sort(keys)
check(vim.deep_equal(keys, { "<F1>", "<F2>" }), "tool merge inherits only the new global replacement")
tools.close_results()
print(("action keymaps: %d assertions passed"):format(count))
vim.cmd("qa!")
