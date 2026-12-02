if vim.env.BASE_TOOLS_PATH then
  vim.opt.rtp:prepend(vim.env.BASE_TOOLS_PATH)
end
vim.opt.rtp:prepend(vim.env.LSP_TOOLS_ROOT)
local tools = require("lsp-tools")
local api = vim.api
local original = vim.lsp.util.open_floating_preview
local source = api.nvim_get_current_win()
vim.o.columns, vim.o.lines = 100, 35
vim.wo.list = true
vim.g.syntax_on = nil
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
tools.setup({
  code_actions = false,
  rename = false,
  outline = false,
  breadcrumbs = false,
  references = false,
  hover = {
    float = {
      on_render = function(ctx)
        assert(api.nvim_win_get_buf(ctx.win) == ctx.buf)
        assert(ctx.syntax == "markdown" or ctx.syntax == "plaintext")
        vim.b[ctx.buf].render_hook_calls = (vim.b[ctx.buf].render_hook_calls or 0) + 1
      end,
    },
  },
})
check(not package.loaded["lsp-tools.hover"], "styling native K keeps pinned UI deferred")
local lines = {
  "```rust",
  "sc_residual_mvp::stats::JointErrors",
  "```",
  "",
  "```rust",
  "pub total: Moments",
  "```",
  "",
  "**Accuracy** and `total`.",
  "[Documentation](https://example.com)",
}
local function open(content, syntax, opts)
  return vim.lsp.util.open_floating_preview(
    content or lines,
    syntax or "markdown",
    vim.tbl_extend("force", { focus_id = "textDocument/hover" }, opts or {})
  )
end
local markdown_filetype_fired = false
local filetype_probe = api.nvim_create_autocmd("FileType", {
  pattern = "markdown",
  callback = function()
    markdown_filetype_fired = true
  end,
})
local buf, win = open()
api.nvim_del_autocmd(filetype_probe)
check(not markdown_filetype_fired, "hover does not run Markdown editing autocommands")
check(vim.bo[buf].filetype == "markdown", "legacy syntax disabled still produces Markdown")
check(vim.treesitter.highlighter.active[buf], "Markdown Tree-sitter starts independently")
check(
  vim.wo[win].conceallevel == 2 and vim.wo[win].concealcursor == "nvic",
  "syntax remains concealed on focused cursor line"
)
check(not vim.wo[win].list and vim.wo[win].winblend == 0, "hover has clean, opaque local options")
check(vim.wo[source].list, "source window options are preserved")
check(
  api.nvim_win_get_width(win) <= 80 and api.nvim_win_get_height(win) < #lines + 2,
  "float is bounded and excludes hidden fence rows from height"
)
local raw = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
check(vim.deep_equal(vim.b[buf].lsp_tools_hover_source, lines), "original Markdown is retained separately")
check(
  raw:find("```rust", 1, true) and raw:find("https://example.com", 1, true),
  "raw Markdown and URLs survive for copying and links"
)
check(vim.b[buf].render_hook_calls == 1, "render callback decorates the ready hover")
local again, focused = open()
check(vim.b[buf].render_hook_calls == 1, "focus does not re-run decoration")
check(
  again == buf and focused == win and api.nvim_get_current_win() == win,
  "second native hover focuses the same float"
)
api.nvim_win_set_cursor(win, { 1, 0 })
vim.cmd.normal("j")
check(api.nvim_win_get_cursor(win)[1] == 3, "j skips the hidden opening fence")
vim.cmd.normal("2j")
check(api.nvim_win_get_cursor(win)[1] == 7, "counted j counts visible rows across consecutive fences")
vim.cmd.normal("2k")
check(api.nvim_win_get_cursor(win)[1] == 3, "counted k skips fences in reverse")
vim.cmd.normal(vim.keycode("<Down>"))
check(api.nvim_win_get_cursor(win)[1] == 5, "arrow movement skips the closing fence")
vim.cmd.normal(vim.keycode("<Up>"))
check(api.nvim_win_get_cursor(win)[1] == 3, "up arrow skips the closing fence")
vim.cmd.normal("gj")
check(api.nvim_win_get_cursor(win)[1] == 5, "screen-line motion skips the closing fence")
vim.cmd.normal("gk")
check(api.nvim_win_get_cursor(win)[1] == 3, "reverse screen-line motion skips the closing fence")
check(vim.fn.maparg("j", "n", false, true).buffer == 1, "navigation is buffer-local")
vim.cmd.normal("999j")
check(api.nvim_win_get_cursor(win)[1] == api.nvim_buf_line_count(buf), "large counts stop at the bottom")
vim.cmd.normal("999k")
check(api.nvim_win_get_cursor(win)[1] == 1, "large counts stop at the top")
api.nvim_set_current_win(source)
check(vim.fn.maparg("j", "n") == "", "source navigation mappings are unchanged")
api.nvim_win_close(win, true)
buf, win = open({ "```lua", string.rep("x", 100), "```", "after" }, nil, { max_width = 24 })
api.nvim_set_current_win(win)
api.nvim_win_set_cursor(win, { 3, 1 })
vim.cmd.normal("gj")
check(
  api.nvim_win_get_cursor(win)[1] == 3 and api.nvim_win_get_cursor(win)[2] > 1,
  "gj moves within a wrapped code line"
)
vim.cmd.normal("gk")
check(
  api.nvim_win_get_cursor(win)[1] == 3 and api.nvim_win_get_cursor(win)[2] == 1,
  "gk preserves screen columns within wrapped text"
)
vim.cmd.normal("j")
check(api.nvim_win_get_cursor(win)[1] == 5, "logical j skips the fence after a wrapped line")
api.nvim_set_current_win(source)
api.nvim_win_close(win, true)
local start = vim.treesitter.start
vim.treesitter.start = function()
  error("missing parser")
