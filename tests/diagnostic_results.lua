vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local tools = require("lsp-tools")
tools.setup({
  results = { debounce = 1, auto_preview = false },
  diagnostics = true,
  code_actions = false,
  references = false,
  breadcrumbs = false,
  outline = false,
})
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/.git", "p")
local function buffer(path)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, path)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "first", "second", "third" })
  return buf
end
local one, two, other = buffer(root .. "/one.lua"), buffer(root .. "/two.lua"), buffer(root .. "-other/outside.lua")
vim.api.nvim_win_set_buf(0, one)
local ns, lint = vim.api.nvim_create_namespace("test-server"), vim.api.nvim_create_namespace("test-lint")
vim.diagnostic.set(
  ns,
  one,
  { { lnum = 0, col = 0, message = "server error", severity = 1, code = "E1", source = "server" } }
)
vim.diagnostic.set(lint, one, {
  {
    lnum = 0,
    col = 0,
    message = "lint warning\nfull message",
    severity = 2,
    source = "lint",
    user_data = {
      lsp = {
        codeDescription = { href = "https://example.test/diagnostic" },
        relatedInformation = {
          {
            message = "A related location",
            location = {
              uri = vim.uri_from_bufnr(two),
              range = { start = { line = 1, character = 0 }, ["end"] = { line = 1, character = 0 } },
            },
          },
        },
      },
    },
  },
})
vim.diagnostic.set(ns, two, { { lnum = 1, col = 0, message = "other error", severity = 1 } })
vim.diagnostic.set(ns, other, { { lnum = 2, col = 0, message = "outside", severity = 1 } })
vim.cmd("LspTools diagnostics close")
assert(not package.loaded["lsp-tools.diagnostics"] and not package.loaded["lsp-tools.results"])
local v = tools.diagnostics({ root = root, focus = false })
local results = require("lsp-tools.results")
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local function key(lhs)
  vim.api.nvim_set_current_win(v.win)
  vim.fn.maparg(lhs, "n", false, true).callback()
end
check(#v.items == 4, "all received diagnostics includes non-LSP producers")
key("<LocalLeader>S")
check(v.scope == "project" and #v.items == 3, "project scope excludes path-prefix siblings")
key("<LocalLeader>S")
check(v.scope == "buffer" and #v.items == 2, "buffer scope retains every namespace")
local warning
for _, item in ipairs(v.items) do
  if item.source == "lint" then
    warning = item
  end
end
results.select(v, warning.id)
key("<LocalLeader>d")
local detail = vim.b[v.out].lsp_floating_preview
check(detail and vim.api.nvim_win_get_config(detail).relative ~= "", "details open as a floating preview")
local detail_buf = vim.api.nvim_win_get_buf(detail)
local detail_text = table.concat(vim.api.nvim_buf_get_lines(detail_buf, 0, -1, false), "\n")
check(
  detail_text:find("lint warning", 1, true) and not detail_text:find("server error", 1, true),
  "details show the exact diagnostic among overlapping ranges"
)
check(
  detail_text:find("full message", 1, true) and detail_text:find("https://example.test/diagnostic", 1, true),
  "the float shows the full message and documentation link"
)
check(vim.api.nvim_get_current_win() == v.win, "opening details retains overview focus")
key("<LocalLeader>d")
check(vim.api.nvim_get_current_win() == detail, "the same key focuses the open detail float")
vim.fn.maparg("<CR>", "n", false, true).callback()
check(
  vim.api.nvim_get_current_buf() == two and vim.api.nvim_win_get_cursor(0)[1] == 2,
  "the float jumps to related locations from the source window"
)
key("<LocalLeader>F")
vim.diagnostic.set(ns, one, {})
vim.wait(10, function()
  return false
end, 1)
check(#v.items == 2, "pinned overview keeps its snapshot")
key("<LocalLeader>r")
check(#v.items == 1 and v.items[1].source == "lint", "manual refresh updates a pinned snapshot")
key("<LocalLeader>F")
vim.diagnostic.set(lint, one, {})
check(
  vim.wait(100, function()
    return #v.items == 0
  end, 1),
  "open overview follows diagnostic updates"
)
v.auto_preview = true
vim.diagnostic.set(ns, one, { { lnum = 0, col = 0, message = "warning to copy", severity = 2 } })
check(
  vim.wait(100, function()
    return #v.items == 1
  end, 1),
  "overview receives the diagnostic for copying"
)
vim.api.nvim_set_current_win(v.win)
results.select(v, v.items[1].id)
check(
  vim.wait(100, function()
    return v.preview ~= nil
  end, 1),
  "automatic preview opens"
)
local previous = v.preview
local row = vim.api.nvim_win_get_cursor(v.win)[1]
vim.api.nvim_win_set_cursor(v.win, { row, 10 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = v.out })
check(
  vim.wait(100, function()
    return v.preview ~= previous
  end, 1),
  "cursor movement replaces the automatic preview"
)
local tick = vim.api.nvim_buf_get_changedtick(v.out)
vim.wait(30, function()
  return false
end, 1)
check(
  vim.api.nvim_win_get_cursor(v.win)[2] == 10 and vim.api.nvim_buf_get_changedtick(v.out) == tick,
  "preview cleanup does not refresh diagnostics or reset the cursor column"
)
v.scope = "all"
results.refresh(v)
local before_wipe = #v.items
vim.api.nvim_buf_delete(one, { force = true })
check(
  vim.wait(100, function()
    return #v.items == before_wipe - 1
  end, 1),
  "wiping a diagnostic source still refreshes the overview"
)
results.close("diagnostics")
check(not results.current("diagnostics") and not vim.api.nvim_buf_is_valid(v.out), "closing releases overview")

vim.api.nvim_set_current_buf(two)
vim.cmd("LspTools diagnostics open")
check(results.current("diagnostics"), "command opens the diagnostics overview")
vim.cmd("LspTools diagnostics toggle")
check(not results.current("diagnostics"), "toggling closes the diagnostics overview")
vim.cmd("LspTools diagnostics open")
check(results.current("diagnostics"), "open restores the diagnostics overview")
vim.cmd("LspTools diagnostics close")
check(not results.current("diagnostics"), "close releases the diagnostics overview")
vim.fn.delete(root, "rf")
print(("diagnostic results: %d assertions passed"):format(count))
vim.cmd("qa!")
