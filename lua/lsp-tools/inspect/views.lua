local M = {}
local render_table = require("base_tools.table").render
local server_status = require("lsp-tools.servers.status")
local renderers = {}
local request_highlights = { pending = "DiagnosticInfo", cancel = "DiagnosticWarn" }

M.pages = {
  { name = "overview", label = "Overview" },
  {
    name = "servers",
    label = "Servers",
    expand = "Show all server configs",
    collapse = "Show relevant server configs",
  },
  { name = "providers", label = "Providers", expand = "Show all methods", collapse = "Hide unsupported methods" },
  { name = "requests", label = "Requests", expand = "Show full history", collapse = "Show recent tool results" },
}

M.methods = {
  { "Hover", "textDocument/hover", "Hover queries capable clients." },
  { "Signature", "textDocument/signatureHelp" },
  { "Definition", "textDocument/definition" },
  { "Declaration", "textDocument/declaration" },
  { "Type definition", "textDocument/typeDefinition" },
  { "Implementation", "textDocument/implementation" },
  { "References", "textDocument/references" },
  { "Document highlights", "textDocument/documentHighlight", "Highlights query capable clients." },
  {
    "Document symbols",
    "textDocument/documentSymbol",
    "Outline and breadcrumbs choose one client. client_name and client_filter narrow the choice.",
  },
  { "Workspace symbols", "workspace/symbol" },
  { "Rename", "textDocument/rename", "Rename prompts when multiple clients match its filter." },
  { "Prepare rename", "textDocument/prepareRename" },
  { "Code action", "textDocument/codeAction", "Code actions query capable clients." },
  { "Resolve action", "codeAction/resolve" },
  { "Document links", "textDocument/documentLink", "Links query capable clients and prompt for different targets." },
  { "Resolve link", "documentLink/resolve" },
  { "Linked editing", "textDocument/linkedEditingRange", "Linked editing uses the first capable client by ID." },
  { "Pull diagnostics", "textDocument/diagnostic" },
  { "Workspace diagnostics", "workspace/diagnostic" },
  { "Call hierarchy", "textDocument/prepareCallHierarchy" },
  { "Type hierarchy", "textDocument/prepareTypeHierarchy" },
  { "Code lens", "textDocument/codeLens" },
  { "Inlay hints", "textDocument/inlayHint" },
}

local function client_label(client)
  return ("%s #%d"):format(client.name, client.id)
end

local function client_status(client)
  return client.initialized and "Attached" or "Initializing"
end

local function client_highlight(client)
  return client.initialized and "DiagnosticOk" or "DiagnosticInfo"
end

local function attached_names(clients)
  local names = {}
  for _, client in ipairs(clients) do
    names[client.name] = true
  end
  return names
end

