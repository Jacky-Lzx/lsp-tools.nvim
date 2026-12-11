# lsp-tools.nvim

Selection-tools action/rename lists use the shared text component style. Location, symbol and diagnostic pickers retain their specialized grep layout and source highlighting; explicit picker components can replace that layout.

Native LSP workflows with previews, persistent results and inspection.

![Grouped diagnostics with a syntax-highlighted source preview, severity title, and precise target range](assets/screenshots/diagnostics.png)

## Features

- Preview code actions and renames before applying edits.
- Navigate references, symbols, diagnostics and persistent result lists.
- Inspect server configuration, capabilities and request lifecycle.

## Requirements

Neovim **0.13.0+** and base-tools.nvim 0.1.x (at least 0.1.13). Search pickers,
code actions and rename use selection-tools.nvim 0.1.x or 0.2.x. Code-action and rename
previews also use git-tools.nvim 0.1.x. Install your language servers separately.
nvim-lspconfig optionally supplies server definitions. Native hover and signature
help use shared scrolling through base-tools.nvim.

## Installation

With a version of plugin-tools.nvim that supports repository manifests, declare
`Jacky-Lzx/lsp-tools.nvim` with `main = "lsp-tools"`. The root
[`plugin-tools.json`](plugin-tools.json) pulls in base-tools.nvim automatically.
Add specs for the feature dependencies and server definitions you use.

With lazy.nvim:

```lua
{
  "Jacky-Lzx/lsp-tools.nvim",
  main = "lsp-tools",
  dependencies = {
    "neovim/nvim-lspconfig",
    "Jacky-Lzx/selection-tools.nvim",
    "Jacky-Lzx/git-tools.nvim",
    "Jacky-Lzx/base-tools.nvim",
  },
  opts = {
    servers = { lua_ls = true },
    server_activation = "filetype",
    server_filetypes = { lua_ls = { "lua" } },
    inspect = true,
  },
}
```

Or put this repository and its required dependencies on `runtimepath`, then call:

```lua
require("lsp-tools").setup({
  servers = { lua_ls = true },
  server_activation = "filetype",
  server_filetypes = { lua_ls = { "lua" } },
  inspect = true,
})
```

The example selects `lua_ls` from nvim-lspconfig. Install `lua-language-server`
separately; choose server names and options for your own languages.

## Usage

```vim
:LspTools
:LspTools info
:LspTools inspect
:LspTools inspect servers
:LspTools outline
:LspTools outline open
:LspTools outline close
:LspTools diagnostics
:LspTools pick_diagnostics
:LspTools code_action
:LspTools rename
```

Without arguments, `:LspTools` opens the command picker. `:LspTools info`
reports the current buffer's client status as a short Lua table.
With `inspect = true`, `:LspTools inspect` opens a floating window.
Press `1`–`4` to switch between Overview, Servers, Providers and Requests.
`:LspTools outline` toggles the Outline sidebar.
`:LspTools diagnostics` toggles the diagnostic overview (`results = true`) and
also accepts `open` and `close`. In the overview, `<LocalLeader>d` shows the
selected diagnostic in a float. Enable `diagnostics = true` for fix previews.
The `quickfix`, `loclist` and `locations` result panels accept the same actions.
With selection-tools.nvim 0.1.1+, the picker displays command names and
descriptions in separate columns.

## Documentation

- [Complete reference](doc/lsp-tools.txt) — `:help lsp-tools`.
- [Workflow and integration guide](doc/guide.md).
- [More screenshots](doc/gallery.md).
- Diagnose availability with `:checkhealth lsp-tools`.

## Development

Run from the repository root:

```sh
python3 tests/run.py unit --filter docs
python3 tests/run.py default
```

See [the test workflow](tests/README.md) for dependencies, optional suites and
retained failure evidence. Local development overrides belong in your package
manager configuration; public installation uses the repository above.
