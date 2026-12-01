# Contract: MCP tool replies

What an agent sees from the lsp-mcp tools. Only the cases this feature
changes or adds are listed; successful answers keep their shape.

## Any tool that takes `file`

- **No project** (file in no checkout), new:
  `No language server for <file>: it is not inside a repository.`
- **Server starting**, unchanged text:
  `LSP server for <file> is starting; retry in a few seconds.`
  A retry never starts a second server.
- **Start failed for the project**, was per file:
  `lsp-mode is not active in <file>: <reason>.  Once the server is installed,
  call lsp-restart-workspace for it.`
  Returned for every file of the project until a restart.
- **Stopped for idleness**: not visible. The request starts the server and
  replies "starting; retry".

## `lsp-restart-workspace`

Input unchanged: `file`, an absolute path in the project.

- `Restarted: <names>`: each named server was stopped and started again.
  Only servers of the file's own project.
- `<names> still starting; retry in a few seconds.`, new: nothing was
  restarted.
- `no server running; the next request starts one`: a failed start was
  cleared.
- `no server running`: nothing to do.

## Format-after-edit report

Unchanged. The manifest reminder still names `lsp-restart-workspace`.
