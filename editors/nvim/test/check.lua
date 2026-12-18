-- Drives the Sari language server from Neovim on the sample package opened as
-- the current buffer, prints one line per check and exits 1 if any failed.
local failed = 0

local function check(name, ok, detail)
  print(string.format('%s %s%s', ok and 'pass' or 'FAIL', name, ok and '' or ': ' .. tostring(detail)))
  if not ok then
    failed = failed + 1
  end
end

local function finish()
  io.stderr:write('\n')
  vim.cmd(failed == 0 and 'qall!' or 'cquit! 1')
end

local buf = vim.api.nvim_get_current_buf()
local path = vim.api.nvim_buf_get_name(buf)

check('filetype is sari', vim.bo[buf].filetype == 'sari', vim.bo[buf].filetype)
check('tree-sitter query is the shared one', #vim.treesitter.query.get_files('sari', 'highlights') == 1
  and vim.uv.fs_realpath(vim.treesitter.query.get_files('sari', 'highlights')[1]):match('editors/zed/languages/sari/highlights.scm$') ~= nil,
  vim.inspect(vim.treesitter.query.get_files('sari', 'highlights')))

local attached = vim.wait(10000, function()
  return #vim.lsp.get_clients({ bufnr = buf, name = 'sari' }) > 0
end)
check('sari lsp attaches', attached, 'no client after 10 s')
if not attached then
  return finish()
end
local client = vim.lsp.get_clients({ bufnr = buf, name = 'sari' })[1]

local function position_of(pattern, offset)
  for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local column = line:find(pattern, 1, true)
    if column then
      return { line = row - 1, character = column - 1 + (offset or 0) }
    end
  end
  error('not in the sample: ' .. pattern)
end

local function request(method, position, extra)
  local params = vim.tbl_extend('force', {
    textDocument = { uri = vim.uri_from_bufnr(buf) },
    position = position,
  }, extra or {})
  local response = client:request_sync(method, params, 10000, buf)
  if not response or response.err then
    return nil, response and response.err or 'timeout'
  end
  return response.result
end

local completion = request('textDocument/completion', position_of('Read.field', #'Read.'))
local labels = vim.tbl_map(function(item)
  return item.label
end, completion and (completion.items or completion) or {})
check('completion after "Read." lists field and list',
  vim.tbl_contains(labels, 'field') and vim.tbl_contains(labels, 'list'), vim.inspect(labels))

local definition = request('textDocument/definition', position_of('Read.field', #'Read.'))
local target = definition and (definition[1] or definition)
check('definition of Read.field is in Json/Read.sari',
  target and target.uri and target.uri:match('/Json/Read%.sari$') ~= nil, vim.inspect(definition))

local references = request('textDocument/references', position_of('item value =', 0),
  { context = { includeDeclaration = true } }) or {}
local lines = vim.tbl_map(function(location)
  return location.range.start.line + 1
end, references)
local use = position_of('(Read.list item)').line + 1
local lambda = position_of('\\total item').line + 1
check('references of item include its use and skip the lambda parameter',
  vim.tbl_contains(lines, use) and not vim.tbl_contains(lines, lambda), vim.inspect(lines))

local formatted = vim.fn.readfile(path)
local row = position_of('Ok (Item name count)').line
vim.api.nvim_buf_set_lines(buf, row, row + 1, false, { '  Ok    (Item   name count)' })
vim.cmd('silent write')
check('format on save rewrites the file', vim.deep_equal(vim.fn.readfile(path), formatted),
  vim.fn.readfile(path)[row + 1])

finish()
