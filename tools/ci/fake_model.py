#!/usr/bin/env python3
"""A stand-in chat model for the simulator (OpenAI's streaming format), on port 8765.

It answers "Answer to <last message>. w1 w2 ... w20." a word at a time, asks for a slow tool
when the message is TOOL, and refuses a chat with a tool call that has no result, as the real
services do. Used by the app's "queue" scene (FlashMoE-iOS/Hub/Store/UIDemoQueue.swift).
"""
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def text_of(content):
    if isinstance(content, list):
        return "".join(p.get("text", "") for p in content)
    return content or ""


def hanging(messages):
    """Ids of tool calls that aren't answered before the next message."""
    open_calls = set()
    for m in messages:
        if m["role"] == "tool":
            open_calls.discard(m.get("tool_call_id"))
            continue
        if open_calls:
            return open_calls
        open_calls = {c["id"] for c in m.get("tool_calls") or []}
    return open_calls


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        messages = body.get("messages", [])
        bad = hanging(messages)
        if bad:
            out = json.dumps({"error": {"message": f"tool calls without results: {sorted(bad)}"}}).encode()
            self.send_response(400)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(out)))
            self.end_headers()
            self.wfile.write(out)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        last = messages[-1] if messages else {"role": "user", "content": ""}
        said = text_of(last.get("content"))
        try:
            if any("Write a short title" in text_of(m.get("content")) for m in messages if m["role"] in ("system", "developer")):
                self.delta({"content": "A title"})
                self.end("stop")
            elif last["role"] == "user" and said == "TOOL":
                code = "await new Promise(r => setTimeout(r, 12000)); 1"
                self.delta({"tool_calls": [{"index": 0, "id": "call_slow", "type": "function",
                                            "function": {"name": "run_javascript", "arguments": json.dumps({"code": code})}}]})
                self.end("tool_calls")
            else:
                self.delta({"content": f"Answer to {said}."})
                for i in range(1, 21):
                    time.sleep(0.1)
                    self.delta({"content": f" w{i}" + ("." if i == 20 else "")})
                self.end("stop")
        except (BrokenPipeError, ConnectionResetError):
            pass   # stopped by the app

    def delta(self, d):
        self.wfile.write(b"data: " + json.dumps({"choices": [{"index": 0, "delta": d}]}).encode() + b"\n\n")
        self.wfile.flush()

    def end(self, reason):
        self.wfile.write(b"data: " + json.dumps({"choices": [{"index": 0, "delta": {}, "finish_reason": reason}]}).encode() + b"\n\ndata: [DONE]\n\n")
        self.wfile.flush()
        self.close_connection = True


ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