end
buf, win = open({ "~~~~rust", "```", "pub total: Moments", "~~~~" })
vim.treesitter.start = start
local ns = api.nvim_create_namespace("lsp-tools.hover.float")
local rules_ns = api.nvim_create_namespace("base-tools-markdown-rules")
local fence_ns = api.nvim_create_namespace("base-tools-markdown-fences")
local function marks()
  return #api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    + #api.nvim_buf_get_extmarks(buf, fence_ns, 0, -1, {})
    + #api.nvim_buf_get_extmarks(buf, rules_ns, 0, -1, {})
end
check(marks() == 2, "missing parser still conceals matching fences, preserving nested backticks")
api.nvim_win_close(win, true)
buf, win = open({ "literal **stars**", "```rust" }, "plaintext")
check(vim.bo[buf].filetype ~= "markdown" and marks() == 0, "plaintext is never interpreted as Markdown")
api.nvim_win_close(win, true)
buf, win = open(nil, nil, { max_width = 28, max_height = 4, title = " Custom " })
check(
  api.nvim_win_get_width(win) == 28 and api.nvim_win_get_height(win) <= 4,
  "per-call native dimensions take precedence"
)
api.nvim_win_close(win, true)
buf, win = open({ "# Type", "---", "```rust", "// # code", "```" }, nil, { border = "none" })
check(api.nvim_win_get_config(win).title == nil, "borderless native calls do not inherit a title")
check(marks() == 4, "headings and rules are rendered outside fenced code")
api.nvim_win_close(win, true)
buf, win = open({
  "See [`BTreeMap`](https://example.com/a/very/long/documentation/path)'s documentation",
  "for performance benefits.",
  "",
  "hard break  ",
  "next line\\",
  "another line",
  "",
  "- list item",
  "  continuation",
  "  - nested item",
  "    continued",
  "",
  "  second paragraph",
  "  continued separately",
  "",
  "```rust",
  "let first = 1;",
  "let second = 2;",
  "```",
})
local prose = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
check(vim.wo[win].linebreak, "hover wraps at word boundaries")
check(prose:find("'s documentation for performance benefits.", 1, true), "prose soft breaks join")
check(prose:find("hard break   \n next line\\ \n another line", 1, true), "explicit breaks survive")
check(prose:find("- list item continuation", 1, true), "list soft breaks join")
check(prose:find("   - nested item continued", 1, true), "nested list structure survives")
check(
  prose:find("\n  \n   second paragraph continued separately", 1, true),
  "separate paragraphs in list items survive"
)
check(vim.wo[win].breakindent and vim.wo[win].breakindentopt == "list:-1", "wrapped list text is indented")
check(prose:find("let first = 1; \n let second = 2;", 1, true), "code lines survive")
check(prose:find("[lsp-hover-1]: https://example.com", 1, true), "link destinations remain available")
api.nvim_win_close(win, true)
local blocking = {
  "In general, issuing a blocking call is problematic. See the [CPU-bound tasks and blocking",
  "code](https://docs.rs/tokio/latest/tokio/index.html#cpu-bound-tasks-and-blocking-code) section for more information.",
}
buf, win = open(blocking)
local blocking_text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
check(
  blocking_text:find("See the CPU-bound tasks and blocking code section for more information.", 1, true),
  "multiline inline link labels and following prose reflow together"
)
check(
  blocking_text:find("[lsp-hover-1]: https://docs.rs/tokio", 1, true),
  "multiline link destinations are retained outside visible prose"
)
check(vim.deep_equal(vim.b[buf].lsp_tools_hover_source, blocking), "multiline link source survives")
api.nvim_win_close(win, true)
buf, win = open({
  "中文 **prefix** [View documents](https://example.com/first#section) and "
    .. '[View documents](<https://example.com/second(a)> "Title").',
  "",
  "[Reference][HAND BOOK]",
  "",
  "[hand book]: https://example.com/manual",
})
api.nvim_set_current_win(win)
local open_url, opened = vim.ui.open, nil
vim.ui.open = function(url)
  opened = url
