local M = {}
local api = vim.api

local function markdown_rows(markdown, source, first, count, fenced)
  local excluded, quotes = vim.tbl_extend("force", {}, fenced or {}), {}
  if markdown then
    -- Compact pipe tables can contain the same tokens as Vim help links.
    local blocks = vim.treesitter.query.parse(
      "markdown",
      [[
      [(fenced_code_block) (pipe_table) (thematic_break) (link_reference_definition)] @block
      (block_quote) @quote
    ]]
    )
    for _, tree in ipairs(markdown:parse()) do
      for id, node in blocks:iter_captures(tree:root(), source, first - 1, count) do
        local rows = blocks.captures[id] == "quote" and quotes or excluded
        local start, _, stop, col = node:range()
        for row = start + 1, stop + (col == 0 and 0 or 1) do
          rows[row] = true
        end
      end
    end
  end
  return excluded, quotes
end

local function document_text(lines, first, excluded, quotes)
  local body, columns = {}, {}
  local indent, any_indent = math.huge, math.huge
  for row = first, #lines do
    local line = lines[row]
    local i = row - first + 1
    if not excluded[row] and line:find("%S") then
      columns[i] = #line:match("^[ \t]*")
      any_indent = math.min(any_indent, columns[i])
      if not (quotes and quotes[row]) then
        indent = math.min(indent, columns[i])
      end
      body[i] = line
    else
      columns[i], body[i] = 0, ""
    end
  end
  if any_indent == math.huge then
    return
  end

  -- LuaLS may indent the entire help excerpt, including the column-one code terminators.
  if indent == math.huge then
    indent = any_indent
  end
  for i, line in ipairs(body) do
    columns[i] = math.min(columns[i], indent)
    body[i] = line:sub(columns[i] + 1)
  end
  return table.concat(body, "\n") .. "\n", columns
end

local language_marker = ">%w[%w_+-]*[ \t]*"

-- Feed help examples through the normal Markdown fences and language injections.
-- The original hover response is kept separately by the float.
function M.markdown_examples(lines, markdown, source)
  if not source:find(language_marker .. "\n") then
    return
  end
  local excluded, quotes = markdown_rows(markdown, source, 1, #lines)
  local input, columns = document_text(lines, 1, excluded, quotes)
  if not input then
    return
  end
  local parser = vim.treesitter.get_string_parser(input, "vimdoc")
  local examples = vim.treesitter.query.parse("vimdoc", "(codeblock (language) (code)) @example")
  local openings, closings = {}, {}
  for _, node in examples:iter_captures(parser:parse()[1]:root(), input) do
    local start, col, stop, end_col = node:range()
    local first, last = start + 1, stop + 1
    local lang = vim.trim(vim.treesitter.get_node_text(node:named_child(0), input))
    local terminator_col = (columns[last] or 0) + 1
    local terminated = lines[last] and lines[last]:sub(terminator_col, terminator_col) == "<"
    local size = 3
    -- A bare >word can also be a Markdown blockquote. Look for the help closer.
    local valid = end_col == 0
      and (col > 0 or terminated)
      and lang:match("^%w[%w_+-]*$")
      and not excluded[last]
      and last > first + 1
    for row = first + 1, last - 1 do
      if excluded[row] then
        valid = false
        break
      end
      for backticks in lines[row]:gmatch("`+") do
        size = math.max(size, #backticks + 1)
      end
    end
    if valid then
      local fence = string.rep("`", size)
      openings[first] = { col = columns[first] + col, fence = fence .. lang }
      closings[last] = fence
    end
  end
  if not next(openings) then
    return
  end

  local result, in_example = {}, false
  for row = 1, #lines + 1 do
    local line = lines[row] or ""
    local from = 1
    if closings[row] then
      result[#result + 1] = closings[row]
      in_example = false
      local col = (columns[row] or 0) + 1
      if line:sub(col, col) == "<" then
        from = col + 1
      end
    end
    local opening = openings[row]
    if opening then
      local prefix = line:sub(from, opening.col):gsub("[ \t]+$", "")
      if prefix:find("%S") then
        result[#result + 1] = prefix
      end
      result[#result + 1] = opening.fence
      in_example = true
    elseif in_example then
      result[#result + 1] = line:sub(columns[row] + 1)
    elseif row <= #lines and (from == 1 or line:sub(from):find("%S")) then
      result[#result + 1] = line:sub(from)
    end
  end
  return result
end

local function captures(buf, lines, first, fenced, hover_has_examples)
  local markdown = vim.treesitter.get_parser(buf, "markdown")
  local excluded, quotes = markdown_rows(markdown, buf, first, #lines, fenced)
  if hover_has_examples ~= nil then
    excluded = vim.tbl_extend("force", excluded, quotes)
  end
  local text, columns = document_text(lines, first, excluded)
  if not text then
    return
  end
  local parser = vim.treesitter.get_string_parser(text, "vimdoc")
  parser:parse(true)
  local marks, detected = {}, hover_has_examples
  parser:for_each_tree(function(tree, language)
    local lang = language:lang()
    local query = vim.treesitter.query.get(lang, "highlights")
    if not query then
      return
    end
    for id, node, metadata in query:iter_captures(tree:root(), text) do
      local name = query.captures[id]
      local parent = node:parent()
      if lang == "vimdoc" and parent then
        detected = detected
          or parent:type() == "taglink"
          or (node:type() == "language" and parent:type() == "codeblock")
      end
      if name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" then
        local capture = metadata[id] or {}
        local range = vim.treesitter.get_range(node, text, capture)
        local row, col, end_row, end_col = range[1], range[2], range[4], range[5]
        if row == end_row or end_col > 0 then
          end_col = end_col + (columns[end_row + 1] or 0)
        end
        marks[#marks + 1] = {
          first - 1 + row,
          col + (columns[row + 1] or 0),
          {
            end_row = first - 1 + end_row,
            end_col = end_col,
            hl_group = "@" .. name .. "." .. lang,
            conceal = metadata.conceal or capture.conceal,
            priority = (tonumber(metadata.priority or capture.priority) or vim.hl.priorities.treesitter) + 10,
            strict = false,
          },
        }
      end
    end
  end)
  return detected and marks or nil
end

function M.highlight(buf, ns, lines, first, fenced, hover_has_examples)
  if not hover_has_examples then
    local candidate = false
    for row = first, #lines do
      local line = lines[row]
      local has_help_tag = line:find("|[^|%s]+|")
      local has_raw_example = hover_has_examples == nil and line:find(language_marker .. "$")
      if not fenced[row] and (has_help_tag or has_raw_example) then
        candidate = true
        break
      end
    end
    if not candidate then
      return
    end
  end
  local ok, marks = pcall(captures, buf, lines, first, fenced, hover_has_examples)
  if ok and marks then
    for _, mark in ipairs(marks) do
      api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], mark[3])
    end
  end
end

return M
