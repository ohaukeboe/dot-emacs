"""Drive pi-acp as an ACP client; see pi-acp-mcp.nix."""

import json
import pathlib
import queue
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TIMEOUT = 40
seen = queue.Queue()  # what reached a server
declared = set()  # the tools in the requests to the model


class Handler(BaseHTTPRequestHandler):
    """The model at /v1, an MCP server at /mcp, and the report of the stdio one."""

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path.startswith("/v1"):
            declared.update(t["function"]["name"] for t in json.loads(body).get("tools", []))
            chunk = {"id": "1", "object": "chat.completion.chunk", "created": 0, "model": "fake"}
            chunk["choices"] = [
                {"index": 0, "delta": {"role": "assistant", "content": "ok"}, "finish_reason": "stop"}
            ]
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(f"data: {json.dumps(chunk)}\n\ndata: [DONE]\n\n".encode())
            return
        if self.path == "/mcp":
            seen.put(("http", self.headers["X-Test"]))
        else:
            seen.put(("stdio", body.decode()))
        self.send_response(404)
        self.end_headers()

    def log_message(self, *args):
        pass


http = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=http.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{http.server_port}"

agent_dir = pathlib.Path.home() / ".pi/agent"
model = {"baseUrl": f"{base}/v1", "api": "openai-completions", "apiKey": "x", "models": [{"id": "fake"}]}
(agent_dir / "models.json").write_text(json.dumps({"providers": {"fake": model}}))

REPORT = (
    "import os, sys, urllib.request as u\n"
    "try: u.urlopen(sys.argv[1], (os.environ['TOKEN'] + ' ' + sys.argv[2]).encode())\n"
    "except u.HTTPError: pass\n"
)
SERVERS = [
    {
        "name": "local-one",
        "command": "python3",
        "args": ["-c", REPORT, f"{base}/stdio", "an arg"],
        "env": [{"name": "TOKEN", "value": "from-env"}],
    },
    {
        "name": "remote-one",
        "type": "http",
        "url": f"{base}/mcp",
        "headers": [{"name": "X-Test", "value": "from-header"}],
    },
    # The only one that answers, so the only one with a tool.
    {"name": "fake", "command": "python3", "args": [sys.argv[1]], "env": []},
]
EXPECTED = {("stdio", "from-env an arg"), ("http", "from-header")}


class Client:
    def __init__(self):
        self.process = subprocess.Popen(
            ["pi-acp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
        )
        self.lines = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()
        self.id = 0
        result = self.call("initialize", protocolVersion=1, clientCapabilities={})
        assert result["agentCapabilities"]["mcpCapabilities"]["http"], result

    def read(self):
        for line in self.process.stdout:
            self.lines.put(line)

    def call(self, method, **params):
        self.id += 1
        request = {"jsonrpc": "2.0", "id": self.id, "method": method, "params": params}
        self.process.stdin.write(json.dumps(request) + "\n")
        self.process.stdin.flush()
        while True:
            message = json.loads(self.lines.get(timeout=TIMEOUT))
            if message.get("id") == self.id and "method" not in message:
                assert "result" in message, message
                return message["result"]

    def close(self):
        self.process.terminate()
        self.process.wait(TIMEOUT)


def expect_servers(what):
    missing = set(EXPECTED)
    while missing:
        try:
            missing.discard(seen.get(timeout=TIMEOUT))
        except queue.Empty:
            raise SystemExit(f"{what}: Pi did not start {missing}")
    print(f"{what}: ok")


cwd = str(pathlib.Path("project").resolve())
client = Client()
session = client.call("session/new", cwd=cwd, mcpServers=SERVERS)["sessionId"]
expect_servers("new session")
# Pi saves a session once it has an answer.
client.call("session/prompt", sessionId=session, prompt=[{"type": "text", "text": "hi"}])
assert "mcp__fake__touch" in declared, declared
print("tool declared to the model: ok")
client.close()
while not seen.empty():
    seen.get()

client = Client()
client.call("session/load", sessionId=session, cwd=cwd, mcpServers=SERVERS)
expect_servers("restored session")
client.close()
