local M = {}

---A one-based line number and a zero-based byte column.
---@alias lsp_tools.OutlinePosition { [1]: integer, [2]: integer }

---@class lsp_tools.OutlineNode
---@field name string Symbol name.
---@field detail string Symbol detail, or an empty string.
---@field kind? lsp.SymbolKind Symbol kind, when supplied by the server.
---@field range { [1]: lsp_tools.OutlinePosition, [2]: lsp_tools.OutlinePosition } Start and exclusive end of the symbol.
---@field position lsp_tools.OutlinePosition Jump target from selectionRange or the full range.
---@field parent? lsp_tools.OutlineNode Enclosing symbol, if any.
---@field children lsp_tools.OutlineNode[] Nested symbols in server order.
---@field key string Hierarchical identity used for folding and row selection.

---@class lsp_tools.OutlineRow
---@field node lsp_tools.OutlineNode Symbol displayed on this row.
---@field depth integer Zero-based depth after filtering.
---@field parent? lsp_tools.OutlineNode Nearest included ancestor, if any.
---@field children boolean Whether any descendant passes the filter, including when folded.

local function before(a, b)
  return a[1] < b[1] or a[1] == b[1] and a[2] < b[2]
end

---Normalize document symbols against a source snapshot.
---Invalid ranges and symbols from other URIs are skipped. SymbolInformation stays flat even when containerName is present.
---@param symbols lsp.DocumentSymbol[]|lsp.SymbolInformation[]|nil The provider's document symbol result.
---@param lines string[] Source lines from the request snapshot.
---@param encoding lsp.PositionEncodingKind The provider's character offset encoding.
---@param uri string URI of the source document.
---@return lsp_tools.OutlineNode[] roots Top-level nodes in server order.
function M.normalize(symbols, lines, encoding, uri)
  local function position(pos, eof)
    if
      type(pos) ~= "table"
      or type(pos.line) ~= "number"
      or type(pos.character) ~= "number"
      or pos.line < 0
      or pos.character < 0
      or pos.line % 1 ~= 0
      or pos.character % 1 ~= 0
    then
      return
    end

    if eof and pos.line == #lines and pos.character == 0 then
      return { #lines + 1, 0 }
    end

    local line = lines[pos.line + 1]
    if not line then
      return
    end

    local ok, byte = pcall(vim.str_byteindex, line, encoding, pos.character, true)
    if ok and byte <= #line then
      return { pos.line + 1, byte }
    end
  end

  local function range(value)
    if type(value) ~= "table" then
      return
    end

    local a, b = position(value.start), position(value["end"], true)
    if a and b and not before(b, a) then
      return { a, b }
    end
  end

  local function walk(items, parent)
    local nodes, duplicates = {}, {}

    for _, symbol in ipairs(items or {}) do
      local location = symbol.location

      if type(symbol.name) == "string" and (not location or location.uri == uri) then
        local extent = range(symbol.range or location and location.range)
        local selection = range(symbol.selectionRange or symbol.range or location and location.range)

        if extent and selection then
          local id = tostring(symbol.kind) .. ":" .. symbol.name
          duplicates[id] = (duplicates[id] or 0) + 1
          local node = {
            name = symbol.name,
            detail = symbol.detail or "",
            kind = symbol.kind,
            range = extent,
            position = selection[1],
            parent = parent,
            key = (parent and parent.key or "") .. "/" .. #id .. ":" .. id .. ":" .. duplicates[id],
          }
          node.children = walk(not location and symbol.children or nil, node)

          nodes[#nodes + 1] = node
        end
      end
    end

    return nodes
  end

  return walk(symbols)
end

---Flatten the symbol tree into sidebar rows in display order.
---Matching descendants of a filtered node are promoted to the nearest included ancestor or the top level.
---@param roots lsp_tools.OutlineNode[] Root symbols from normalize().
---@param folds table<string, boolean> True entries mark folded nodes by key.
---@param include? fun(node: lsp_tools.OutlineNode): boolean Visibility predicate. Omit to include all symbols.
---@return lsp_tools.OutlineRow[] rows The visible rows after filtering and folding.
function M.rows(roots, folds, include)
  local rows = {}

  local function has_child(nodes)
    for _, node in ipairs(nodes) do
      if not include or include(node) or has_child(node.children) then
        return true
      end
    end

    return false
  end

  local function walk(nodes, depth, visible_parent)
    for _, node in ipairs(nodes) do
      if not include or include(node) then
        rows[#rows + 1] = { node = node, depth = depth, parent = visible_parent, children = has_child(node.children) }
        if not folds[node.key] then
          walk(node.children, depth + 1, node)
        end
      else
        walk(node.children, depth, visible_parent)
      end
    end
  end

  walk(roots, 0)

  return rows
end

---Find the last included symbol in a depth-first walk of the ranges enclosing the cursor.
---Ranges include their start and exclude their end. Folding is resolved by the sidebar.
---@param roots lsp_tools.OutlineNode[] Root symbols from normalize().
---@param cursor lsp_tools.OutlinePosition Cursor position in the source buffer.
---@param include? fun(node: lsp_tools.OutlineNode): boolean Visibility predicate. Omit to include all symbols.
---@return lsp_tools.OutlineNode|nil node The matching symbol, if any.
function M.current(roots, cursor, include)
  local found
  local function walk(nodes)
    for _, node in ipairs(nodes) do
      if not before(cursor, node.range[1]) and before(cursor, node.range[2]) then
        if not include or include(node) then
          found = node
        end

        walk(node.children)
      end
    end
  end

  walk(roots)

  return found
end

return M
