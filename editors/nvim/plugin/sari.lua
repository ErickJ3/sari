vim.filetype.add({ extension = { sari = 'sari' } })

local grammar = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h') .. '/tree-sitter-sari'

vim.api.nvim_create_autocmd('User', {
  pattern = 'TSUpdate',
  callback = function()
    require('nvim-treesitter.parsers').sari = { install_info = { path = grammar } }
  end,
})

if vim.fn.has('nvim-0.11') == 1 then
  vim.lsp.enable('sari')
end
