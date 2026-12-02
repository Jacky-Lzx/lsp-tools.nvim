-- Style native LSP documentation floats while retaining their request and focus lifecycle.
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace("lsp-tools.hover.float")
local winhighlight = "Normal:LspToolsHoverNormal,NormalFloat:LspToolsHoverNormal,FloatBorder:LspToolsHoverBorder"
local installed

local function paragraphs(contents)
  local lines = vim.tbl_map(function(line)
    return line:gsub("\r$", "")
  end, contents)
  -- Let the Markdown grammar distinguish prose from code, lists and tables.
  -- Without a parser, retain the source layout rather than guessing boundaries.
  local source = table.concat(lines, "\n")
  local ok, parser = pcall(vim.treesitter.get_string_parser, source, "markdown")
  if not ok then
    return lines, false
  end
  local normalized, layout, has_examples =
    pcall(require("lsp-tools.hover.vimdoc").markdown_layout, lines, parser, source)
  if normalized and layout then
    lines = layout
    parser = vim.treesitter.get_string_parser(table.concat(lines, "\n"), "markdown")
  end
  local joins = {}
  local function reflow(node)
    if node:type() == "paragraph" then
      local parent = node:parent():type()
      if parent == "section" or parent == "document" or parent == "list_item" then
        -- A paragraph's range can include indentation on the next list item.
        -- Only the inline child identifies the rows containing its actual text.
        local inline = node:named_child(0)
        local first, _, last, col = (inline or node):range()
        if col == 0 then
          last = last - 1
        end
        for row = first + 1, last do
          local previous = lines[row]
          local slashes = previous:match("(\\+)$") or ""
          if not previous:match("  $") and #slashes % 2 == 0 then
            joins[row + 1] = true
          end
        end
      end
    end
    for child in node:iter_children() do
      reflow(child)
    end
  end
  reflow(parser:parse()[1]:root())
  local joined = {}
  for row, line in ipairs(lines) do
    if joins[row] then
      joined[#joined] = joined[#joined]:gsub("%s+$", "") .. " " .. line:gsub("^%s+", "")
    else
      joined[#joined + 1] = line
    end
  end
  -- Resolve links after reflow: a label or destination may span source lines.
  lines = joined
  source = table.concat(lines, "\n")
  parser = vim.treesitter.get_string_parser(source, "markdown")
  local replacements, references = {}, {}
  local prefix = "lsp-hover-"
  while source:find(prefix, 1, true) do
    prefix = prefix .. "x"
  end
  local function visit(node)
    if node:type() == "inline" then
      -- Long concealed destinations still influence Neovim's word wrapping.
      -- Use short reference links and retain destinations in hidden definitions.
      local text = vim.treesitter.get_node_text(node, source)
      local parsed, inline = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
      if parsed then
        local row, col = node:start()
        local function links(child)
          if child:type() == "inline_link" then
            local label = child:child(1)
            local first_row, first_col, last_row, last_col = child:range()
            if label and label:type() == "link_text" and first_row == last_row then
              local original = vim.treesitter.get_node_text(child, text)
              local name = prefix .. (#references + 1)
              references[#references + 1] = "[" .. name .. "]: " .. original:match("%]%((.*)%)$")
              replacements[#replacements + 1] = {
                row = row + first_row + 1,
                first = first_col + (first_row == 0 and col or 0),
                last = last_col + (last_row == 0 and col or 0),
                text = "[" .. vim.treesitter.get_node_text(label, text) .. "][" .. name .. "]",
              }
            end
            return
          end
          for nested in child:iter_children() do
            links(nested)
          end
        end
        links(inline:parse()[1]:root())
      end
      return
    end
    for child in node:iter_children() do
      visit(child)
    end
  end
  visit(parser:parse()[1]:root())
  for i = #replacements, 1, -1 do
    local edit = replacements[i]
    local line = lines[edit.row]
    lines[edit.row] = line:sub(1, edit.first) .. edit.text .. line:sub(edit.last + 1)
  end
  local result = lines
  if #references > 0 then
    result[#result + 1] = ""
    vim.list_extend(result, references)
  end
  return result, normalized and has_examples == true
end

local function navigation(buf, hidden)
  if not next(hidden) then
    return
  end
  for key, motion in pairs({
    j = "j",
    k = "k",
    gj = "gj",
    gk = "gk",
    ["<Down>"] = "j",
    ["<Up>"] = "k",
    ["<C-n>"] = "j",
    ["<C-p>"] = "k",
  }) do
    vim.keymap.set({ "n", "x" }, key, function()
      -- Count visible steps, keeping native columns, wrapping and Visual selection.
      for _ = 1, vim.v.count1 do
        local pos
        repeat
          local before = api.nvim_win_get_cursor(0)
          vim.cmd.normal({ motion, bang = true })
          pos = api.nvim_win_get_cursor(0)
          if pos[1] == before[1] and pos[2] == before[2] then
            return
          end
        until not hidden[pos[1]] or vim.wo.conceallevel == 0
      end
    end, { buffer = buf, silent = true, desc = "Move across visible documentation lines" })
  end
end

local function definition(name)
  local seen = {}
  while name and not seen[name] do
    seen[name] = true
    local value = api.nvim_get_hl(0, { name = name, link = true, create = false })
    if not value.link then
      return value
    end
    name = value.link
  end
  return {}
end

local function highlights(c)
  local normal, editor = definition("NormalFloat"), definition("Normal")
  local bg = c and c.ui.float_bg or normal.bg or "NONE"
  local groups = {
    Normal = { fg = c and c.ui.float_fg or normal.fg or editor.fg, bg = bg },
    Border = { fg = c and c.ui.border or definition("FloatBorder").fg, bg = bg },
    ScrollThumb = c and { fg = c.ui.accent, bg = bg } or { link = "Title" },
    Title = c and { fg = c.ui.accent, bold = true } or { link = "Title" },
  }
  for suffix, value in pairs(groups) do
    local public, target = "LspToolsHover" .. suffix, "LspToolsDefaultHover" .. suffix
    api.nvim_set_hl(0, target, value)
    local empty = vim.tbl_isempty(api.nvim_get_hl(0, { name = public, create = false }))
    api.nvim_set_hl(0, public, { link = target, default = not empty })
  end
end

local function conceal_fences(buf, lines)
  local ok, markdown = pcall(require, "base_tools.markdown")
  if ok then
    return markdown.conceal_fences(buf, ns)
  end

  local fence
  local hidden, fenced = {}, {}
  for row, line in ipairs(lines) do
    local marker, rest = line:match("^%s*([`~]+)(.*)$")
    if marker and #marker >= 3 and (marker:match("^`+$") or marker:match("^~+$")) then
      local opening = not fence and not (marker:sub(1, 1) == "`" and rest:find("`", 1, true))
      local closing = fence and marker:sub(1, 1) == fence:sub(1, 1) and #marker >= #fence and rest:match("^%s*$")
      if opening or closing then
        fence = opening and marker or nil
        hidden[row] = true
        api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { conceal_lines = "" })
      end
    end
    if fence or hidden[row] then
      fenced[row] = true
    end
  end
  return hidden, fenced
end

local function render_signature(buf, win, opts)
  vim.wo[win].conceallevel = 2
  vim.wo[win].concealcursor = "nvic"
  if not vim.treesitter.highlighter.active[buf] then
    pcall(vim.treesitter.start, buf, "markdown")
  end
  -- Overload cycling replaces the text in the same buffer.
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local hidden, fenced = conceal_fences(buf, lines)
  navigation(buf, hidden)
  local fences = vim.tbl_keys(hidden)
  table.sort(fences)
  local opening, closing = fences[1], fences[2]
  if closing and closing > opening + 1 then
    local first = closing + 1
    local separator = lines[first]
    if separator == "---" or (separator and separator:sub(1, #"─") == "─") then
      first = first + 1
    end
    if first <= #lines then
      require("lsp-tools.hover.vimdoc").highlight(buf, ns, lines, first, fenced)
    end
    if math.min(opts.height or opts.max_height, opts.max_height) >= 3 then
      -- Anchor the padding to the visible signature so the native highlight keeps its offsets.
      api.nvim_buf_set_extmark(buf, ns, opening, 0, {
        virt_lines = { { { " " } } },
        virt_lines_above = true,
      })
      api.nvim_buf_set_extmark(buf, ns, closing - 2, 0, { virt_lines = { { { " " } } } })
    end
  end
  if not opts.height and next(hidden) then
    local height = api.nvim_win_text_height(win, {}).all
    api.nvim_win_set_height(win, math.max(1, math.min(height, opts.max_height)))
  end
end

local function open_link()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local pos = { row - 1, col }
  local marks = api.nvim_buf_get_extmarks(0, ns, pos, pos, { details = true, overlap = true })
  local url
  for _, mark in ipairs(marks) do
    local details = mark[4]
    if details.url and col < details.end_col then
      url = details.url
      break
    end
  end
  url = url or vim.fn.expand("<cfile>"):match("^https?://.+")
  if not url then
    vim.notify("No documentation link at the cursor", vim.log.levels.INFO)
    return
  end
  local _, err = vim.ui.open(url)
  if err then
    vim.notify(err, vim.log.levels.ERROR)
  end
end

local function render(buf, win, markdown, opts, styles, has_examples)
  require("lsp-tools.ui.window").apply(win, {
    linebreak = true,
    breakindent = true,
    breakindentopt = "list:-1",
    winhighlight = winhighlight,
  })
  local preview
  if markdown then
    -- The float renders Markdown explicitly and needs no Markdown editing plugins.
    api.nvim_win_call(win, function()
      vim.cmd.setlocal({ args = { "filetype=markdown" }, mods = { noautocmd = true } })
    end)
    vim.bo[buf].formatlistpat = [[^\s*\%([-+*]\|\d\+[.)]\)\s\+]]
    local target = require("lsp-tools.hover.scroll").attach(win)
    if target and target.set_format then
      preview = target
      preview:set_format("markdown", { rule_highlight = "LspToolsHoverBorder" })
      if not vim.treesitter.highlighter.active[buf] then
        vim.bo[buf].syntax = "markdown"
      end
    else
      if not pcall(vim.treesitter.start, buf, "markdown") then
        vim.bo[buf].syntax = "markdown"
      end
      vim.wo[win].conceallevel = 2
      vim.wo[win].concealcursor = "nvic"
    end
    for _, style in ipairs(styles) do
      api.nvim_buf_set_extmark(buf, ns, style.row, style.first + 1, {
        end_col = style.last + 1,
        hl_group = style.group,
        url = style.url,
        priority = 110,
      })
    end
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    local hidden, fenced
    if preview then
      hidden, fenced = preview:markdown_rows()
    else
      hidden, fenced = conceal_fences(buf, lines)
    end
    require("lsp-tools.hover.vimdoc").highlight(buf, ns, lines, 1, fenced, has_examples)
    for row, line in ipairs(lines) do
      if not fenced[row] then
        if line:match("^%s*%[lsp%-hover%-x*%d+%]:") then
          hidden[row] = true
          api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { conceal_lines = "" })
        end
        local heading = line:match("^%s*#+%s+")
        if heading then
          api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { end_col = #heading, conceal = "" })
        elseif not preview and line:match("^%s*%-%-%-+%s*$") then
          api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
            virt_text = {
              {
                string.rep("─", math.max(1, api.nvim_win_get_width(win) - 1)),
                "LspToolsHoverBorder",
              },
            },
            virt_text_pos = "overlay",
          })
        end
      end
    end
    navigation(buf, hidden)
  else
    vim.wo[win].conceallevel = 2
    vim.wo[win].concealcursor = "nvic"
  end
  vim.keymap.set("n", "gx", open_link, { buffer = buf, desc = "Open documentation link" })
  if not opts.height then
    if preview then
      preview:fit_height({ max_height = opts.max_height })
    else
      local height = api.nvim_win_text_height(win, {}).all
      api.nvim_win_set_height(win, math.max(1, math.min(height, opts.max_height)))
    end
  end
end

function M.disable()
  if not installed then
    return
  end
  installed.enabled = false
  require("lsp-tools.hover.scroll").close()
  if installed.stop then
    installed.stop()
  end
  if vim.lsp.util.open_floating_preview == installed.wrapper then
    vim.lsp.util.open_floating_preview = installed.original
  end
  api.nvim_del_augroup_by_id(installed.group)
  installed = nil
end

function M.setup(opts)
  opts = require("lsp-tools.config").tool("hover", { float = opts }).float
  M.disable()
  if opts == false then
    return
  end
  local state = { enabled = true, original = vim.lsp.util.open_floating_preview }
  state.wrapper = function(contents, syntax, options)
    local method = options and options.focus_id
    local signature = method == "textDocument/signatureHelp"
    if not state.enabled or (method ~= "textDocument/hover" and not signature) then
      return state.original(contents, syntax, options)
    end
    local styled = vim.tbl_extend("force", {
      border = opts.border,
      title = { { signature and " Signature Help " or " Documentation ", "LspToolsHoverTitle" } },
      title_pos = "left",
      max_width = opts.max_width,
      max_height = opts.max_height,
    }, options)
    styled.max_width = math.max(1, math.min(styled.max_width, vim.o.columns - 4))
    styled.max_height = math.max(1, math.min(styled.max_height, vim.o.lines - 4))
    if styled.border == "none" or styled.border == "" then
      styled.title, styled.title_pos = nil, nil
    end
    if signature then
      if
        not options.border
        and vim.o.winborder == ""
        and type(options.title) == "string"
        and contents[1] == "# " .. options.title
      then
        -- Neovim has placed the overload title inside the buffer already.
        styled.title = nil
      end
      -- Neovim highlights the active parameter using coordinates in the original text.
      local buf, win = state.original(contents, syntax, styled)
      require("lsp-tools.ui.window").set(win, { winhighlight = winhighlight, winblend = 0 })
      if syntax == "markdown" then
        render_signature(buf, win, styled)
      end
      require("lsp-tools.hover.scroll").attach(win)
      return buf, win
    end
    local markdown = syntax == "markdown"
    local display, styles, has_examples = contents, {}, false
    if markdown then
      display, has_examples = paragraphs(contents)
      display, styles = require("lsp-tools.hover.inline").layout(display)
    end
    local padded = { " " }
    for _, line in ipairs(display) do
      padded[#padded + 1] = " " .. line:gsub("\r$", "") .. " "
    end
    padded[#padded + 1] = " "
    -- Native Markdown styling depends on g:syntax_on and can fail without a parser.
    -- Start highlighting explicitly after opening, independent of legacy syntax.
    local buf, win = state.original(padded, markdown and "plaintext" or syntax, styled)
    if not vim.b[buf].lsp_tools_hover_float then
      vim.b[buf].lsp_tools_hover_float = true
      vim.b[buf].lsp_tools_hover_source = contents
      render(buf, win, markdown, styled, styles, has_examples)
      if opts.on_render then
        local ok, err = pcall(opts.on_render, { buf = buf, win = win, contents = contents, syntax = syntax })
        if not ok then
          vim.notify("lsp-tools hover.float.on_render: " .. tostring(err), vim.log.levels.ERROR)
        end
      end
    end
    require("lsp-tools.hover.scroll").attach(win)
    return buf, win
  end
  state.group = api.nvim_create_augroup("LspToolsHoverFloat", { clear = true })
  local function attach()
    local themes = package.loaded.theme_tools
    if not state.stop and type(themes) == "table" and type(themes.on_change) == "function" then
      state.stop = themes.on_change("lsp-tools:hover-float", highlights)
    end
    return state.stop ~= nil
  end
  api.nvim_create_autocmd("ColorScheme", {
    group = state.group,
    callback = function()
      if not attach() then
        highlights()
      end
    end,
  })
  api.nvim_create_autocmd("User", { group = state.group, pattern = "ThemeToolsReady", callback = attach })
  if not attach() then
    highlights()
  end
  vim.lsp.util.open_floating_preview = state.wrapper
  installed = state
end

return M
