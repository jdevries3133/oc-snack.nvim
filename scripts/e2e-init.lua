-- Minimal config used by scripts/e2e.sh to launch a clean Neovim instance.
local root = vim.env.OC_SNACK_E2E_ROOT
if type(root) ~= "string" or root == "" then
  error("OC_SNACK_E2E_ROOT is not set; run scripts/e2e.sh")
end

vim.opt.rtp:prepend(root)
vim.g.mapleader = " "
vim.g.maplocalleader = " "

local oc = require("oc-snack")
oc.setup()

vim.keymap.set("n", "<leader>ap", function()
  oc.prompt()
end, { desc = "OpenCode: submit prompt" })
vim.keymap.set("x", "<leader>ap", function()
  oc.prompt_visual()
end, { desc = "OpenCode: submit prompt with selection" })
vim.keymap.set("n", "<leader>as", function()
  oc.select_session()
end, { desc = "OpenCode: select session" })
vim.keymap.set("n", "<leader>an", function()
  oc.new_session()
end, { desc = "OpenCode: new session" })
vim.keymap.set("n", "<leader>ao", function()
  oc.open_web()
end, { desc = "OpenCode: open web client" })
vim.keymap.set("n", "<leader>av", function()
  oc.view()
end, { desc = "OpenCode: view session timeline" })
vim.keymap.set("n", "<leader>az", function()
  oc.zoing()
end, { desc = "OpenCode: zoing (new worktree session)" })

local function notify_ready()
  if #vim.api.nvim_list_uis() == 0 then
    return
  end
  vim.notify(
    "oc-snack e2e ready (leader = Space): <leader>ap prompt · <leader>as sessions · <leader>an new · <leader>ao web · <leader>av view · <leader>az zoing · :checkhealth oc-snack",
    vim.log.levels.INFO
  )
end

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.schedule(notify_ready)
  end,
})
