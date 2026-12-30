# pi-acp that gives Pi the MCP servers of the ACP client. Upstream only stores them.
{ pi-acp, pi-coding-agent }:
(pi-acp.override { inherit pi-coding-agent; }).overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./pi-acp-mcp.patch ];
  postPatch = old.postPatch + ''
    substituteInPlace src/pi-rpc/process.ts --replace-fail @mcpExtension@ ${./pi-acp-mcp.ts}
  '';
})
