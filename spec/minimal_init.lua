-- Init file for the plugin specs: `nvim --headless --noplugin -u spec/minimal_init.lua`.
--
-- It puts the repo, plenary.nvim and telescope.nvim on the runtimepath, sources their plugin
-- files and the plugin's own, and swaps `vim.ui.open` for a recorder so no spec can ever
-- launch anything. Nothing here touches the network: the two dependencies are directories
-- that `make lua-deps` fetched (or that HALI_PLENARY_DIR / HALI_TELESCOPE_DIR name).

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

local function dep_dir(env_name, default)
  local dir = vim.env[env_name]
  if dir == nil or dir == "" then
    dir = root .. "/" .. default
  end
  return vim.fn.fnamemodify(dir, ":p"):gsub("/$", "")
end

local plenary = dep_dir("HALI_PLENARY_DIR", ".deps/plenary.nvim")
local telescope = dep_dir("HALI_TELESCOPE_DIR", ".deps/telescope.nvim")

vim.opt.runtimepath:prepend({ root, plenary, telescope })
-- `require("spec.helpers")` finds spec/helpers.lua.
package.path = root .. "/?.lua;" .. package.path

vim.o.swapfile = false
vim.o.shadafile = "NONE"

-- `vim.ui.open` records its argument and never launches anything.
_G.HaliSpec = { ui_open = {} }
vim.ui.open = function(path)
  table.insert(_G.HaliSpec.ui_open, path)
  return {}, nil
end

vim.cmd("runtime! plugin/plenary.vim")
vim.cmd("runtime! plugin/telescope.lua")

-- The global mappings before the plugin loads: the "no default keymaps" spec compares to them.
_G.HaliSpec.keymaps_before = require("spec.helpers").keymaps()

vim.cmd("runtime! plugin/hali.lua")
