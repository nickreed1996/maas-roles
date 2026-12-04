#!/usr/bin/env python3
# usage: echo KEY | e2e.py BASE [model ...]   (key on stdin, never printed)
import sys, json, time, urllib.request
key = sys.stdin.readline().strip()
base = sys.argv[1]
models = sys.argv[2:]
H = {"Authorization": "Bearer " + key, "Content-Type": "application/json"}
def req(path, body=None, timeout=900):
    r = urllib.request.Request(base + path, data=json.dumps(body).encode() if body else None, headers=H)
    return urllib.request.urlopen(r, timeout=timeout)
t = time.time(); d = json.load(req("/v1/models")); print("models (%.2fs):" % (time.time() - t), sorted(m["id"] for m in d["data"]))
try:
    urllib.request.urlopen(urllib.request.Request(base + "/v1/models"), timeout=10)
    print("NO-KEY request: allowed (BAD)")
except Exception as e:
    print("no-key request rejected:", getattr(e, "code", e))
for m in models:
    msg = [{"role": "user", "content": "Reply with exactly: ok " + m + " /no_think"}]
    body = {"model": m, "messages": msg, "max_tokens": 48, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}}
    t = time.time(); r = json.load(req("/v1/chat/completions", body)); dt = time.time() - t
    c = r["choices"][0]["message"]
    print("%-18s non-stream %.2fs  tokens=%s  text=%r" % (m, dt, r["usage"]["completion_tokens"], (c.get("content") or c.get("reasoning_content") or "")[:60]))
    body["stream"] = True
    t = time.time(); first = None; n = 0; txt = ""
    for line in req("/v1/chat/completions", body):
        line = line.decode().strip()
        if not line.startswith("data:") or line.endswith("[DONE]"): continue
        j = json.loads(line[5:]); 
        if not j.get("choices"): continue
        dlt = j["choices"][0]["delta"]; piece = dlt.get("content") or dlt.get("reasoning_content") or ""
        if piece:
            if first is None: first = time.time() - t
            n += 1; txt += piece
    print("%-18s stream     %.2fs  first-token %.2fs chunks=%d text=%r" % (m, time.time() - t, first or -1, n, txt[:60]))
