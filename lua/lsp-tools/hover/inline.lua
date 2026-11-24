local M = {}

local function reference_key(node, source)
  local key = vim.treesitter.get_node_text(node, source)
  if node:type() == "link_label" then
    key = key:sub(2, -2)
  end
  key = vim.trim(key):gsub("%s+", " ")
  return vim.fn.tolower(key)
end

-- Concealed bytes still affect Neovim's linebreak calculations. Materialize
-- inline text and transfer its styles to extmarks, leaving block syntax intact.
function M.layout(lines)
  local source = table.concat(lines, "\n")
  local ok, parser = pcall(vim.treesitter.get_string_parser, source, "markdown")
  if not ok then
    return lines, {}
  end
  local cuts, styles, references = {}, {}, {}
  local function inline(node)
    local text = vim.treesitter.get_node_text(node, source)
    local parsed, nested = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
    if not parsed then
      return
    end
    local base_row, base_col = node:start()
    local function range(child)
      local row, first, last_row, last = child:range()
      if row ~= last_row then
        return
      end
      local offset = row == 0 and base_col or 0
      return base_row + row + 1, first + offset, last + offset
    end
    local function cut(row, first, last)
      cuts[row] = cuts[row] or {}
      cuts[row][#cuts[row] + 1] = { first, last }
    end
    local function visit(child)
      local kind = child:type()
      local row, first, last = range(child)
      if kind == "code_span" then
        -- Keep complex code spans verbatim so their contents cannot be
        -- reinterpreted as Markdown after removing the surrounding backticks.
        local raw = vim.treesitter.get_node_text(child, text)
        local value = raw:gsub("^`+", ""):gsub("`+$", "")
        if not row or not value:match("^[%w_./:%-]+$") or value:match("^[-_]+$") then
          return
        end
      end
      if not row and (kind == "emphasis" or kind == "strong_emphasis") then
        return
      end
      if row then
        local group = ({
          code_span = "@markup.raw.markdown_inline",
          emphasis = "@markup.italic.markdown_inline",
          strong_emphasis = "@markup.strong.markdown_inline",
        })[kind]
        if group then
          styles[#styles + 1] = { row = row, first = first, last = last, group = group }
        elseif kind == "full_reference_link" or kind == "collapsed_reference_link" then
          local label = child:named_child(0)
          local label_row, label_first, label_last = range(label)
          if label_row == row then
            cut(row, first, label_first)
            cut(row, label_last, last)
            styles[#styles + 1] = {
              row = row,
              first = label_first,
              last = label_last,
              group = "@markup.link.label.markdown_inline",
              reference = reference_key(child:named_child(1) or label, text),
            }
            visit(label)
            return
          end
        elseif kind == "code_span_delimiter" or kind == "emphasis_delimiter" then
          cut(row, first, last)
          return
        end
      end
      for descendant in child:iter_children() do
        visit(descendant)
      end
    end
    visit(nested:parse()[1]:root())
  end
  local function visit(node)
    if node:type() == "inline" then
      inline(node)
      return
    end
    if node:type() == "link_reference_definition" then
      local label, destination = node:named_child(0), node:named_child(1)
      if destination and destination:type() == "link_destination" then
        local key = reference_key(label, source)
        local url = vim.treesitter.get_node_text(destination, source)
        references[key] = references[key] or url:gsub("^<(.*)>$", "%1"):gsub("\\([%p])", "%1")
      end
      return
    end
    for child in node:iter_children() do
      visit(child)
    end
  end
  visit(parser:parse()[1]:root())
  local function column(row, col)
    local removed = 0
    for _, span in ipairs(cuts[row] or {}) do
      removed = removed + math.max(0, math.min(col, span[2]) - span[1])
    end
    return col - removed
  end
  for _, style in ipairs(styles) do
    style.first, style.last = column(style.row, style.first), column(style.row, style.last)
    style.url = references[style.reference]
    style.reference = nil
  end
  local result = vim.list_slice(lines)
  for row, spans in pairs(cuts) do
    table.sort(spans, function(a, b)
      return a[1] > b[1]
    end)
    for _, span in ipairs(spans) do
      result[row] = result[row]:sub(1, span[1]) .. result[row]:sub(span[2] + 1)
    end
  end
  return result, styles
end

return M