local overview_columns = {
  { key = "client", header = "Client", priority = 100 },
  { key = "status", header = "Status", min_width = #"Initializing", priority = 80 },
  { key = "root", header = "Root", min_width = 8, priority = 20, truncate = "start" },
}

function renderers.overview(data, add, _, mark)
  if #data.clients == 0 then
    add({ "No client attached", "Comment" })
  else
    local rows = vim.tbl_map(function(client)
      return {
        client = client_label(client),
        status = client_status(client),
        root = client.root and vim.fn.fnamemodify(client.root, ":~") or "(none)",
      }
    end, data.clients)
    local table_lines = render_table({ width = data.width, columns = overview_columns, rows = rows })
    local header = table_lines[1]
    add({ header, "Title" })
    -- Find the status at its display column even when the client name contains the same word.
    local status_column = header:find("Status", 1, true)
    local status_pattern = status_column
      and ("\\%%%dv"):format(vim.fn.strdisplaywidth(header:sub(1, status_column - 1)) + 1)
    for i, row in ipairs(rows) do
      local line = table_lines[i + 1]
      local index = add(line)
      if status_pattern then
        local match = vim.fn.matchstrpos(line, status_pattern .. row.status)
        if match[2] >= 0 then
          mark(index, match[2], match[3], client_highlight(data.clients[i]))
        end
      end
    end
  end

  local attached = attached_names(data.clients)
  local issues = {}
  for _, server in ipairs(data.servers) do
    if server.matches_filetype and server.requested and not attached[server.name] then
      local issue
      if server.error then
        issue = "Configuration error"
      elseif not server.configured then
        issue = "Configuration unavailable"
      elseif server.executable == false then
        issue = "Executable missing"
      elseif not server.enabled then
        issue = server.pending and "Waiting for activation" or "Auto-activation disabled"
      end
      if issue then
        local hl = server.error and "DiagnosticError" or "DiagnosticWarn"
        issues[#issues + 1] = { name = server.name, text = issue, hl = hl }
      end
    end
  end
  if #issues > 0 then
    add("")
    add({ "Server issues", "Title" })
    for _, issue in ipairs(issues) do
      add({ issue.name, "Identifier" }, " · ", { issue.text, issue.hl })
    end
  end
end

local server_highlights = {
  Attached = "DiagnosticOk",
  Initializing = "DiagnosticInfo",
  ["Waiting for a matching filetype"] = "DiagnosticInfo",
  ["Configuration unavailable"] = "DiagnosticWarn",
}

function renderers.servers(data, add, expanded)
  local attached = attached_names(data.clients)
  local visible = vim.tbl_filter(function(server)
    return server.matches_filetype or attached[server.name] or expanded
  end, data.servers)

  add({ "Configured servers", "Title" })
  if #visible == 0 then
    add({ expanded and "No server configs selected" or "No matching server configs", "Comment" })
  end
  for _, server in ipairs(visible) do
    add({ server.name, "Identifier" }, { server.managed and " (managed)" or " (unmanaged)", "Comment" })
    local description = server_status.describe(server)
    local hl = server.error and "DiagnosticError"
      or description:find("Executable missing:", 1, true) == 1 and "DiagnosticWarn"
      or server_highlights[description]
      or "Comment"
    add("  ", { description, hl })
    if server.configured then
      add({ "  Command: ", "Comment" }, type(server.cmd) == "table" and table.concat(server.cmd, " ") or "(function)")
      local root = server.dynamic_root and "dynamic callback"
        or server.root
        or vim.inspect(server.root_markers, { newline = "", indent = "" })
      add({ "  Root policy: ", "Comment" }, root, server.workspace_required and " · workspace required" or "")
      add({ "  Filetypes: ", "Comment" }, server.filetypes and table.concat(server.filetypes, ", ") or "any")
    end
  end

  if #data.clients > 0 then
    add("")
    add({ "Attached clients", "Title" })
    for _, client in ipairs(data.clients) do
      add({ client_label(client), "Identifier" }, " · ", { client_status(client), client_highlight(client) })
      add({ "  Root: ", "Comment" }, { client.root or "(none)", "Directory" })
      if client.encoding then
        add({ "  Encoding: ", "Comment" }, client.encoding)
      end
      for _, folder in ipairs(client.workspaces) do
        add({ "  Workspace: ", "Comment" }, { folder, "Directory" })
      end
    end
  end
end

function renderers.providers(data, add, expanded)
  local has_rows = false
  for _, method in ipairs(M.methods) do
    local providers = {}
    for _, client in ipairs(data.clients) do
      if client.methods[method[2]] then
        providers[#providers + 1] = client_label(client)
      end
    end
    if #providers > 0 or expanded then
      has_rows = true
      local status = #providers > 0 and table.concat(providers, ", ") or { "Unsupported", "Comment" }
      add({ method[1], "Identifier" }, "  ", status)
      if method[3] and (expanded or #providers > 1) then
        add({ "  " .. method[3], "Comment" })
      end
    end
  end
  if not has_rows then
    add({ #data.clients == 0 and "No client attached" or "No providers for the listed methods", "Comment" })
  end
end

function renderers.requests(data, add, expanded)
  add({ "In-flight requests", "Title" })
  local has_pending = false
  for _, client in ipairs(data.clients) do
    for _, pending in ipairs(client.pending) do
      has_pending = true
      add(
        ("%s · Request #%d "):format(client_label(client), pending.id),
        { pending.status, request_highlights[pending.status] or "Comment" },
        " · ",
        { pending.method, "Identifier" }
      )
    end
  end
  if not has_pending then
    add({ "No in-flight requests", "Comment" })
  end

  local limit = expanded and #data.outcomes or math.min(#data.outcomes, 5)
  add("")
  add({ "Recent tool results", "Title" })
  for i = #data.outcomes, #data.outcomes - limit + 1, -1 do
    local outcome = data.outcomes[i]
    local status = outcome.error and { "ERROR: " .. outcome.error, "DiagnosticError" }
      or outcome.empty and { "empty", "Comment" }
      or { "result", "DiagnosticOk" }
    add(outcome.client, " · ", { outcome.method, "Identifier" }, (" · %d ms · "):format(outcome.elapsed_ms), status)
  end
  if limit == 0 then
    add({ "No tool results recorded for this buffer", "Comment" })
  end

  if expanded then
    add("")
    add({ "Native request lifecycle (status only)", "Title" })
    for i = #data.lifecycle, 1, -1 do
      local event = data.lifecycle[i]
      add(
        ("Client #%d request #%d · "):format(event.client_id, event.id),
        { event.method, "Identifier" },
        " · ",
        { event.status, request_highlights[event.status] or "Comment" }
      )
    end
    if #data.lifecycle == 0 then
      add({ "No lifecycle events recorded for this buffer", "Comment" })
    end
  end
end

function M.render(view, data, source, expanded)
  local lines, highlights = {}, {}
  local function mark(row, first, last, hl)
    if last > first then
      highlights[#highlights + 1] = { row, first, last, hl }
    end
  end
  local function add(...)
    local row, col = #lines, 0
    local parts = {}
    for i, part in ipairs({ ... }) do
      local text, hl
      if type(part) == "table" then
        text, hl = part[1], part[2]
      else
        text = part
      end
      text = text:gsub("%s*[\r\n]+%s*", " ")
      parts[i] = text
      if hl then
        mark(row, col, col + #text, hl)
      end
      col = col + #text
    end
    lines[row + 1] = table.concat(parts)
    return row
  end
  add({ source, "Directory" })
  add("")
  renderers[view](data, add, expanded, mark)
  return lines, highlights
end

return M
