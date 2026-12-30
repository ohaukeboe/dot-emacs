// Registers the MCP servers that pi-acp got from its ACP client (pi-acp-mcp.patch).

type Pair = { name: string; value: string };

// ACP has lists of name and value where Pi has objects.
const toObject = (pairs: Pair[] = []) => Object.fromEntries(pairs.map((p) => [p.name, p.value]));

export default function (pi: any) {
  for (const s of JSON.parse(process.env.PI_ACP_MCP_SERVERS ?? "[]")) {
    pi.registerMcpServer(s.name, {
      // The model can call the tools itself, not only from codemode scripts.
      exposure: "direct",
      ...(s.url
        ? { url: s.url, headers: toObject(s.headers) }
        : { command: s.command, args: s.args, env: toObject(s.env) }),
    });
  }
}
