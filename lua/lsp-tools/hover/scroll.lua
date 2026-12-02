local M = {}
local label = require("base_tools.label")
local preview = require("base_tools.preview")
local attached = setmetatable({}, { __mode = "v" })

function M.attach(win)
  local view = attached[win]
  if not view or not view:valid() then
    view = preview.attach(win, {
      scrollbar = {
        track_highlight = "LspToolsHoverBorder",
        thumb_highlight = "LspToolsHoverScrollThumb",
      },
      border_labels = {
        bottom = {
          right = label.scroll_percent({ arrows = true, highlight = "LspToolsHoverBorder" }),
        },
      },
    })
    attached[win] = view
  else
    view:refresh()
  end
  return view
end

function M.close()
  for _, view in pairs(attached) do
    view:detach()
  end
  attached = setmetatable({}, { __mode = "v" })
end

return M