end
local link_text = "View documents"
local line = api.nvim_buf_get_lines(buf, 1, 2, false)[1]
local first = assert(line:find(link_text, 1, true))
local second = assert(line:find(link_text, first + #link_text, true))
api.nvim_win_set_cursor(win, { 2, first - 1 })
vim.cmd.normal("gx")
check(opened == "https://example.com/first#section", "gx opens the first rendered link")
api.nvim_win_set_cursor(win, { 2, second + #link_text - 2 })
vim.cmd.normal("gx")
check(opened == "https://example.com/second(a)", "gx distinguishes matching link labels")
api.nvim_win_set_cursor(win, { 4, 1 })
vim.cmd.normal("gx")
check(opened == "https://example.com/manual", "gx resolves a Markdown reference definition")
check(vim.fn.maparg("gx", "n", false, true).buffer == 1, "gx belongs to the hover buffer")
vim.ui.open = open_url
api.nvim_win_close(win, true)
local compact, styles = require("lsp-tools.hover.inline").layout({
  "中文 `a/b` and **bold** [`CurDir`][ref] component.",
  "",
  "`**literal**` stays literal.",
  "",
  "```rust",
  "let raw = `untouched`;",
  "```",
})
check(compact[1] == "中文 a/b and bold CurDir component.", "inline syntax no longer consumes wrap width")
check(compact[3] == "`**literal**` stays literal.", "complex code retains literal Markdown punctuation")
check(compact[6] == "let raw = `untouched`;", "inline compaction does not touch fenced code")
local code_style
for _, style in ipairs(styles) do
  if style.group == "@markup.raw.markdown_inline" and style.row == 1 then
    code_style = compact[style.row]:sub(style.first + 1, style.last)
    if code_style == "a/b" then
      break
    end
  end
end
check(code_style == "a/b", "inline highlight offsets account for UTF-8 and removed delimiters")
local other_buf, other_win = vim.lsp.util.open_floating_preview({ "signature" }, "text", {})
check(not vim.b[other_buf].lsp_tools_hover_float, "unrelated previews retain their native rendering")
api.nvim_win_close(other_win, true)

-- Exercise the native signature renderer, including its parameter offsets and overload mapping.
local request_all, get_client = vim.lsp.buf_request_all, vim.lsp.get_client_by_id
vim.lsp.get_client_by_id = function()
  return { name = "signature-test", server_capabilities = {} }
end
local signatures = {
  {
    label = "call(first)",
    parameters = { { label = "first" } },
    activeParameter = 0,
    documentation = {
      kind = "markdown",
      value = "Details.\n\n```lua\nexample()\n```\n\nSee the manual.",
    },
  },
  { label = "call(second)", parameters = { { label = "second" } }, activeParameter = 0 },
}
vim.lsp.buf_request_all = function(_, method, _, callback)
  assert(method == "textDocument/signatureHelp")
  local source_buf = api.nvim_get_current_buf()
  callback({ { result = { signatures = signatures } } }, {
    bufnr = source_buf,
    version = vim.lsp.util.buf_versions[source_buf],
  })
end
local source_buf = api.nvim_get_current_buf()
vim.bo[source_buf].filetype = "lua"
local function signature_fence_count(target)
  local lines = api.nvim_buf_get_lines(target, 0, -1, false)
  local count = 0
  for _, mark in ipairs(api.nvim_buf_get_extmarks(target, ns, 0, -1, { details = true })) do
    if mark[4].conceal_lines ~= nil then
      assert(lines[mark[2] + 1]:match("^```"), "only the original fence rows are concealed")
      count = count + 1
    end
  end
  return count
end
local function signature_padding(target)
  local rows = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(target, ns, 0, -1, { details = true })) do
    local details = mark[4]
    if details.virt_lines then
      rows[#rows + 1] = { mark[2], details.virt_lines_above == true }
    end
  end
  return rows
end
local function check_parameter(target, expected)
  local marks = api.nvim_buf_get_extmarks(target, -1, 0, -1, { details = true })
  for _, mark in ipairs(marks) do
    local details = mark[4]
    if details.hl_group == "LspSignatureActiveParameter" then
      local text = api.nvim_buf_get_text(target, mark[2], mark[3], details.end_row, details.end_col, {})
      check(text[1] == expected, "native signature highlights the active parameter")
      return
    end
  end
  error("native signature is missing its active parameter highlight")
end
vim.o.winborder = "single"
vim.lsp.buf.signature_help({ max_height = 4 })
win = vim.b[source_buf].lsp_floating_preview
buf = api.nvim_win_get_buf(win)
local signature_config = api.nvim_win_get_config(win)
check(signature_config.border[1] == "╭", "signature uses the shared rounded border")
check(vim.wo[win].winhighlight:find("LspToolsHoverBorder", 1, true), "signature uses the shared palette")
check(api.nvim_win_get_height(win) == 4, "signature honors caller-supplied size limits")
check(vim.inspect(signature_config.footer):find("↓ 0%", 1, true), "overflowing signature scrolls")
check(vim.inspect(signature_config.title):find("(1/2)", 1, true), "native overload title is retained")
check(not vim.b[buf].render_hook_calls, "hover render callback only runs for hover")
check(signature_fence_count(buf) == 4, "signature and example fences are concealed")
local expected_padding = { { 1, true }, { 1, false } }
check(vim.deep_equal(signature_padding(buf), expected_padding), "padding surrounds only the signature")
check_parameter(buf, "first")
vim.lsp.buf.signature_help({ max_height = 4 })
check(api.nvim_get_current_win() == win, "repeat signature help focuses the existing float")
check(vim.wo[win].concealcursor == "nvic", "fences stay concealed on the cursor row")
api.nvim_win_set_cursor(win, { 2, 0 })
vim.cmd.normal("j")
check(api.nvim_win_get_cursor(win)[1] == 4, "navigation skips the closing signature fence")
api.nvim_feedkeys(vim.keycode("<C-s>"), "mx", false)
check(vim.inspect(api.nvim_win_get_config(win).title):find("(2/2)", 1, true), "cycle updates the native title")
check_parameter(buf, "second")
check(signature_fence_count(buf) == 2, "cycling refreshes concealed rows for the next overload")
check(vim.deep_equal(signature_padding(buf), expected_padding), "cycling refreshes the signature padding")
check(api.nvim_win_get_height(win) == 3, "a short signature fits its single row and padding")
api.nvim_win_close(win, true)

vim.lsp.buf.signature_help({ max_height = 1 })
win = vim.b[source_buf].lsp_floating_preview
buf = api.nvim_win_get_buf(win)
check(#signature_padding(buf) == 0 and api.nvim_win_get_height(win) == 1, "tight floats prioritize the signature")
api.nvim_win_close(win, true)

vim.o.winborder = ""
vim.lsp.buf.signature_help()
win = vim.b[source_buf].lsp_floating_preview
buf = api.nvim_win_get_buf(win)
check(not api.nvim_win_get_config(win).title, "native inline overload title is not duplicated")
local heading = api.nvim_buf_get_lines(buf, 0, 1, false)[1]
check(heading:find("(1/2)", 1, true), "native inline overload title stays in the buffer")
check_parameter(buf, "first")
api.nvim_win_close(win, true)

signatures[1].documentation.value = table.concat({
  " 中文 See |maparg()| and pass {mode}. Example: >vim",
  "   let previous = maparg('K')",
  " <Restore the mapping with {dict}. Example: >vim",
  "   call mapset(previous)",
  " <",
}, "\n")
signatures[2].documentation = {
  kind = "markdown",
  value = "A Markdown example.\n\n```text\n|literal|\n```\n\n|Name|Value|\n|---|---|\n|first|second|",
}
vim.lsp.buf.signature_help()
win = vim.b[source_buf].lsp_floating_preview
buf = api.nvim_win_get_buf(win)
check(vim.treesitter.highlighter.active[buf], "signature starts Markdown highlighting independently of legacy syntax")
local function captured_text(target, lang)
  local captures = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(target, ns, 0, -1, { details = true })) do
    local details = mark[4]
    if details.hl_group and vim.endswith(details.hl_group, "." .. lang) then
      local text = api.nvim_buf_get_text(target, mark[2], mark[3], details.end_row, details.end_col, {})
      captures[table.concat(text, "\n")] = details
    end
  end
  return captures
end
local help = captured_text(buf, "vimdoc")
check(
  help["maparg()"] and help["maparg()"].hl_group == "@markup.link.vimdoc",
  "Vim help links use original byte columns"
)
check(help["|"] and help["|"].conceal == "", "Vim help link delimiters are concealed")
check(help["{mode}"] and help["{dict}"], "help parameters between the examples stay in prose")
local example = captured_text(buf, "vim")
check(example.let and example.call, "both indented Vim help examples get Vimscript highlights")
check_parameter(buf, "first")
vim.lsp.buf.signature_help()
api.nvim_feedkeys(vim.keycode("<C-s>"), "mx", false)
check_parameter(buf, "second")
check(not next(captured_text(buf, "vimdoc")), "Markdown tables and fenced examples keep Markdown highlighting")
check(not next(captured_text(buf, "vim")), "cycling clears Vimscript highlights from the previous overload")
api.nvim_win_close(win, true)
vim.lsp.buf_request_all, vim.lsp.get_client_by_id = request_all, get_client

vim.o.columns, vim.o.lines = 32, 12
buf, win = open(vim.split(string.rep("long documentation line with wrapping\n", 40), "\n"))
check(
  api.nvim_win_get_width(win) <= 28 and api.nvim_win_get_height(win) <= 8,
  "long documentation fits a small terminal and remains scrollable"
)
local shared, preview = pcall(require, "base_tools.preview")
if shared and preview.attach then
  local function bars()
    return vim.tbl_filter(function(id)
      return api.nvim_win_get_config(id).win == win
    end, api.nvim_list_wins())
  end
  check(#bars() == 1, "native hover uses the shared scrollbar")
  local footer = api.nvim_win_get_config(win).footer
  check(vim.inspect(footer):find("↓ 0%", 1, true), "shared footer retains direction arrows")
  require("lsp-tools.hover.scroll").close()
  check(api.nvim_win_is_valid(win) and api.nvim_buf_is_valid(buf), "detaching leaves the native hover open")
  check(#bars() == 0 and not api.nvim_win_get_config(win).footer, "detaching releases the shared scrollbar and footer")
end
api.nvim_win_close(win, true)
vim.o.columns, vim.o.lines = 100, 35
assert(not pcall(tools.setup, { hover = { float = { on_render = true } } }))
local wrapper = vim.lsp.util.open_floating_preview
check(not pcall(tools.setup, { hover = { float = { max_height = 0 } } }), "invalid float options rejected")
check(vim.lsp.util.open_floating_preview == wrapper, "invalid setup preserves existing adapter")
tools.setup({ hover = { float = false } })
check(vim.lsp.util.open_floating_preview == original, "float styling can be disabled independently")
tools.setup({ hover = true })
check(vim.lsp.util.open_floating_preview ~= original, "omitting float options enables styling")
tools.setup({ hover = false })
check(vim.lsp.util.open_floating_preview == original, "disabling hover restores native renderer")
print(("hover float: %d assertions passed"):format(count))
vim.cmd("qa!")
