vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local api = vim.api
local filters = require("lsp-tools.outline.filters")
local model = require("lsp-tools.outline.model")
local tools = require("lsp-tools")
local kind = vim.lsp.protocol.SymbolKind
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local function flush()
  vim.wait(10, function()
    return false
  end, 1)
end
local function range(row, col, last, finish)
  return { start = { line = row, character = col }, ["end"] = { line = last, character = finish } }
end
local uri = "file:///outline.tex"
local symbols = {
  {
    name = "Chapter",
    detail = "section",
    kind = 3,
    range = range(0, 0, 4, 0),
    selectionRange = range(0, 2, 0, 5),
    children = {
      { name = "macro", kind = 12, range = range(1, 0, 1, 3) },
      { name = "Child", detail = "subsection", kind = 3, range = range(2, 0, 4, 0) },
    },
  },
}
local lines = { "😀abc", "foo", "child", "tail" }
local function namespaces(node)
  return node.kind == kind.Namespace
end

local roots = model.normalize(symbols, lines, "utf-16", uri)
check(roots[1].position[2] == 4, "selectionRange converts UTF-16 emoji to byte column")
check(#model.rows(roots, {}) == 3, "nested all-symbol tree")
check(#model.rows(roots, {}, namespaces) == 2, "section filter excludes macros")
check(model.current(roots, { 3, 0 }, namespaces).name == "Child", "deepest enclosing section")
check(model.current(roots, { 5, 0 }, namespaces) == nil, "end-exclusive range")
local utf32 = vim.deepcopy(symbols)
utf32[1].selectionRange = range(0, 1, 0, 3)
check(model.normalize(utf32, lines, "utf-32", uri)[1].position[2] == 4, "UTF-32 positions use code points")
local utf8 = vim.deepcopy(symbols)
utf8[1].selectionRange = range(0, 4, 0, 7)
check(model.normalize(utf8, lines, "utf-8", uri)[1].position[2] == 4, "UTF-8 positions use bytes")
local moved = vim.deepcopy(symbols)
moved[1].selectionRange = range(0, 3, 0, 5)
check(model.normalize(moved, lines, "utf-16", uri)[1].key == roots[1].key, "fold keys survive movement")
local flat = model.normalize({
  { name = "a", kind = 3, location = { uri = uri, range = range(0, 0, 0, 2) } },
  {
    name = "b",
    kind = 12,
    containerName = "a",
    location = { uri = uri, range = range(1, 0, 1, 3) },
  },
  { name = "foreign", kind = 12, location = { uri = "file:///other", range = range(1, 0, 1, 3) } },
}, lines, "utf-16", uri)
check(#flat == 2 and not flat[2].parent, "SymbolInformation stays flat and foreign locations excluded")
check(
  #model.normalize({ { name = "invalid", range = range(99, 0, 100, 0) } }, lines, "utf-16", uri) == 0,
  "invalid positions are skipped"
)
local filter_children = function(node)
  return node.parent ~= nil
end
local promoted = model.rows(roots, {}, filter_children)
check(#promoted == 2 and promoted[2].depth == 0 and promoted[2].parent == nil, "filter promotes matching descendants")
check(model.current(roots, { 2, 0 }, namespaces) == roots[1], "a hidden symbol selects its visible ancestor")
check(#model.rows(roots, { [roots[1].key] = true }, namespaces) == 1, "folding hides matching descendants")

local fixture_filetype = "outline-fixture"
local context = { bufnr = 1, filetype = fixture_filetype }
local mode, include = filters.view(context, "auto")
check(mode == "all" and not include, "auto shows all symbols for an unregistered filetype")
check(filters.view(context, "sections") == "all", "unsupported modes fall back to all")
local ok_registration = pcall(tools.register_outline_filters, fixture_filetype, { default_mode = "structure" })
check(not ok_registration, "a default mode must have a filter or be built in")
tools.register_outline_filters(fixture_filetype, { default_mode = "sections", sections = namespaces })
mode, include = filters.view(context, "auto")
check(mode == "sections" and #model.rows(roots, {}, include) == 2, "registered default supplies a filter")
tools.register_outline_filters(fixture_filetype, nil)
check(filters.view(context, "auto") == "all", "clearing a registration restores the default")
tools.register_outline_filters(fixture_filetype, {
  default_mode = "outer-symbols",
  breadcrumbs_default_mode = "all",
  modes = {
    ["outer-symbols"] = { label = "Outer Symbols", include = namespaces },
    alphabetical = { include = filter_children },
    compact = { include = namespaces },
  },
})
local label
mode, include, label = filters.view(context, "auto")
check(
  mode == "outer-symbols" and label == "Outer Symbols" and include(roots[1]),
  "custom view supplies its label and filter"
)
check(filters.next_mode(fixture_filetype, "compact") == "alphabetical", "compact leads into sorted custom modes")
check(filters.next_mode(fixture_filetype, "alphabetical") == "outer-symbols", "cycling skips the compact override")
check(filters.next_mode(fixture_filetype, "outer-symbols") == "all", "all follows the last custom mode")
check(filters.next_mode(fixture_filetype, "all") == "compact", "the cycle wraps to compact")
check(filters.next_mode("lua", "compact") == "all", "filetypes without custom modes use the two built-ins")
check(filters.view(context, "all", "outer-symbols") == "outer-symbols", "selected mode overrides the initial mode")
check(filters.view(context, "compact", "missing") == "compact", "a removed mode falls back to configuration")
check(filters.view({ bufnr = 1, filetype = "lua" }, "outer-symbols") == "all", "custom view is filetype-local")
check(not filters.breadcrumbs(context, "auto"), "Breadcrumbs has a separate automatic default")
check(filters.breadcrumbs(context, "outer-symbols")(roots[1]), "Breadcrumbs accepts the same registered mode")
tools.register_outline_filters(fixture_filetype, nil)
local code = model.normalize({
  {
    name = "Reader",
    kind = kind.Class,
    range = range(0, 0, 4, 0),
    children = {
      { name = "field", kind = kind.Field, range = range(1, 0, 1, 3) },
      { name = "read", kind = kind.Method, range = range(2, 0, 4, 0) },
    },
  },
}, lines, "utf-16", uri)
local compact_mode, compact_filter = filters.view({ filetype = "python" }, "compact")
check(compact_mode == "compact", "compact is available without filetype registration")
local code_rows = model.rows(code, {}, compact_filter)
check(
  #code_rows == 2 and code_rows[2].node.name == "read" and code_rows[2].depth == 1,
  "compact code keeps classes and methods without fields"
)
local calls, clients = {}, {}
local c = { id = 2, name = "fixture", offset_encoding = "utf-16" }
function c:request(method, params, callback)
  calls[#calls + 1] = { client = self, callback = callback, params = params, method = method }
  return true, #calls
end
function c:cancel_request(id)
  calls[id].cancelled = true
end
clients = { c }
vim.lsp.get_clients = function()
  return vim.list_slice(clients)
end
vim.lsp.get_client_by_id = function(id)
  for _, client in ipairs(clients) do
    if id == client.id then
      return client
    end
  end
end
function c:stop() end
vim.lsp.buf_is_attached = function(_, id)
  return vim.lsp.get_client_by_id(id) ~= nil
end
local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
local source_statuscolumn = "%#LineNr#      "
local source_statusline = "Source %= %l"
vim.o.statuscolumn = source_statuscolumn
vim.wo[win][0].statusline = source_statusline
vim.wo[win][0].colorcolumn = "40,80"
vim.wo[win][0].cursorcolumn = true
api.nvim_buf_set_name(buf, vim.fn.tempname() .. "-100%.tex")
api.nvim_buf_set_lines(buf, 0, -1, false, lines)
vim.bo[buf].filetype = fixture_filetype
local seen_context
tools.register_outline_filters(fixture_filetype, {
  default_mode = "compact",
  compact = function(node, ctx)
    seen_context = ctx
    return namespaces(node)
  end,
})
check(not package.loaded["lsp-tools.outline"], "registering a filter leaves the sidebar unloaded")
tools.setup({
  breadcrumbs = false,
  code_actions = false,
  references = false,
  rename = false,
  outline = {
    mode = "all",
    mode_by_filetype = { [fixture_filetype] = "compact" },
    debounce = 20,
    request_timeout = 70,
    icons = { Key = { icon = "󰌆", hl = "Type" } },
  },
})
local outwin = tools.open_outline()
local out = api.nvim_win_get_buf(outwin)
local function footer(winid)
  return api.nvim_eval_statusline(vim.wo[winid].statusline, {
    winid = winid,
    maxwidth = api.nvim_win_get_width(winid),
  }).str
end

local ok, err = pcall(require("lsp-tools.outline").setup, { debounce = 0 })
check(not ok and tostring(err):find("outline.debounce", 1, true), "outline rejects zero debounce")
check(api.nvim_win_is_valid(outwin) and api.nvim_win_get_buf(outwin) == out, "invalid setup preserves the sidebar")
check(api.nvim_get_current_win() == win, "opening keeps source focus")
check(vim.fn.maparg("m", "n") == "", "the source editor keeps its native mark command")
check(vim.bo[out].filetype == "lsp-tools-outline" and not vim.bo[out].modifiable, "scratch sidebar")
check(vim.wo[outwin].statuscolumn == "", "sidebar clears inherited custom statuscolumn")
check(vim.wo[outwin].colorcolumn == "" and not vim.wo[outwin].cursorcolumn, "sidebar clears source guides")
check(vim.wo[win].statuscolumn == source_statuscolumn, "source keeps its custom statuscolumn")
check(vim.wo[win].statusline == source_statusline, "source keeps its custom statusline")
check(calls[1].method == "textDocument/documentSymbol", "requests document symbols")
local title = api.nvim_eval_statusline(vim.wo[outwin].winbar, {
  winid = outwin,
  use_winbar = true,
  maxwidth = api.nvim_win_get_width(outwin),
}).str
local left, right = title:match("^( *)Outline( *)$")
check(left and math.abs(#left - #right) <= 1, "winbar contains only the centered title")
check(footer(outwin):find("^Loading"), "loading is shown in the footer")
calls[1].callback(nil, symbols)
flush()
check(
  api.nvim_buf_line_count(out) == 2 and footer(outwin):find("^Compact"),
  "the filetype's initial compact mode overrides the global mode"
)
check(seen_context.bufnr == buf and seen_context.filetype == fixture_filetype, "filter gets source context")
check(footer(outwin):find("100%.tex", 1, true), "footer shows the source filename with a literal percent sign")
local compact_lines = api.nvim_buf_get_lines(out, 0, -1, false)
check(
  compact_lines[1] == "󰅪 Chapter" and compact_lines[2] == " 󰅪 Child",
  "root and child rows use symbol icons with exactly one space per level"
)
local function name_highlight(row, name, group)
  local line = api.nvim_buf_get_lines(out, row, row + 1, false)[1]
  local first, last = line:find(name, 1, true)
  for _, mark in
    ipairs(
      api.nvim_buf_get_extmarks(
        out,
        api.nvim_create_namespace("lsp-tools.outline"),
        { row, 0 },
        { row, -1 },
        { details = true }
      )
    )
  do
    if mark[3] <= first - 1 and mark[4].end_col == last and mark[4].hl_group == group then
      return true
    end
  end
end
check(name_highlight(0, "Chapter", "Include"), "chapter name receives Namespace color")
check(not api.nvim_buf_get_lines(out, 0, 1, false)[1]:find("section"), "compact rows hide details")
local function feed(keys)
  api.nvim_feedkeys(vim.keycode(keys), "xt", false)
  flush()
end
api.nvim_set_current_win(outwin)
check(vim.fn.maparg("m", "n", false, true).buffer == 1, "mode mapping is local to the outline buffer")
check(vim.fn.maparg("<LocalLeader>m", "n") == "", "outline leaves the leader prefix available")
local requests_before_mode = #calls
feed("m")
check(api.nvim_buf_line_count(out) == 3, "cycle to all symbols")
check(#calls == requests_before_mode, "cycling uses cached symbols")
check(api.nvim_buf_get_lines(out, 0, 1, false)[1]:find("section"), "all-symbol rows show details")
check(name_highlight(1, "macro", "Function"), "function names receive their own semantic color")
local expanded_root = api.nvim_buf_get_lines(out, 0, 1, false)[1]
feed("za")
check(api.nvim_buf_line_count(out) == 1, "fold parent")
check(api.nvim_buf_get_lines(out, 0, 1, false)[1] == expanded_root, "folding does not change the parent row text")
feed("zR")
check(api.nvim_buf_line_count(out) == 3, "expand all")
feed("h")
check(api.nvim_buf_line_count(out) == 1, "h collapses the selected subtree")
feed("l")
check(api.nvim_buf_line_count(out) == 3, "l expands a collapsed subtree")
feed("l")
check(api.nvim_buf_line_count(out) == 1, "l collapses an expanded subtree")
feed("zo")
check(api.nvim_buf_line_count(out) == 3, "zo still expands a collapsed subtree")
api.nvim_win_set_cursor(outwin, { 2, 0 })
feed("h")
check(api.nvim_win_get_cursor(outwin)[1] == 1, "h moves from a leaf to its visible parent")
api.nvim_win_set_cursor(outwin, { 3, 0 })
feed("<CR>")
check(api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 3, "Enter jumps to source")
local requests = #calls
api.nvim_win_set_cursor(win, { 4, 0 })
api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
check(#calls == requests, "cursor movement never requests symbols")
local marks = api.nvim_buf_get_extmarks(out, api.nvim_create_namespace("lsp-tools.outline.current"), 0, -1, {})
check(#marks == 1 and marks[1][2] == 2, "highlights enclosing symbol")
api.nvim_set_current_win(outwin)
api.nvim_win_set_cursor(outwin, { 1, 0 })
feed("za")
local earlier = vim.tbl_extend("force", {}, c, { id = 1, name = "earlier" })
clients = { c, earlier }
feed("<LocalLeader>r")
check(calls[#calls].client == c, "refresh keeps the cached provider when a lower-ID client becomes available")
clients = { c }
calls[#calls].callback(nil, symbols)
flush()
check(api.nvim_buf_line_count(out) == 1, "manual folds survive refresh")
check(footer(outwin):find("^All"), "the selected mode survives refresh")
feed("zR")
feed("<LocalLeader>r")
local stale = calls[#calls]
api.nvim_buf_set_lines(buf, 3, 4, false, { "edited" })
stale.callback(nil, { { name = "STALE", kind = 12, range = range(0, 0, 0, 2) } })
flush()
check(not table.concat(api.nvim_buf_get_lines(out, 0, -1, false)):find("STALE"), "changedtick rejects old response")
api.nvim_win_set_cursor(win, { 1, 0 })
api.nvim_win_set_cursor(outwin, { 3, 0 })
local old_cursor = api.nvim_win_get_cursor(win)
local requests_before_jump = #calls
feed("<CR>")
check(
  api.nvim_get_current_win() == outwin and vim.deep_equal(old_cursor, api.nvim_win_get_cursor(win)),
  "stale tree cannot jump"
)
check(#calls == requests_before_jump + 1, "Enter refreshes stale symbols immediately")
api.nvim_exec_autocmds("TextChanged", { buffer = buf })
local shifted = vim.deepcopy(symbols)
shifted[1].children[2].range = range(3, 0, 4, 0)
calls[#calls].callback(nil, shifted)
flush()
check(api.nvim_get_current_win() == win and api.nvim_win_get_cursor(win)[1] == 4, "one Enter jumps to the updated line")

api.nvim_set_current_win(outwin)
api.nvim_buf_set_lines(buf, 3, 4, false, { "edited again" })
api.nvim_win_set_cursor(outwin, { 3, 0 })
feed("<LocalLeader>r")
local in_flight = #calls
feed("<CR>")
check(#calls == in_flight and not calls[in_flight].cancelled, "Enter reuses an in-flight request for the same revision")
api.nvim_set_current_win(win)
api.nvim_set_current_win(outwin)
calls[in_flight].callback(nil, shifted)
flush()
check(
  api.nvim_get_current_win() == outwin,
  "leaving the sidebar cancels the jump even if focus returns before the reply"
)

api.nvim_buf_set_lines(buf, 3, 4, false, { "different symbol" })
api.nvim_win_set_cursor(outwin, { 3, 0 })
feed("<CR>")
local replacement = vim.deepcopy(shifted)
replacement[1].children[2].name = "Replacement"
calls[#calls].callback(nil, replacement)
flush()
check(api.nvim_get_current_win() == outwin, "a replacement at the same outline row does not inherit the jump")

api.nvim_buf_set_lines(buf, 3, 4, false, { "duplicate symbol" })
api.nvim_win_set_cursor(outwin, { 3, 0 })
feed("<CR>")
local duplicate = vim.deepcopy(replacement)
duplicate[1].children[3] = vim.deepcopy(duplicate[1].children[2])
calls[#calls].callback(nil, duplicate)
flush()
check(api.nvim_get_current_win() == outwin, "a duplicate symbol key cannot resolve a deferred jump")

-- Switch sources with an old request in flight.
feed("<LocalLeader>r")
local obsolete = calls[#calls]
api.nvim_set_current_win(win)
vim.cmd("enew!")
local other = api.nvim_get_current_buf()
api.nvim_buf_set_name(other, vim.fn.tempname() .. ".lua")
api.nvim_buf_set_lines(other, 0, -1, false, { "function f() end" })
api.nvim_exec_autocmds("BufEnter", { buffer = other })
obsolete.callback(nil, symbols)
vim.wait(40, function()
  return false
end, 1)
local last = calls[#calls]
last.callback(nil, { { name = "f", kind = 12, range = range(0, 0, 0, 16) } })
flush()
check(api.nvim_buf_get_lines(out, 0, 1, false)[1]:find("f"), "new source wins over old result")
api.nvim_set_current_win(outwin)
feed("<LocalLeader>r")
check(
  vim.wait(200, function()
    return footer(outwin):find("timed out") ~= nil
  end, 5),
  "request timeout is visible"
)
check(calls[#calls].cancelled, "timeout cancels request")
feed("<LocalLeader>r")
local late = calls[#calls]
tools.close_outline()
late.callback(nil, symbols)
flush()
check(not api.nvim_win_is_valid(outwin), "late reply after close does not reopen sidebar")
clients = {}
local unsupported = tools.open_outline()
check(footer(unsupported):find("No symbol provider"), "unsupported server explains missing capability")
api.nvim_win_close(unsupported, true)
flush()
check(tools.open_outline(), "external close allows reopening")
tools.close_outline()
clients = { c }
local first_tab = api.nvim_get_current_tabpage()
local first_source = api.nvim_get_current_win()
vim.wo[first_source][0].statusline = source_statusline
vim.wo[first_source][0].colorcolumn = "40,80"
vim.wo[first_source][0].cursorcolumn = true
local first = tools.open_outline()
calls[#calls].callback(nil, { { name = "first", kind = 12, range = range(0, 0, 0, 5) } })
flush()
vim.cmd("tabnew")
api.nvim_buf_set_name(0, vim.fn.tempname() .. ".lua")
api.nvim_buf_set_lines(0, 0, -1, false, { "second" })
local second = tools.open_outline()
calls[#calls].callback(nil, { { name = "second", kind = 12, range = range(0, 0, 0, 6) } })
flush()
check(first ~= second and api.nvim_win_is_valid(first), "each tab owns a separate sidebar")
tools.close_outline()
check(api.nvim_win_is_valid(first), "closing another tab sidebar preserves first tab")
vim.cmd("tabclose!")
api.nvim_set_current_tabpage(first_tab)
check(api.nvim_buf_get_lines(api.nvim_win_get_buf(first), 0, 1, false)[1]:find("first"), "tab retains its own tree")
-- Enter can recover a source window which was closed while the sidebar remained.
api.nvim_set_current_win(first)
api.nvim_win_close(first_source, true)
feed("<CR>")
check(api.nvim_get_current_win() ~= first and api.nvim_win_get_buf(0) == other, "jump recreates closed source window")
local recovered = api.nvim_get_current_win()
check(vim.wo[recovered].statuscolumn == source_statuscolumn, "recreated source restores its custom statuscolumn")
check(vim.wo[recovered].statusline == source_statusline, "recreated source restores its custom statusline")
check(vim.wo[recovered].colorcolumn == "40,80" and vim.wo[recovered].cursorcolumn, "recreated source restores guides")
api.nvim_set_current_win(first)
api.nvim_win_close(recovered, true)
feed("<LocalLeader>q")
check(vim.bo.filetype ~= "lsp-tools-outline", "closing the last sidebar restores a normal buffer")
check(vim.wo.statuscolumn == source_statuscolumn, "closing the last sidebar restores the source statuscolumn")
check(vim.wo.statusline == source_statusline, "closing the last sidebar restores the source statusline")
check(
  not api.nvim_buf_is_valid(api.nvim_win_get_buf(first)) or api.nvim_win_get_buf(first) == other,
  "last-window close preserves source buffer"
)
tools.setup({
  breadcrumbs = false,
  code_actions = false,
  references = false,
  rename = false,
  outline = { icons = { Namespace = "§" } },
})
local custom = tools.open_outline()
calls[#calls].callback(nil, { { name = "custom", kind = 3, range = range(0, 0, 0, 5) } })
flush()
check(
  api.nvim_buf_get_lines(api.nvim_win_get_buf(custom), 0, 1, false)[1]:find("§ custom", 1, true),
  "a user icon override replaces the default"
)
vim.cmd("enew!")
api.nvim_buf_set_name(0, vim.fn.tempname() .. ".mdx")
vim.bo.filetype = "markdown.mdx"
api.nvim_buf_set_lines(0, 0, -1, false, { "# Title" })
vim.api.nvim_exec_autocmds("BufEnter", { buffer = 0 })
assert(
  vim.wait(500, function()
    return calls[#calls].params.textDocument.uri == vim.uri_from_bufnr(0)
  end, 5),
  "Markdown requested document symbols"
)
calls[#calls].callback(nil, { { name = "Title", kind = kind.String, range = range(0, 0, 0, 7) } })
flush()
check(
  footer(custom):find("^All") and api.nvim_buf_get_lines(api.nvim_win_get_buf(custom), 0, 1, false)[1]:find("Title"),
  "Markdown keeps headings reported as strings in the default outline"
)
local custom_buf = api.nvim_win_get_buf(custom)
api.nvim_win_close(custom, true)
check(not api.nvim_buf_is_valid(custom_buf), "native close releases the outline buffer")
local reopened = tools.open_outline()
check(reopened and reopened ~= custom and api.nvim_win_is_valid(reopened), "native close allows reopening the outline")
tools.setup({
  breadcrumbs = false,
  code_actions = false,
  references = false,
  rename = false,
  outline = false,
})
check(not tools.open_outline(), "disabled outline stays closed")
print(("lsp-tools outline: %d assertions passed"):format(count))
vim.cmd("qa!")
