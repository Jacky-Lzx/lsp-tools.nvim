local M = {}
local api = vim.api

local function document_text(buf, lines, first, fenced)
  local excluded = vim.tbl_extend("force", {}, fenced)
  local markdown = vim.treesitter.get_parser(buf, "markdown")
  if markdown then
    -- Compact pipe tables can contain the same tokens as Vim help links.
    local tables = vim.treesitter.query.parse("markdown", "(pipe_table) @table")
    for _, tree in ipairs(markdown:parse()) do
      for _, node in tables:iter_captures(tree:root(), buf, first - 1, #lines) do
        local start, _, stop, col = node:range()
        for row = start + 1, stop + (col == 0 and 0 or 1) do
          excluded[row] = true
        end
      end
    end
  end

  local body, indent = {}, math.huge
  for row = first, #lines do
    local line = lines[row]
    if not excluded[row] and line:find("%S") then
      indent = math.min(indent, #line:match("^[ \t]*"))
      body[row - first + 1] = line
    else
      body[row - first + 1] = ""
    end
  end
  if indent == math.huge then
    return
  end

  -- LuaLS may indent the entire help excerpt, including the column-one code terminators.
  local columns = {}
  for i, line in ipairs(body) do
    columns[i] = math.min(#line, indent)
    body[i] = line:sub(columns[i] + 1)
  end
  return table.concat(body, "\n"), columns
end

local function captures(buf, lines, first, fenced)
  local text, columns = document_text(buf, lines, first, fenced)
  if not text then
    return
  end
  local parser = vim.treesitter.get_string_parser(text, "vimdoc")
  parser:parse(true)
  local marks, detected = {}, false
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

function M.highlight(buf, ns, lines, first, fenced)
  for row = first, #lines do
    local line = lines[row]
    if not fenced[row] and (line:find("|[^|%s]+|") or line:find(">%w[%w_+-]*%s*$")) then
      local ok, marks = pcall(captures, buf, lines, first, fenced)
      if ok and marks then
        for _, mark in ipairs(marks) do
          api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], mark[3])
        end
      end
      return
    end
  end
end

return M
