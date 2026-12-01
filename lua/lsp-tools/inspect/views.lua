local M = {}
local clip = require("base_tools.text").clip
local server_status = require("lsp-tools.servers.status")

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

local function attached_names(clients)
  local names = {}
  for _, client in ipairs(clients) do
    names[client.name] = true
  end
  return names
end

function M.overview(data, lines)
  if #data.clients == 0 then
    lines[#lines + 1] = "No client attached"
  else
    local client_width, status_width = #"Client", #"Status"
    for _, client in ipairs(data.clients) do
      client_width = math.max(client_width, vim.fn.strdisplaywidth(client_label(client)))
      status_width = math.max(status_width, #client_status(client))
    end
    client_width = math.min(client_width, math.max(#"Client", data.width - status_width - 12))
    local root_width = math.max(#"Root", data.width - client_width - status_width - 4)
    local function row(label, status, root)
      label = clip(label, client_width)
      root = clip(root, root_width, { side = "start" })
      return label
        .. string.rep(" ", client_width + 2 - vim.fn.strdisplaywidth(label))
        .. status
        .. string.rep(" ", status_width + 2 - #status)
        .. root
    end
    lines[#lines + 1] = row("Client", "Status", "Root")
    for _, client in ipairs(data.clients) do
      local root = client.root and vim.fn.fnamemodify(client.root, ":~") or "(none)"
      lines[#lines + 1] = row(client_label(client), client_status(client), root)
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
        issues[#issues + 1] = server.name .. " · " .. issue
      end
    end
  end
  if #issues > 0 then
    vim.list_extend(lines, { "", "Server issues" })
    vim.list_extend(lines, issues)
  end
end

function M.servers(data, lines, expanded)
  local attached = attached_names(data.clients)
  local visible = vim.tbl_filter(function(server)
    return server.matches_filetype or attached[server.name] or expanded
  end, data.servers)

  lines[#lines + 1] = "Configured servers"
  if #visible == 0 then
    lines[#lines + 1] = expanded and "No server configs selected" or "No matching server configs"
  end
  for _, server in ipairs(visible) do
    lines[#lines + 1] = ("%s (%s)"):format(server.name, server.managed and "managed" or "unmanaged")
    lines[#lines + 1] = "  " .. server_status.describe(server)
    if server.configured then
      lines[#lines + 1] = "  Command: "
        .. (type(server.cmd) == "table" and table.concat(server.cmd, " ") or "(function)")
      local root = server.dynamic_root and "dynamic callback"
        or server.root
        or vim.inspect(server.root_markers, { newline = "", indent = "" })
      lines[#lines + 1] = "  Root policy: " .. root .. (server.workspace_required and " · workspace required" or "")
      lines[#lines + 1] = "  Filetypes: " .. (server.filetypes and table.concat(server.filetypes, ", ") or "any")
    end
  end

  if #data.clients > 0 then
    vim.list_extend(lines, { "", "Attached clients" })
    for _, client in ipairs(data.clients) do
      lines[#lines + 1] = client_label(client) .. " · " .. client_status(client)
      lines[#lines + 1] = "  Root: " .. (client.root or "(none)")
      if client.encoding then
        lines[#lines + 1] = "  Encoding: " .. client.encoding
      end
      for _, folder in ipairs(client.workspaces) do
        lines[#lines + 1] = "  Workspace: " .. folder
      end
    end
  end
end

function M.providers(data, lines, expanded)
  local start = #lines
  for _, method in ipairs(M.methods) do
    local providers = {}
    for _, client in ipairs(data.clients) do
      if client.methods[method[2]] then
        providers[#providers + 1] = client_label(client)
      end
    end
    if #providers > 0 or expanded then
      lines[#lines + 1] = method[1] .. "  " .. (#providers > 0 and table.concat(providers, ", ") or "Unsupported")
      if method[3] and (expanded or #providers > 1) then
        lines[#lines + 1] = "  " .. method[3]
      end
    end
  end
  if #lines == start then
    lines[#lines + 1] = #data.clients == 0 and "No client attached" or "No providers for the listed methods"
  end
end

function M.requests(data, lines, expanded)
  lines[#lines + 1] = "In-flight requests"
  local start = #lines
  for _, client in ipairs(data.clients) do
    for _, pending in ipairs(client.pending) do
      lines[#lines + 1] = ("%s · Request #%d %s · %s"):format(
        client_label(client),
        pending.id,
        pending.status,
        pending.method
      )
    end
  end
  if #lines == start then
    lines[#lines + 1] = "No in-flight requests"
  end

  local limit = expanded and #data.outcomes or math.min(#data.outcomes, 5)
  vim.list_extend(lines, { "", "Recent tool results" })
  for i = #data.outcomes, #data.outcomes - limit + 1, -1 do
    local outcome = data.outcomes[i]
    lines[#lines + 1] = ("%s · %s · %d ms · %s"):format(
      outcome.client,
      outcome.method,
      outcome.elapsed_ms,
      outcome.error and "ERROR: " .. outcome.error or outcome.empty and "empty" or "result"
    )
  end
  if limit == 0 then
    lines[#lines + 1] = "No tool results recorded for this buffer"
  end

  if expanded then
    vim.list_extend(lines, { "", "Native request lifecycle (status only)" })
    for i = #data.lifecycle, 1, -1 do
      local event = data.lifecycle[i]
      lines[#lines + 1] = ("Client #%d request #%d · %s · %s"):format(
        event.client_id,
        event.id,
        event.method,
        event.status
      )
    end
    if #data.lifecycle == 0 then
      lines[#lines + 1] = "No lifecycle events recorded for this buffer"
    end
  end
end

return M
