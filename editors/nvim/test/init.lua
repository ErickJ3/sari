-- A minimal config: this repository's plugin, `sari` from PATH and format on save.
local nvim = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.runtimepath:prepend(nvim)
vim.opt.swapfile = false

vim.api.nvim_create_autocmd('BufWritePre', {
  pattern = '*.sari',
  callback = function(event)
    vim.lsp.buf.format({ bufnr = event.buf, async = false })
  end,
})
