"""Fake model server of tests/agent-box.nix: model.py PORT LOG.

It makes the tool calls that the prompt lists in lines `TOOL {json}`, one after the
other, and then answers DONE. It speaks the OpenAI chat and the Anthropic messages
protocol, and writes each request to LOG.
"""

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def requested_call(messages):
    """The next tool call of the last prompt that lists some, or None when all have a result."""
    results = 0
    for message in reversed(messages):
        content = message.get("content") or []
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        if message["role"] == "tool":
            results += 1
        results += sum(b.get("type") == "tool_result" for b in content)
        lines = "\n".join(b.get("text", "") for b in content).splitlines()
        calls = [json.loads(line[5:]) for line in lines if line.startswith("TOOL ")]
        if message["role"] == "user" and calls:
            return calls[results] if results < len(calls) else None
    return None


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open(sys.argv[2], "a") as log:
            log.write(json.dumps({"path": self.path, "body": body}) + "\n")
        call = requested_call(body.get("messages", [])) if body.get("tools") else None
        if "count_tokens" in self.path:
            self.reply("application/json", json.dumps({"input_tokens": 1}))
        elif self.path.split("?")[0].endswith("/messages"):
            self.anthropic(body, call)
        else:
            self.openai(body, call)

    def reply(self, kind, data):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.end_headers()
        self.wfile.write(data.encode())

    def openai(self, body, call):
        delta = {"role": "assistant", "content": "DONE"}
        if call:
            function = {"name": call["name"], "arguments": json.dumps(call["input"])}
            delta = {"role": "assistant", "tool_calls": [{"index": 0, "id": f"call_{len(body['messages'])}", "type": "function", "function": function}]}
        base = {"id": "x", "created": 0, "model": "fake"}
        finish = "tool_calls" if call else "stop"
        usage = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}
        if not body.get("stream"):
            choice = {"index": 0, "message": delta, "finish_reason": finish}
            return self.reply("application/json", json.dumps({**base, "object": "chat.completion", "choices": [choice], "usage": usage}))
        chunk = {**base, "object": "chat.completion.chunk"}
        events = [
            {**chunk, "choices": [{"index": 0, "delta": delta, "finish_reason": None}]},
            {**chunk, "choices": [{"index": 0, "delta": {}, "finish_reason": finish}], "usage": usage},
        ]
        self.reply("text/event-stream", "".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n")

    def anthropic(self, body, call):
        block = {"type": "text", "text": "DONE"}
        if call:
            block = {"type": "tool_use", "id": f"toolu_{len(body['messages'])}", "name": call["name"], "input": call["input"]}
        stop = "tool_use" if call else "end_turn"
        usage = {"input_tokens": 1, "output_tokens": 1}
        message = {"id": "msg_1", "type": "message", "role": "assistant", "model": body["model"], "usage": usage}
        if not body.get("stream"):
            return self.reply("application/json", json.dumps({**message, "content": [block], "stop_reason": stop, "stop_sequence": None}))
        if call:
            start, delta = {**block, "input": {}}, {"type": "input_json_delta", "partial_json": json.dumps(call["input"])}
        else:
            start, delta = {**block, "text": ""}, {"type": "text_delta", "text": "DONE"}
        events = [
            {"type": "message_start", "message": {**message, "content": [], "stop_reason": None, "stop_sequence": None}},
            {"type": "content_block_start", "index": 0, "content_block": start},
            {"type": "content_block_delta", "index": 0, "delta": delta},
            {"type": "content_block_stop", "index": 0},
            {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None}, "usage": usage},
            {"type": "message_stop"},
        ]
        self.reply("text/event-stream", "".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in events))

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
