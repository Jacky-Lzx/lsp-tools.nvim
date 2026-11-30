"""Validate native hover surface colors with an attached Neovim UI."""
import os
from pathlib import Path
import signal
import sys

root = Path(__file__).resolve().parents[1]
theme = Path(os.environ.get("THEME_TOOLS_DIR", root.parent / "theme-tools.nvim"))
sys.path.insert(0, str(theme / "tests"))
from rpc import Capture

signal.signal(signal.SIGALRM, lambda *_: (_ for _ in ()).throw(TimeoutError("Hover theme UI timed out")))
signal.alarm(20)
env = dict(os.environ, LSP_TOOLS_ROOT=str(root), THEME_TOOLS_DIR=str(theme))
ui = Capture(env, ["-u", "NONE", "-i", "NONE", "--noplugin"])


def lua(code):
    return ui.request("nvim_exec_lua", [code, []])


def check(bg):
    position = lua("vim.cmd('redraw!');return vim.api.nvim_win_get_position(win)")
    lua("return true")
    for row, col in ((position[0], position[1]), (position[0]+1, position[1]+1)):
        attrs = ui.attrs[ui.grid[row][col][1]]
        assert attrs.get("background", ui.bg) == bg, (row, col, attrs, bg)


try:
    ui.request("nvim_ui_attach", [100, 34, {"rgb": True, "ext_linegrid": True}])
    lua("""
      vim.opt.rtp:prepend(vim.env.THEME_TOOLS_DIR);vim.opt.rtp:append(vim.env.LSP_TOOLS_ROOT)
      if vim.env.BASE_TOOLS_PATH then vim.opt.rtp:prepend(vim.env.BASE_TOOLS_PATH) end
      t=require('theme_tools');opts={persist=false,catppuccin=false,dracula=false,icons={default='none'},
        default='theme-tools-dracula',themes={'theme-tools-dracula'}}
      t.setup(opts)
      vim.api.nvim_set_hl(0,'Normal',{fg='#eeeeee',bg='#334455'})
      h=require('lsp-tools.hover.float');h.setup({})
      buf,win=vim.lsp.util.open_floating_preview({'documentation'},'plaintext',{focus_id='textDocument/hover'})
      assert(not vim.api.nvim_get_hl(0,{name='LspToolsHoverNormal',link=false}).bg)
      assert(not vim.api.nvim_get_hl(0,{name='LspToolsHoverBorder',link=false}).bg)
    """)
    check(0x334455)
    lua("""
      opts.palette={overrides={ui={float_bg='#123456',float_fg='#abcdef'}}}
      t.setup(opts);vim.cmd('redraw!')
    """)
    check(0x123456)
    lua("""
      local snapshot=require('theme_tools.colors').snapshot()
      assert(require('theme_tools.colors').apply({colorscheme='theme-tools-mocha',background='dark'}))
      require('theme_tools.colors').restore(snapshot)
    """)
    check(0x123456)
    lua("vim.api.nvim_win_close(win,true);h.disable()")
    lua("""
      h.setup({})
      buf,win=vim.lsp.util.open_floating_preview({
        '* Trailing separators are normalized away, so `/a/b` and `/a/b/` are',
        '  equivalent.',
        '  - Nested items also keep the continuation aligned with their body text.',
        '',
        '12. Numbered items have a wider marker and must align their wrapped text.',
        '',
        'A plain paragraph also keeps its left padding when the window is narrow.'
      },'markdown',{focus_id='textDocument/hover',max_width=44,max_height=24})
      vim.cmd('redraw!')
    """)
    lua("return true")
    position = lua("return vim.api.nvim_win_get_position(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    rows = ["".join(cell[0] for cell in row[position[1]+1:position[1]+45]).rstrip()
            for row in ui.grid[position[0]+1:position[0]+1+height]]
    indent = 1
    for row in rows:
        if not row:
            continue
        if row.startswith(' * '):
            indent = 3
        elif row.startswith('   - '):
            indent = 5
        elif row.startswith(' 12. '):
            indent = 5
        elif row.startswith(' A plain'):
            indent = 1
        else:
            assert len(row) - len(row.lstrip()) == indent, rows
    assert any('equivalent.' in row for row in rows), rows
    assert any(row.startswith('   - Nested') for row in rows), rows
    lua("vim.api.nvim_win_close(win,true);h.disable()")
    lua("""
      h.setup({})
      buf,win=vim.lsp.util.open_floating_preview({
        "See [`BTreeMap`](https://doc.rust-lang.org/alloc/collections/btree/map/struct.BTreeMap.html)'s documentation for a detailed discussion of this collection's performance",
        'benefits and drawbacks.'
      },'markdown',{focus_id='textDocument/hover',max_width=80})
    """)
    for width in (80, 44):
        lua(f"vim.api.nvim_win_set_width(win,{width});vim.cmd('redraw!')")
        lua("return true")
        position = lua("return vim.api.nvim_win_get_position(win)")
        height = lua("return vim.api.nvim_win_get_height(win)")
        rows = ["".join(cell[0] for cell in row[position[1]+1:position[1]+1+width]).strip()
                for row in ui.grid[position[0]+1:position[0]+1+height]]
        text = " ".join(row for row in rows if row)
        assert "See BTreeMap's documentation" in text, rows
        assert "collection's performance benefits and drawbacks." in text, rows
        assert not any("http" in row or "lsp-hover" in row for row in rows), rows
    lua("vim.api.nvim_win_close(win,true);h.disable()")
    lua("""
      h.setup({})
      buf,win=vim.lsp.util.open_floating_preview({
        '* Trailing separators are normalized away, so `/a/b` and `/a/b/` are equivalent.'
      },'markdown',{focus_id='textDocument/hover',max_width=80})
      vim.api.nvim_win_set_width(win,80)
      vim.cmd('redraw!')
    """)
    lua("return true")
    position = lua("return vim.api.nvim_win_get_position(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    rows = ["".join(cell[0] for cell in row[position[1]+1:position[1]+81]).strip()
            for row in ui.grid[position[0]+1:position[0]+1+height]]
    body = [row for row in rows if row]
    assert body == ['* Trailing separators are normalized away, so /a/b and /a/b/ are equivalent.'], rows
    marks = lua("return vim.api.nvim_buf_get_extmarks(buf,vim.api.nvim_create_namespace('lsp-tools.hover.float'),0,-1,{details=true})")
    assert any(mark[3].get('hl_group') == '@markup.raw.markdown_inline' for mark in marks), marks
    lua("vim.api.nvim_win_close(win,true);h.disable()")
    lua("""
      h.setup({})
      local content={}
      for i=1,80 do content[i]='Documentation row '..i end
      buf,win=vim.lsp.util.open_floating_preview(content,'plaintext',
        {focus_id='textDocument/hover',max_width=40,max_height=8})
      vim.cmd('redraw!')
    """)
    lua("return true")
    assert '0%' in str(lua("return vim.api.nvim_win_get_config(win).footer"))
    lua("vim.api.nvim_win_call(win,function() vim.cmd('normal! Gzb') end);vim.cmd('redraw!')")
    lua("return true")
    assert '100%' in str(lua("return vim.api.nvim_win_get_config(win).footer"))
    position = lua("return vim.api.nvim_win_get_position(win)")
    width = lua("return vim.api.nvim_win_get_width(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    bar = [ui.grid[position[0]+1+r][position[1]+width+1][0] for r in range(height)]
    assert '┃' in bar and '│' in bar, bar
    thumb_fg = lua("return vim.api.nvim_get_hl(0,{name='LspToolsHoverScrollThumb',link=false}).fg")
    assert thumb_fg == lua("return vim.api.nvim_get_hl(0,{name='LspToolsHoverTitle',link=false}).fg")
    for r, char in enumerate(bar):
        if char == '┃':
            cell = ui.grid[position[0]+1+r][position[1]+width+1]
            assert ui.attrs[cell[1]].get('foreground') == thumb_fg

    lua("vim.api.nvim_win_close(win,true);vim.cmd('redraw!')")
    lua("return true")
    assert lua("return #vim.api.nvim_list_wins()") == 1
    lua("h.disable()")
    lua("""
      h.setup({})
      buf,win=vim.lsp.util.open_floating_preview({
        'See the [CPU-bound tasks and blocking',
        'code](https://docs.rs/tokio/latest/tokio/index.html#cpu-bound-tasks-and-blocking-code) section for more information.'
      },'markdown',{focus_id='textDocument/hover',max_width=80})
      vim.cmd('redraw!')
    """)
    lua("return true")
    position = lua("return vim.api.nvim_win_get_position(win)")
    width = lua("return vim.api.nvim_win_get_width(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    rows = ["".join(cell[0] for cell in row[position[1]+1:position[1]+1+width]).strip()
            for row in ui.grid[position[0]+1:position[0]+1+height]]
    assert [row for row in rows if row] == [
        'See the CPU-bound tasks and blocking code section for more information.'
    ], rows
    lua("vim.api.nvim_win_close(win,true);h.disable()")

    lua("""
      h.setup({})
      vim.api.nvim_set_hl(0,'@keyword.vim',{fg='#ff9900'})
      vim.api.nvim_set_hl(0,'@markup.link.vimdoc',{fg='#55ddff'})
      vim.api.nvim_set_hl(0,'@variable.parameter.vimdoc',{fg='#ff88ff'})
      local source={
        '```lua', 'function table.tempname()', '  -> string', '```', '', '---', '',
        ' Generates a temporary filename in the Nvim root',
        ' |tempdir|. Example: >vim',
        '   let tmpfile = tempname()',
        '   exe "redir > " .. tmpfile',
        ' <See {name} for another example: >vim',
        '   call delete(tmpfile)',
        ' <', '',
        '|Name|Value|', '|---|---|', '|first|second|', '',
        '```text', '|literal| >vim', '```', '',
        '>vim', '  let this stay quoted',
      }
      buf,win=vim.lsp.util.open_floating_preview(source,'markdown',
        {focus_id='textDocument/hover',max_width=80,max_height=24})
      assert(vim.deep_equal(vim.b[buf].lsp_tools_hover_source,source))
      vim.cmd('redraw!')
    """)
    lua("return true")
    position = lua("return vim.api.nvim_win_get_position(win)")
    width = lua("return vim.api.nvim_win_get_width(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    cells = [row[position[1]+1:position[1]+1+width]
             for row in ui.grid[position[0]+1:position[0]+1+height]]
    rows = ["".join(cell[0] for cell in row) for row in cells]
    for token, color in (("tempdir", 0x55DDFF), ("let", 0xFF9900), ("call", 0xFF9900), ("{name}", 0xFF88FF)):
        row, col = next((i, row.index(token)) for i, row in enumerate(rows) if token in row)
        assert all(ui.attrs[cell[1]].get("foreground") == color
                   for cell in cells[row][col:col+len(token)]), (token, rows)
    assert any(row.strip() == 'let tmpfile = tempname()' for row in rows), rows
    assert any(row.strip() == 'exe "redir > " .. tmpfile' for row in rows), rows
    assert any(row.strip() == 'See {name} for another example:' for row in rows), rows
    assert any(row.strip() == 'call delete(tmpfile)' for row in rows), rows
    assert any('first' in row and 'second' in row for row in rows), rows
    row, col = next((i, row.index('let this stay quoted')) for i, row in enumerate(rows) if 'let this stay quoted' in row)
    assert ui.attrs[cells[row][col][1]].get("foreground") != 0xFF9900, rows
    assert [row.strip() for row in rows if '>vim' in row] == ['|literal| >vim', '>vim'], rows
    assert not any('|tempdir|' in row or '```' in row or row.strip() == '<' for row in rows), rows
    lua("vim.api.nvim_win_close(win,true);h.disable()")

    lua("""
      h.setup({})
      vim.api.nvim_set_hl(0,'@markup.raw.block.markdown',{fg='#ff3377'})
      local source={
        '```lua', 'function table.getpos(expr: string)', '```', '', '---', '',
        ' Gets a position, where {expr} is one of:',
        '     .      Cursor position.',
        '     $      Last line in the current buffer.',
        "     'x      Position of mark x (if the mark is not set, 0 is",
        '       returned for all values).',
        '     w0      First line visible in current window.',
        '     w$      Last line visible in current window.',
        "     v      End of the current Visual selection (see |'<|",
        "       and |'>|).", '',
        '       To get the current selected region: >vim',
        "         let region = getregionpos(getpos('v'), getpos('.'))",
        ' <',
        '       Explanation: in Visual mode these positions complement',
        '       each other.',
      }
      buf,win=vim.lsp.util.open_floating_preview(source,'markdown',
        {focus_id='textDocument/hover',max_width=72,max_height=24})
      assert(vim.deep_equal(vim.b[buf].lsp_tools_hover_source,source))
      local parser=vim.treesitter.get_parser(buf,'markdown')
      parser:parse(true)
      local math=vim.treesitter.query.parse('markdown_inline','(latex_block) @math')
      parser:for_each_tree(function(tree,lang)
        if lang:lang()=='markdown_inline' then
          assert(not math:iter_captures(tree:root(),buf)(), 'position labels are literal text')
        end
      end)
      vim.cmd('redraw!')
    """)
    lua("return true")
    position = lua("return vim.api.nvim_win_get_position(win)")
    width = lua("return vim.api.nvim_win_get_width(win)")
    height = lua("return vim.api.nvim_win_get_height(win)")
    cells = [row[position[1]+1:position[1]+1+width]
             for row in ui.grid[position[0]+1:position[0]+1+height]]
    rows = ["".join(cell[0] for cell in row) for row in cells]
    for item in ('. Cursor position.', '$ Last line', "'x Position of mark x",
                 'w0 First line', 'w$ Last line', 'v End of the current'):
        row = next(row for row in rows if item in row)
        assert len(row[:row.index(item)].strip()) == 1, rows
    row = next(i for i, row in enumerate(rows) if "'x Position of mark x" in row)
    assert rows[row+1].startswith('   ') and 'returned for all values).' in ' '.join(
        line.strip() for line in rows[row:row+2]
    ), rows
    for prose in ('To get the current selected region:', 'Explanation:'):
        row, col = next((i, row.index(prose)) for i, row in enumerate(rows) if prose in row)
        assert col == 1, rows
        assert ui.attrs[cells[row][col][1]].get('foreground') != 0xFF3377, rows
    assert any('each other.' in row for row in rows), rows
    row, col = next((i, row.index('let region')) for i, row in enumerate(rows) if 'let region' in row)
    assert ui.attrs[cells[row][col][1]].get('foreground') == 0xFF9900, rows
    lua("vim.api.nvim_win_close(win,true);h.disable()")
finally:
    ui.close()
print("hover theme UI: transparent menu separation, shared float border/content and rollback passed")
print("hover wrapping UI: long concealed links and prose reflow at wide/narrow widths passed")
print("hover list UI: bullets, nested/numbered lists and paragraph continuation alignment passed")
print("hover Vimdoc UI: help link and Vimscript colors, example layout and delimiter concealment passed")
print("hover Vimdoc UI: getpos argument list, literal dollar signs and example prose passed")
