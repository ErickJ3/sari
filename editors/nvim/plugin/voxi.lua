vim.filetype.add({ extension = { voxi = 'voxi' } })

local grammar = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h') .. '/tree-sitter-voxi'

vim.api.nvim_create_autocmd('User', {
  pattern = 'TSUpdate',
  callback = function()
    require('nvim-treesitter.parsers').voxi = { install_info = { path = grammar } }
  end,
})

if vim.fn.has('nvim-0.11') == 1 then
  vim.lsp.enable('voxi')
end
