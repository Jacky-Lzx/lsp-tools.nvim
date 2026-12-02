-- Local defaults for tool-owned windows; source editors keep their own options.
local M = {}

local defaults = {
  number = false,
  relativenumber = false,
  statuscolumn = "",
  signcolumn = "no",
  foldcolumn = "0",
  colorcolumn = "",
  cursorcolumn = false,
  cursorline = false,
  cursorlineopt = "line",
  list = false,
  spell = false,
  wrap = true,
  linebreak = false,
  breakindent = false,
  foldenable = false,
  foldmethod = "manual",
  conceallevel = 0,
  concealcursor = "",
  scrolloff = 0,
  sidescrolloff = 0,
  winbar = "",
  winhighlight = "",
  winblend = 0,
  winfixwidth = false,
  winfixheight = false,
  winfixbuf = true,
  fillchars = "eob: ",
}

function M.options(overrides)
  return vim.tbl_extend("force", {}, defaults, overrides or {})
end

M.set = require("base_tools.window").set_options

function M.apply(win, overrides)
  M.set(win, M.options(overrides))
end

return M
