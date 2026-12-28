if vim.g.loaded_oc_snack then
  return
end
vim.g.loaded_oc_snack = 1

require("oc-snack")._auto_setup()
